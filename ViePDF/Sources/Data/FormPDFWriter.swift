import Foundation
import PDFKit

/// Normalizes authored AcroForm dictionaries after PDFKit serialization.
/// The input is PDFKit's fresh, unencrypted output with a traditional xref table.
/// Original page content and streams are retained byte-for-byte; updates are incremental.
@MainActor
enum FormPDFWriter {
    struct Field {
        let annotation: PDFAnnotation
        let id: String
        let config: EditableFieldConfig
    }
    static let idKey = PDFAnnotationKey(rawValue: "/MoPDFFieldID")
    static func data(_ document: PDFDocument, cleanup: PDFCleanupOptions? = nil) throws -> Data {
        var fields: [Field] = []
        for p in 0..<document.pageCount {
            for a in document.page(at: p)?.annotations ?? [] where EditableFormService.isField(a) {
                let id = a.value(forAnnotationKey: idKey) as? String ?? UUID().uuidString
                a.setValue(id, forAnnotationKey: idKey)
                fields.append(Field(annotation: a, id: id, config: EditableFormService.config(a)))
            }
        }
        guard let raw = document.dataRepresentation() else { throw ProPDFError(L("Không thể mã hóa PDF.")) }
        if fields.isEmpty, document.outlineRoot == nil, cleanup == nil { return normalizedFontStreams(raw) }
        var editor = try PDFIncrementalEditor(raw)
        if let cleanup, !cleanup.metadata, let attributes=document.documentAttributes {
            let names:[(PDFDocumentAttribute,String)]=[(.titleAttribute,"Title"),(.authorAttribute,"Author"),(.subjectAttribute,"Subject"),(.creatorAttribute,"Creator"),(.producerAttribute,"Producer")]
            var info=try editor.resolveDictionary(editor.trailer["Info"])
            for (key,name) in names { if let value=attributes[key] as? String {info[name]=PDFSyntax.string(value)} }
            if let keywords=attributes[PDFDocumentAttribute.keywordsAttribute] as? [String] {info["Keywords"]=PDFSyntax.string(keywords.joined(separator:", "))}
            if !info.isEmpty {let id=editor.trailer["Info"].flatMap(PDFSyntax.reference) ?? editor.allocate();editor.updates[id]=PDFSyntax.dictionary(info);editor.trailer["Info"]="\(id) 0 R"}
        }
        editor.repairEmbeddedFontStreamLengths()
        try editor.writeOutlines(document.outlineRoot, document: document)
        guard !fields.isEmpty else {
            if let cleanup { return try editor.cleanedRewrite(cleanup) }
            return editor.updates.isEmpty ? raw : editor.finish()
        }
        var catalog = try editor.dictionary(editor.root)
        var form: [String: String]
        let formID: Int
        if let value = catalog["AcroForm"], let reference = PDFSyntax.reference(value) {
            formID = reference; form = try editor.dictionary(reference)
        } else {
            formID = editor.allocate(); form = try editor.resolveDictionary(catalog["AcroForm"]); catalog["AcroForm"] = "\(formID) 0 R"
        }
        let fontID = editor.allocate()
        editor.updates[fontID] = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"
        var resources = try editor.resolveDictionary(form["DR"])
        var fonts = try editor.resolveDictionary(resources["Font"])
        fonts["VioForm"] = "\(fontID) 0 R"; resources["Font"] = PDFSyntax.dictionary(fonts)
        // PDFKit can rename an authored widget's DA to /Helvetica while encrypting.
        if fonts["Helvetica"] == nil { fonts["Helvetica"] = fonts["VioForm"] }
        resources["Font"] = PDFSyntax.dictionary(fonts)
        form["DR"] = PDFSyntax.dictionary(resources)
        if form["DA"] == nil { form["DA"] = "(/VioForm 12 Tf 0 g)" }
        if form["NeedAppearances"] == nil { form["NeedAppearances"] = "false" }
        var liveWidgets = Set<Int>()
        for id in editor.objects.keys {
            guard let page = try? editor.dictionary(id), page["Type"] == "/Page", let annots = page["Annots"],
                  let resolved = try? editor.resolve(annots) else { continue }
            liveWidgets.formUnion(PDFSyntax.references(resolved).filter { (try? editor.dictionary($0))?["Subtype"] == "/Widget" })
        }
        var objectIDs: [String: Int] = [:]
        for object in liveWidgets.sorted() {
            guard let dictionary = try? editor.dictionary(object), let id = dictionary["MoPDFFieldID"] else { continue }
            for field in fields where id == PDFSyntax.string(field.id) { objectIDs[field.id] = object }
        }
        guard objectIDs.count == fields.count else { throw ProPDFError(L("Không xác minh được cấu trúc biểu mẫu; PDF chưa được ghi.")) }
        var roots = PDFSyntax.references(try editor.resolve(form["Fields"] ?? "[]"))
        // Replacing an OCR page leaves its previous widgets in PDFKit's catalog.
        // Remove orphaned authored trees and keep the widgets actually attached to pages.
        func tree(_ root: Int) -> Set<Int> {
            var seen = Set<Int>(), pending = [root]
            while let id = pending.popLast(), seen.count < 10000 {
                guard seen.insert(id).inserted, let dictionary = try? editor.dictionary(id) else { continue }
                if let kids = dictionary["Kids"], let resolved = try? editor.resolve(kids) { pending.append(contentsOf: PDFSyntax.references(resolved)) }
            }
            return seen
        }
        roots.removeAll { root in
            let descendants = tree(root)
            return descendants.isDisjoint(with: liveWidgets) && descendants.contains { (try? editor.dictionary($0))?["MoPDFFieldKind"] != nil }
        }
        // PDFKit may omit the AcroForm catalog even when page widgets exist.
        for id in liveWidgets.sorted() {
            guard let dictionary = try? editor.dictionary(id), dictionary["Subtype"] == "/Widget" else { continue }
            var root = id, seen = Set<Int>()
            while let parent = (try? editor.dictionary(root))?["Parent"].flatMap(PDFSyntax.reference), seen.insert(root).inserted { root = parent }
            if !roots.contains(root) { roots.append(root) }
        }
        let groups = Dictionary(grouping: fields.filter { $0.config.kind == .radio }, by: { $0.config.name })
        var obsolete = Set<Int>()
        for field in fields {
            let id = objectIDs[field.id]!, a = field.annotation
            var dictionary = try editor.dictionary(id)
            dictionary["DA"] = "(/VioForm 12 Tf 0 g)"
            if field.config.kind == .checkbox || field.config.kind == .radio {
                let offID = editor.allocate(), onID = editor.allocate()
                let onName = PDFSyntax.name(field.config.exportValue)
                editor.updates[offID] = appearance(size: a.bounds.size, radio: field.config.kind == .radio, on: false)
                editor.updates[onID] = appearance(size: a.bounds.size, radio: field.config.kind == .radio, on: true)
                dictionary["AP"] = "<< /N << /Off \(offID) 0 R \(onName) \(onID) 0 R >> >>"
                dictionary["AS"] = a.buttonWidgetState == .onState ? onName : "/Off"
                if field.config.kind == .checkbox { dictionary["V"] = dictionary["AS"] }
                else {
                    obsolete.insert(id)
                    if let parent = dictionary["Parent"].flatMap(PDFSyntax.reference) { obsolete.insert(parent) }
                    for key in ["FT", "T", "Ff", "V", "DV"] { dictionary.removeValue(forKey: key) }
                }
            }
            editor.updates[id] = PDFSyntax.dictionary(dictionary)
        }
        roots.removeAll { obsolete.contains($0) }
        for name in groups.keys.sorted() {
            let group = groups[name]!, parentID = editor.allocate()
            let selected = group.first { $0.annotation.buttonWidgetState == .onState }
            let value = selected.map { PDFSyntax.name($0.config.exportValue) } ?? "/Off"
            let kids = group.map { objectIDs[$0.id]! }
            editor.updates[parentID] = "<< /FT /Btn /T \(PDFSyntax.string(name)) /Ff \(group.contains(where: { FormFieldFlags.isRequired($0.annotation) }) ? 49154 : 49152) /V \(value) /Kids \(PDFSyntax.array(kids)) /DA (/VioForm 12 Tf 0 g) >>"
            for child in kids {
                var dictionary = try PDFSyntax.entries(editor.updates[child]!)
                dictionary["Parent"] = "\(parentID) 0 R"; editor.updates[child] = PDFSyntax.dictionary(dictionary)
            }
            roots.append(parentID)
        }
        form["Fields"] = PDFSyntax.array(roots); editor.updates[formID] = PDFSyntax.dictionary(form)
        // PDF 2.0 adds annotation-array keyboard order (Tabs A).
        catalog["Version"] = "/2.0"; editor.updates[editor.root] = PDFSyntax.dictionary(catalog)
        for id in editor.objects.keys {
            guard var dictionary = try? editor.dictionary(id), dictionary["Type"] == "/Page",
                  let annots = dictionary["Annots"], PDFSyntax.references(try editor.resolve(annots)).contains(where: { objectIDs.values.contains($0) }) else { continue }
            dictionary["Tabs"] = "/A"; editor.updates[id] = PDFSyntax.dictionary(dictionary)
        }
        let output = try cleanup.map { try editor.cleanedRewrite($0) } ?? editor.finish()
        guard let readback = PDFDocument(data: output), readback.pageCount == document.pageCount else { throw ProPDFError(L("Không thể xác minh PDF biểu mẫu sau khi ghi.")) }
        return output
    }
    static func outputData(_ document: PDFDocument, options: [PDFDocumentWriteOption: Any] = [:]) throws -> Data {
        var output = try data(document)
        if !options.isEmpty {
            guard let copy = PDFDocument(data: output), let encrypted = copy.dataRepresentation(options: options) else { throw ProPDFError(L("Không thể ghi PDF với tùy chọn bảo vệ.")) }
            output = normalizedFontStreams(encrypted, encrypted: true)
        }
        return output
    }
    static func write(_ document: PDFDocument, to url: URL, options: [PDFDocumentWriteOption: Any] = [:]) throws {
        try SourceFileProtection.shared.validate(url)
        try SourceFileProtection.shared.write(outputData(document, options: options), to: url)
    }
    /// Some PDFKit releases omit /Length from embedded font streams.
    /// Keep stream bytes and object identities, including encrypted font payloads.
    private static func normalizedFontStreams(_ raw: Data, encrypted: Bool = false) -> Data {
        // Most saves have nothing to repair. A byte search avoids decoding and
        // indexing a large scan PDF before any object can need an update.
        let fontRepair = PDFSyntax.contains(raw, "/Length1"), formRepair = encrypted && PDFSyntax.contains(raw, "/VioForm")
        guard fontRepair || formRepair else { return raw }
        guard var editor = try? PDFIncrementalEditor(raw, allowEncryptedStreamRepair: encrypted) else { return raw }
        editor.repairEmbeddedFontStreamLengths()
        if encrypted { editor.repairEncryptedFormResources() }
        return editor.updates.isEmpty ? raw : editor.finish()
    }
    private static func appearance(size: CGSize, radio: Bool, on: Bool) -> String {
        let w = max(4, size.width), h = max(4, size.height)
        var commands = "q 1 g 0 0 \(w) \(h) re f 0.5 G 1 w 0.5 0.5 \(w-1) \(h-1) re S\n"
        if on {
            if radio {
                let x = w/2, y = h/2, r = min(w,h)*0.23, k = r*0.55228475
                commands += "0 g \(x+r) \(y) m \(x+r) \(y+k) \(x+k) \(y+r) \(x) \(y+r) c \(x-k) \(y+r) \(x-r) \(y+k) \(x-r) \(y) c \(x-r) \(y-k) \(x-k) \(y-r) \(x) \(y-r) c \(x+k) \(y-r) \(x+r) \(y-k) \(x+r) \(y) c f\n"
            } else { commands += "0 G 2 w \(w*0.2) \(h*0.5) m \(w*0.43) \(h*0.25) l \(w*0.8) \(h*0.78) l S\n" }
        }
        commands += "Q\n"
        return "<< /Type /XObject /Subtype /Form /BBox [0 0 \(w) \(h)] /Resources << >> /Length \(commands.utf8.count) >>\nstream\n\(commands)endstream"
    }
}

/// A bounded tokenizer for dictionary values in freshly generated PDFKit files.
/// It understands strings, escapes, comments, nested arrays/dictionaries and indirect references.
enum PDFSyntax {
    static func coordinate(_ value: Double) -> String {
        guard value.isFinite, abs(value) < 1e12 else { return "null" }
        return String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
    static func name(_ value: String) -> String {
        "/" + value.utf8.map { byte in
            if byte >= 33 && byte <= 126 && !Array("#%()/<>[]{}".utf8).contains(byte) { return String(UnicodeScalar(byte)) }
            return String(format: "#%02X", byte)
        }.joined()
    }
    static func string(_ value: String) -> String {
        if value.utf8.allSatisfy({ $0 < 128 }) { return "(" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "(", with: "\\(").replacingOccurrences(of: ")", with: "\\)").replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "\\r") + ")" }
        return "<FEFF" + value.utf16.map { String(format: "%04X", $0) }.joined() + ">"
    }
    static func dictionary(_ entries: [String:String]) -> String { "<< " + entries.keys.sorted().map { name($0) + " " + entries[$0]! }.joined(separator: " ") + " >>" }
    static func array(_ refs: [Int]) -> String { "[" + refs.map { "\($0) 0 R" }.joined(separator: " ") + "]" }
    static func reference(_ value: String) -> Int? { let p=value.split(whereSeparator: \.isWhitespace); return p.count == 3 && p[2] == "R" ? Int(p[0]) : nil }
    private static let referencePattern = try! NSRegularExpression(pattern: "(\\d+)\\s+\\d+\\s+R")
    static func references(_ value: String) -> [Int] {
        let regex = referencePattern
        return regex.matches(in:value,range:NSRange(location:0,length:(value as NSString).length)).compactMap { Int((value as NSString).substring(with:$0.range(at:1))) }
    }
    /// Byte-level search on the serialized file; no String decoding of stream payloads.
    static func contains(_ data: Data, _ needle: String) -> Bool {
        let pattern = Array(needle.utf8)
        guard !pattern.isEmpty, data.count >= pattern.count else { return false }
        // memchr is vectorized; Darwin's memmem is several times slower on
        // large image streams. Check the remaining bytes at each first byte.
        return data.withUnsafeBytes { buffer in
            pattern.withUnsafeBytes { search in
                guard let base = buffer.baseAddress, let needle = search.baseAddress else { return false }
                let first = Int32(pattern[0]), last = buffer.count - pattern.count
                var offset = 0
                while offset <= last {
                    guard let hit = memchr(base + offset, first, last - offset + 1) else { return false }
                    let position = base.distance(to: UnsafeRawPointer(hit))
                    if memcmp(base + position, needle, pattern.count) == 0 { return true }
                    offset = position + 1
                }
                return false
            }
        }
    }
    static func entries(_ text: String) throws -> [String:String] {
        var scanner = Scanner(bytes:Array(text.utf8)); scanner.skip()
        guard scanner.take("<<") else { throw ProPDFError(L("Cấu trúc dictionary PDF không hợp lệ.")) }
        var output:[String:String]=[:]
        while true {
            scanner.skip(); if scanner.take(">>") { break }
            guard scanner.index < scanner.bytes.count, scanner.bytes[scanner.index] == 47 else { throw ProPDFError(L("Thiếu khóa dictionary PDF.")) }
            let key=try scanner.value(); let value=try scanner.value()
            output[String(key.dropFirst())]=value
            guard output.count <= 10000 else { throw ProPDFError(L("Dictionary PDF quá lớn.")) }
        }
        return output
    }
    struct Scanner {
        var bytes:[UInt8]; var index=0
        mutating func skip() {
            while index<bytes.count {
                if [0,9,10,12,13,32].contains(bytes[index]) { index += 1 }
                else if bytes[index]==37 { while index<bytes.count && bytes[index] != 10 && bytes[index] != 13 { index += 1 } }
                else { break }
            }
        }
        mutating func take(_ string:String) -> Bool { let b=Array(string.utf8); guard index+b.count<=bytes.count,Array(bytes[index..<index+b.count])==b else{return false};index += b.count;return true }
        mutating func value(depth:Int=0) throws -> String {
            guard depth<100 else { throw ProPDFError(L("Dictionary PDF lồng quá sâu.")) }
            skip();let start=index;guard index<bytes.count else {throw ProPDFError(L("PDF kết thúc bất ngờ."))}
            if take("<<") {
                while true {skip();if take(">>"){break};_ = try value(depth:depth+1)}
            } else if take("[") {
                while true {skip();if take("]"){break};_ = try value(depth:depth+1)}
            } else if take("(") {
                var nesting=1
                while index<bytes.count && nesting>0 {
                    let b=bytes[index];index += 1
                    if b==92 {if index<bytes.count{index += 1}}
                    else if b==40{nesting += 1}else if b==41{nesting -= 1}
                }
                guard nesting==0 else{throw ProPDFError(L("Chuỗi PDF chưa kết thúc."))}
            } else if take("<") {
                while index<bytes.count && bytes[index] != 62 {index += 1};guard take(">") else{throw ProPDFError(L("Chuỗi hex PDF chưa kết thúc."))}
            } else {
                if bytes[index]==47{index += 1}
                while index<bytes.count && ![0,9,10,12,13,32,40,41,60,62,91,93,47,37].contains(bytes[index]){index += 1}
                guard index>start else{throw ProPDFError(L("Token PDF không hợp lệ."))}
                let token=String(decoding:bytes[start..<index],as:UTF8.self)
                if Int(token) != nil {
                    let end=index;skip();let second=index
                    while index<bytes.count && bytes[index]>=48 && bytes[index]<=57{index += 1}
                    if index>second {skip();if index<bytes.count && bytes[index]==82 {index += 1}else{index=end}}else{index=end}
                }
            }
            return String(decoding:bytes[start..<index],as:UTF8.self)
        }
    }
}
struct PDFIncrementalEditor {
    let raw:Data
    let text:NSString
    let previousXref:Int
    let root:Int
    var trailer:[String:String]
    let objectEnds:[Int:Int]
    let objects:[Int:Int] // object number -> byte offset, generation 0 from PDFKit
    var nextID:Int
    var updates:[Int:String]=[:]
    init(_ data:Data, allowEncryptedStreamRepair: Bool = false) throws {
        raw=data
        // Latin-1 maps each byte to one UTF-16 unit, so NSString offsets stay byte offsets.
        guard data.count < 500_000_000, let decoded=NSString(data:data,encoding:String.Encoding.isoLatin1.rawValue) else{throw ProPDFError(L("PDF quá lớn để xuất biểu mẫu (giới hạn 500 MB)."))}
        text=decoded
        let tail=String(decoding:data.suffix(4096),as:UTF8.self)
        let regex=Self.startXref
        guard let match=regex.matches(in:tail,range:NSRange(location:0,length:(tail as NSString).length)).last,let offset=Int((tail as NSString).substring(with:match.range(at:1))),offset<text.length else{throw ProPDFError(L("Không tìm thấy xref PDF."))}
        previousXref=offset
        let xref=text.substring(from:offset),lines=xref.components(separatedBy:.newlines)
        guard lines.first=="xref" else{throw ProPDFError(L("PDFKit chưa xuất xref dạng bảng; biểu mẫu chưa được ghi."))}
        var found:[Int:Int]=[:],cursor=1
        while cursor<lines.count {
            let line=lines[cursor].trimmingCharacters(in:.whitespaces);cursor += 1
            if line.isEmpty{continue};if line=="trailer"{break}
            let parts=line.split(whereSeparator:\.isWhitespace)
            guard parts.count==2,let first=Int(parts[0]),let count=Int(parts[1]),count>=0,count<=1_000_000,cursor+count<=lines.count else{throw ProPDFError(L("Xref PDF không hợp lệ."))}
            for n in 0..<count {
                let row=lines[cursor+n].split(whereSeparator:\.isWhitespace)
                guard row.count==3,let objectOffset=Int(row[0]),let generation=Int(row[1]) else{throw ProPDFError(L("Mục xref PDF không hợp lệ."))}
                if row[2]=="n" {guard generation==0,objectOffset>=0,objectOffset<offset else{throw ProPDFError(L("Thế hệ đối tượng PDF không hỗ trợ."))};found[first+n]=objectOffset}
            }
            cursor += count
        }
        trailer=try PDFSyntax.entries(lines[cursor...].joined(separator:"\n"))
        guard (allowEncryptedStreamRepair || trailer["Encrypt"]==nil),let rootID=trailer["Root"].flatMap(PDFSyntax.reference) else{throw ProPDFError(L("Cần xuất bản PDF không mã hóa trước khi tạo cấu trúc biểu mẫu."))}
        let sorted = found.sorted { $0.value < $1.value }
        objectEnds = Dictionary(uniqueKeysWithValues: sorted.enumerated().map { index, pair in (pair.key, index+1 < sorted.count ? sorted[index+1].value : offset) })
        root=rootID;objects=found;nextID=max((Int(trailer["Size"] ?? "") ?? 0), (found.keys.max() ?? 0)+1)
    }
    private static let startXref=try! NSRegularExpression(pattern:"startxref\\s+(\\d+)\\s+%%EOF")
    mutating func repairEmbeddedFontStreamLengths() {
        for id in objects.keys.sorted() {
            // Inspect only the dictionary head; read the stream body for a match.
            guard var dictionary = try? self.dictionary(id),
                  dictionary["Length"] == nil, Int(dictionary["Length1"] ?? "") != nil,
                  let source = try? body(id),
                  let start = source.range(of: "stream\n"),
                  let end = source.range(of: "endstream", options: .backwards), start.upperBound < end.lowerBound,
                  source[end.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("endobj") else { continue }
            var payloadEnd = end.lowerBound
            if source[source.index(before: payloadEnd)] == "\n" { payloadEnd = source.index(before: payloadEnd) }
            if payloadEnd > start.upperBound, source[source.index(before: payloadEnd)] == "\r" { payloadEnd = source.index(before: payloadEnd) }
            let payload = String(source[start.upperBound..<payloadEnd])
            guard let bytes = payload.data(using: .isoLatin1) else { continue }
            dictionary["Length"] = String(bytes.count)
            updates[id] = PDFSyntax.dictionary(dictionary) + "\nstream\n" + payload + "\nendstream"
        }
    }
    /// Only names, references and booleans change; encrypted strings/streams stay opaque.
    mutating func repairEncryptedFormResources() {
        guard let catalog = try? dictionary(root), let formID = catalog["AcroForm"].flatMap(PDFSyntax.reference),
              var form = try? dictionary(formID), var resources = try? resolveDictionary(form["DR"]),
              var fonts = try? resolveDictionary(resources["Font"]), let font = fonts["VioForm"] else { return }
        if fonts["Helvetica"] == nil { fonts["Helvetica"] = font }
        resources["Font"] = PDFSyntax.dictionary(fonts); form["DR"] = PDFSyntax.dictionary(resources)
        var live = Set<Int>()
        for id in objects.keys {
            guard let page = try? dictionary(id), page["Type"] == "/Page", let annots = page["Annots"], let resolved = try? resolve(annots) else { continue }
            live.formUnion(PDFSyntax.references(resolved).filter { (try? dictionary($0))?["Subtype"] == "/Widget" })
        }
        func descendants(_ root: Int) -> Set<Int> {
            var seen = Set<Int>(), pending = [root]
            while let id = pending.popLast(), seen.count < 10000 {
                guard seen.insert(id).inserted, let node = try? dictionary(id) else { continue }
                if let kids = node["Kids"], let resolved = try? resolve(kids) { pending.append(contentsOf: PDFSyntax.references(resolved)) }
            }
            return seen
        }
        var roots = PDFSyntax.references((try? resolve(form["Fields"] ?? "[]")) ?? "[]")
        roots.removeAll { root in
            let tree = descendants(root)
            return tree.isDisjoint(with: live) && tree.contains { (try? dictionary($0))?["MoPDFFieldKind"] != nil }
        }
        // Encryption can clone the old field tree separately from page annotations.
        // Reconcile by page membership; encrypted names and values remain untouched.
        for id in live.sorted() where (try? dictionary(id))?["MoPDFFieldKind"] != nil {
            var parent = id, seen = Set<Int>()
            while let next = (try? dictionary(parent))?["Parent"].flatMap(PDFSyntax.reference), seen.insert(parent).inserted { parent = next }
            if !roots.contains(parent) { roots.append(parent) }
        }
        form["Fields"] = PDFSyntax.array(roots)
        let widgets = live.compactMap { try? dictionary($0) }
        if !widgets.isEmpty, widgets.contains(where: { $0["MoPDFFieldID"] != nil }), widgets.allSatisfy({ $0["AP"] != nil }) {
            // Their explicit appearances are already present; regeneration can discard Unicode glyphs.
            form["NeedAppearances"] = "false"
        }
        updates[formID] = PDFSyntax.dictionary(form)
    }
    mutating func allocate()->Int{defer{nextID += 1};return nextID}
    func body(_ id:Int) throws->String {
        guard let offset=objects[id] else{throw ProPDFError(L("Không tìm thấy đối tượng PDF."))}
        let end=objectEnds[id] ?? previousXref
        let chunk=text.substring(with:NSRange(location:offset,length:end-offset))
        guard let start=chunk.range(of:"obj") else{throw ProPDFError(L("Đầu đối tượng PDF không hợp lệ."))}
        return String(chunk[start.upperBound...]).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    /// The start of an object. A complete dictionary ends before its stream
    /// payload, so most lookups never copy image or font data.
    private func head(_ id:Int,limit:Int) throws->(text:String,complete:Bool) {
        guard let offset=objects[id] else{throw ProPDFError(L("Không tìm thấy đối tượng PDF."))}
        let end=objectEnds[id] ?? previousXref,length=min(end-offset,limit)
        let chunk=text.substring(with:NSRange(location:offset,length:length))
        guard let start=chunk.range(of:"obj") else{throw ProPDFError(L("Đầu đối tượng PDF không hợp lệ."))}
        return (String(chunk[start.upperBound...]).trimmingCharacters(in:.whitespacesAndNewlines),length==end-offset)
    }
    func dictionary(_ id:Int) throws->[String:String] {
        if let update=updates[id] { return try PDFSyntax.entries(update) }
        let prefix=try head(id,limit:4096)
        if prefix.complete { return try PDFSyntax.entries(prefix.text) }
        // A truncated prefix cannot contain the top-level ">>"; parsing it
        // either returns the complete dictionary or fails and reads the object.
        if let parsed=try? PDFSyntax.entries(prefix.text) { return parsed }
        return try PDFSyntax.entries(body(id))
    }
    func resolve(_ value:String) throws->String{if let id=PDFSyntax.reference(value){return try updates[id] ?? body(id)};return value}
    func resolveDictionary(_ value:String?) throws->[String:String] {
        guard let value else{return [:]}
        if let id=PDFSyntax.reference(value) { return try dictionary(id) }
        return try PDFSyntax.entries(value)
    }
    func finish()->Data {
        var output=raw;output.append(Data("\n".utf8));var offsets:[Int:Int]=[:]
        for id in updates.keys.sorted(){offsets[id]=output.count;output.append("\(id) 0 obj\n\(updates[id]!)\nendobj\n".data(using: .isoLatin1)!)}
        let xref=output.count;output.append(Data("xref\n".utf8))
        for id in offsets.keys.sorted(){output.append(Data("\(id) 1\n".utf8));output.append(Data(String(format:"%010d 00000 n \n",offsets[id]!).utf8))}
        var newTrailer=trailer;newTrailer["Size"]=String(nextID);newTrailer["Prev"]=String(previousXref)
        output.append(Data("trailer\n\(PDFSyntax.dictionary(newTrailer))\nstartxref\n\(xref)\n%%EOF\n".utf8));return output
    }
}

/// Saving keeps the document's own outline (bookmarks) in the written PDF.
extension PDFIncrementalEditor {
    func pageObjectIDs() throws -> [Int] {
        let catalog=try dictionary(root);guard let pages=catalog["Pages"].flatMap(PDFSyntax.reference) else {throw ProPDFError(L("PDF thiếu cây trang."))}
        var seen=Set<Int>()
        func visit(_ id:Int,depth:Int) throws -> [Int] {
            guard depth<64,seen.insert(id).inserted else {throw ProPDFError(L("Cây trang PDF có vòng lặp."))}
            let dict=try dictionary(id);if dict["Type"]=="/Page" {return [id]}
            guard let kids=dict["Kids"] else {throw ProPDFError(L("Cây trang thiếu danh sách con."))}
            return try PDFSyntax.references(resolve(kids)).flatMap {try visit($0,depth:depth+1)}
        }
        return try visit(pages,depth:0)
    }
    @MainActor mutating func writeOutlines(_ outline:PDFOutline?,document:PDFDocument) throws {
        guard let outline else {return};var catalog=try dictionary(root)
        guard outline.numberOfChildren>0 else {catalog.removeValue(forKey:"Outlines");updates[root]=PDFSyntax.dictionary(catalog);return}
        let pages=try pageObjectIDs();guard pages.count==document.pageCount else {throw ProPDFError(L("Không xác minh được trang đích mục lục."))}
        let rootID=allocate();var count=0
        func dest(_ value:PDFDestination) throws -> String {
            guard let page=value.page else {throw ProPDFError(L("Mục lục thiếu trang đích."))};let index=document.index(for:page)
            guard pages.indices.contains(index),value.point.x.isFinite,value.point.y.isFinite else {throw ProPDFError(L("Mục lục trỏ tới trang không còn trong tài liệu."))}
            return "[\(pages[index]) 0 R /XYZ \(PDFSyntax.coordinate(Double(value.point.x))) \(PDFSyntax.coordinate(Double(value.point.y))) \(value.zoom>0 && value.zoom<=1000 ? PDFSyntax.coordinate(Double(value.zoom)):"null")]"
        }
        func group(_ parent:PDFOutline,_ parentID:Int,_ depth:Int) throws -> (Int,Int,Int) {
            guard depth<64,count<10000 else {throw ProPDFError(L("Mục lục quá lớn hoặc lồng quá sâu."))}
            let ids=(0..<parent.numberOfChildren).map {_ in allocate()};var total=ids.count
            for i in ids.indices {
                guard let child=parent.child(at:i) else {throw ProPDFError(L("Không đọc được mục lục."))};count+=1
                var dict=["Title":PDFSyntax.string(child.label ?? ""),"Parent":"\(parentID) 0 R"]
                if i>0 {dict["Prev"]="\(ids[i-1]) 0 R"};if i+1<ids.count {dict["Next"]="\(ids[i+1]) 0 R"}
                if let destination=child.destination ?? (child.action as? PDFActionGoTo)?.destination {dict["Dest"]=try dest(destination)}
                else if let action=child.action as? PDFActionURL,let url=action.url {dict["A"]="<< /S /URI /URI \(PDFSyntax.string(url.absoluteString)) >>"}
                else if let action=child.action as? PDFActionNamed {
                    let names=[1:"NextPage",2:"PrevPage",3:"FirstPage",4:"LastPage",5:"GoBack",6:"GoForward",7:"GoToPage",8:"Find",9:"Print",10:"ZoomIn",11:"ZoomOut"]
                    if let name=names[action.name.rawValue] {dict["A"]="<< /S /Named /N /\(name) >>"}
                } else if let action=child.action as? PDFActionRemoteGoTo {
                    dict["A"]="<< /S /GoToR /F \(PDFSyntax.string(action.url.path)) /D [\(action.pageIndex) /XYZ \(PDFSyntax.coordinate(Double(action.point.x))) \(PDFSyntax.coordinate(Double(action.point.y))) null] >>"
                }
                if child.numberOfChildren>0 {let nested=try group(child,ids[i],depth+1);dict["First"]="\(nested.0) 0 R";dict["Last"]="\(nested.1) 0 R";dict["Count"]=String(child.isOpen ? nested.2:-nested.2);total+=nested.2}
                updates[ids[i]]=PDFSyntax.dictionary(dict)
            }
            return (ids.first!,ids.last!,total)
        }
        let children=try group(outline,rootID,0)
        updates[rootID]="<< /Type /Outlines /First \(children.0) 0 R /Last \(children.1) 0 R /Count \(children.2) >>"
        catalog["Outlines"]="\(rootID) 0 R";updates[root]=PDFSyntax.dictionary(catalog)
    }
}

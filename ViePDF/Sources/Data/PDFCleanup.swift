import AppKit
import PDFKit

struct PDFCleanupOptions: Sendable {
    var metadata=true
    var attachments=true
    var actions=true
    var comments=false
    var rasterOnly=false
}
@MainActor
enum PDFCleanupService {
    static func clean(_ source:PDFDocument,options:PDFCleanupOptions,progress:(Double)->Void) async throws -> Data {
        guard source.pageCount>0,source.pageCount<=500 else { throw ProPDFError(L("Làm sạch tối đa 500 trang mỗi lượt.")) }
        if options.rasterOnly {
            let result=PDFDocument()
            for index in 0..<source.pageCount {
                try Task.checkCancellation()
                guard let page=source.page(at:index) else { throw ProPDFError(L("Không đọc được trang.")) }
                let raster=try PageRasterizer.raster(page,maxDimension:2400), image=try PageRasterizer.image(raster)
                guard let replacement=PDFPage(image:image) else { throw ProPDFError(L("Không tạo được trang ảnh.")) }
                let original=page.bounds(for:.cropBox),rotated=page.rotation%180 != 0
                let box=CGRect(origin:.zero,size:rotated ? CGSize(width:original.height,height:original.width):original.size)
                replacement.setBounds(box,for:.mediaBox);replacement.setBounds(box,for:.cropBox);result.insert(replacement,at:result.pageCount)
                progress(Double(index+1)/Double(source.pageCount));await Task.yield()
            }
            let strict=PDFCleanupOptions(metadata:true,attachments:true,actions:true,comments:true,rasterOnly:false)
            return try FormPDFWriter.data(result,cleanup:strict)
        }
        let copy=try SearchableOCRService.workingCopy(source)
        if !options.metadata { copy.documentAttributes=source.documentAttributes }
        let data=try FormPDFWriter.data(copy,cleanup:options)
        try Task.checkCancellation()
        guard let check=PDFDocument(data:data),check.pageCount==source.pageCount else { throw ProPDFError(L("Không xác minh được bản làm sạch.")) }
        progress(1);return data
    }
}
extension PDFSyntax {
    static func arrayValues(_ value:String) throws -> [String] {
        var scanner=Scanner(bytes:Array(value.utf8));scanner.skip();guard scanner.take("[") else { throw ProPDFError(L("Danh sách tham chiếu không hợp lệ.")) }
        var result:[String]=[]
        while true { scanner.skip();if scanner.take("]") { break };result.append(try scanner.value());guard result.count<1_000_000 else { throw ProPDFError(L("Danh sách PDF quá lớn.")) } }
        return result
    }
    static func structuralReferences(_ value:String,depth:Int=0) throws -> [Int] {
        guard depth<100 else { throw ProPDFError(L("PDF lồng quá sâu.")) }
        if let ref=reference(value) { return [ref] }
        let text=value.trimmingCharacters(in:.whitespacesAndNewlines)
        if text.hasPrefix("<<") { return try entries(text).values.flatMap { try structuralReferences($0,depth:depth+1) } }
        if text.hasPrefix("[") { return try arrayValues(text).flatMap { try structuralReferences($0,depth:depth+1) } }
        return []
    }
}
extension PDFIncrementalEditor {
    /// A fresh reachable-object file, never an incremental metadata-only update.
    mutating func cleanedRewrite(_ options:PDFCleanupOptions) throws -> Data {
        var visited=Set<Int>(),pending=[root],bodies:[Int:String]=[:]
        if !options.metadata, let info=trailer["Info"].flatMap(PDFSyntax.reference) { pending.append(info) }
        func isUnsafeAction(_ value:String) -> Bool {
            guard let dictionary=try? resolveDictionary(value) else { return false }
            return ["/JavaScript","/Launch","/SubmitForm","/ImportData"].contains(dictionary["S"] ?? "")
        }
        func cleaned(_ value:String,depth:Int=0) throws -> String {
            guard depth<100 else { throw ProPDFError(L("PDF lồng quá sâu.")) }
            if value.trimmingCharacters(in:.whitespacesAndNewlines).hasPrefix("<<") {
                var dict=try PDFSyntax.entries(value)
                if options.metadata { dict.removeValue(forKey:"Metadata"); if dict["Subtype"] != nil && dict["Subtype"] != "/Widget" { dict.removeValue(forKey:"T");dict.removeValue(forKey:"M") } }
                if options.attachments { for key in ["EmbeddedFiles","AF","EF"] { dict.removeValue(forKey:key) } }
                if options.actions {
                    for key in ["AA","JS","JavaScript","RichMediaContent","RichMediaSettings"] { dict.removeValue(forKey:key) }
                    for key in ["A","OpenAction"] { if let action=dict[key],isUnsafeAction(action) { dict.removeValue(forKey:key) } }
                }
                if let annots=dict["Annots"], options.attachments || options.comments {
                    let tokens=try PDFSyntax.arrayValues(try resolve(annots))
                    dict["Annots"]="["+(try tokens.filter { value in
                        let a=try resolveDictionary(value),type=a["Subtype"] ?? ""
                        if options.attachments,type=="/FileAttachment" { return false }
                        return !options.comments || type=="/Widget"
                    }).joined(separator:" ")+"]"
                }
                for key in dict.keys { dict[key]=try cleaned(dict[key]!,depth:depth+1) }
                return PDFSyntax.dictionary(dict)
            }
            if value.trimmingCharacters(in:.whitespacesAndNewlines).hasPrefix("[") { return "["+(try PDFSyntax.arrayValues(value).map { try cleaned($0,depth:depth+1) }).joined(separator:" ")+"]" }
            return value
        }
        while let id=pending.popLast() {
            guard visited.insert(id).inserted else { continue }
            guard visited.count<1_000_000 else { throw ProPDFError(L("PDF có quá nhiều đối tượng.")) }
            let original=try updates[id] ?? body(id)
            var scanner=PDFSyntax.Scanner(bytes:Array(original.utf8));let value=try scanner.value()
            let replacement=try cleaned(value)
            var rest=String(decoding:scanner.bytes[scanner.index...],as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
            if rest.hasSuffix("endobj") { rest=String(rest.dropLast(6)).trimmingCharacters(in:.whitespacesAndNewlines) }
            // Preserve opaque stream bytes through the original Latin-1 substring, not UTF-8 reconstruction.
            if let range=original.range(of:value) { rest=String(original[range.upperBound...]).trimmingCharacters(in:.whitespacesAndNewlines);if rest.hasSuffix("endobj") { rest=String(rest.dropLast(6)).trimmingCharacters(in:.whitespacesAndNewlines) } }
            bodies[id]=replacement+(rest.isEmpty ? "" : "\n"+rest)
            pending.append(contentsOf:try PDFSyntax.structuralReferences(replacement))
        }
        var output=Data("%PDF-2.0\n%\u{00E2}\u{00E3}\u{00CF}\u{00D3}\n".data(using:.isoLatin1)!),offsets:[Int:Int]=[:]
        for id in bodies.keys.sorted() {
            offsets[id]=output.count
            guard let data="\(id) 0 obj\n\(bodies[id]!)\nendobj\n".data(using:.isoLatin1) else { throw ProPDFError(L("Không ghi được đối tượng PDF.")) };output.append(data)
        }
        let xref=output.count,size=(offsets.keys.max() ?? 0)+1
        output.append(Data("xref\n0 \(size)\n0000000000 65535 f \n".utf8))
        for id in 1..<size { output.append(Data((offsets[id].map { String(format:"%010d 00000 n \n",$0) } ?? "0000000000 00000 f \n").utf8)) }
        var final=["Size":String(size),"Root":"\(root) 0 R"]
        if !options.metadata,let info=trailer["Info"] { final["Info"]=info }
        output.append(Data("trailer\n\(PDFSyntax.dictionary(final))\nstartxref\n\(xref)\n%%EOF\n".utf8));return output
    }
}

/// Renders a page with its annotations into pixels (used when redaction
/// rebuilds pages as images).
struct PageRaster: Sendable {
    let width: Int
    let height: Int
    let displayedSize: CGSize
    let pixels: Data
}

@MainActor
enum PageRasterizer {
    static func raster(_ page: PDFPage, maxDimension: Int = 1000) throws -> PageRaster {
        let crop = page.bounds(for: .cropBox)
        guard [crop.minX, crop.minY, crop.width, crop.height].allSatisfy(\.isFinite), crop.width > 0, crop.height > 0 else { throw ProPDFError(L("Khung trang không hợp lệ.")) }
        let size = page.rotation % 180 == 0 ? crop.size : CGSize(width: crop.height, height: crop.width)
        let factor = CGFloat(max(1, min(2000, maxDimension))) / max(size.width, size.height)
        let width = max(1, Int((size.width * factor).rounded())), height = max(1, Int((size.height * factor).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue) else { throw ProPDFError(L("Không đủ bộ nhớ để dựng trang.")) }
        let target = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(NSColor.white.cgColor); context.fill(target)
        // pageRef still has its original boxes/rotation after an unsaved crop or rotation.
        // Use the live PDFPage geometry for both page content and annotation overlays.
        context.scaleBy(x: CGFloat(width)/size.width, y: CGFloat(height)/size.height)
        let transform: CGAffineTransform
        switch (page.rotation % 360 + 360) % 360 {
        case 90: transform = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: -crop.minY, ty: crop.maxX)
        case 180: transform = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: crop.maxX, ty: crop.maxY)
        case 270: transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: crop.maxY, ty: -crop.minX)
        default: transform = CGAffineTransform(translationX: -crop.minX, y: -crop.minY)
        }
        context.concatenate(transform)
        if let reference = page.pageRef {
            context.drawPDFPage(reference)
        } else {
            page.draw(with: .cropBox, to: context)
        }
        for annotation in page.annotations where annotation.shouldDisplay { annotation.draw(with: .cropBox, in: context) }
        guard let pixels = context.data else { throw ProPDFError(L("Không thể đọc ảnh trang.")) }
        return PageRaster(width: width, height: height, displayedSize: size, pixels: Data(bytes: pixels, count: width * height * 4))
    }

    static func image(_ raster: PageRaster) throws -> NSImage {
        guard let provider = CGDataProvider(data: raster.pixels as CFData), let image = CGImage(width: raster.width, height: raster.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: raster.width*4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            throw ProPDFError(L("Không tạo được ảnh trang."))
        }
        return NSImage(cgImage: image, size: raster.displayedSize)
    }
}

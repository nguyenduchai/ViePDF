import AppKit
import PDFKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

struct OCRWord: Equatable, Sendable {
    var text: String
    var bounds: CGRect // normalized like OCRTextLine.bounds
}

struct OCRTextLine: Identifiable, Equatable, Sendable {
    var id = UUID()
    var text: String
    var bounds: CGRect // normalized, bottom-left origin in the displayed crop box
    /// Word boxes from recognition. Used only while `text` is still the
    /// recognized text; a line corrected in review falls back to the line box.
    var words: [OCRWord] = []
    var recognizedText: String = ""
    init(id: UUID = UUID(), text: String, bounds: CGRect, words: [OCRWord] = []) {
        self.id = id; self.text = text; self.bounds = bounds; self.words = words; recognizedText = text
    }
    var usableWords: [OCRWord]? {
        guard words.count > 1, text == recognizedText, words.map(\.text).joined(separator: " ") == text.split(whereSeparator: \.isWhitespace).joined(separator: " ") else { return nil }
        return words
    }
}

@MainActor
enum SearchableOCRService {
    struct BatchOutput {
        let document: PDFDocument
        let recognizedPages: Int
        let skippedPages: Int
        let emptyPages: Int
        let lineCount: Int
    }

    /// Independent decrypted copy for OCR and comparison; source files stay untouched.
    static func workingCopy(_ source: PDFDocument) throws -> PDFDocument {
        guard !source.isLocked else { throw ProPDFError(L("Cần mở khóa PDF trước khi xử lý.")) }
        // PDFKit retains /Encrypt when serializing an unlocked encrypted document.
        // Build an independent plaintext working catalog, then reapply protection at output.
        let input: PDFDocument
        if source.isEncrypted {
            input = PDFDocument(); input.documentAttributes = source.documentAttributes
            for index in 0..<source.pageCount {
                guard let page = source.page(at: index)?.copy() as? PDFPage else { throw ProPDFError(L("Không sao chép được trang PDF đã mở khóa.")) }
                input.insert(page, at: input.pageCount)
            }
            func mapped(_ destination: PDFDestination) -> PDFDestination? {
                guard let original = destination.page else { return nil }
                let index = source.index(for: original)
                guard index >= 0, index < input.pageCount, let page = input.page(at: index) else { return nil }
                let copy = PDFDestination(page: page, at: destination.point); copy.zoom = destination.zoom; return copy
            }
            func outlineCopy(_ original: PDFOutline) -> PDFOutline {
                let copy = PDFOutline(); copy.label = original.label
                if let destination = original.destination, let target = mapped(destination) { copy.destination = target }
                else { copy.action = original.action }
                for index in 0..<original.numberOfChildren { if let child = original.child(at: index) { copy.insertChild(outlineCopy(child), at: index) } }
                copy.isOpen = original.isOpen; return copy
            }
            if let root = source.outlineRoot { input.outlineRoot = outlineCopy(root) }
            for index in 0..<input.pageCount {
                let originals = source.page(at: index)?.annotations ?? []
                let copies = input.page(at: index)?.annotations ?? []
                for (original, copy) in zip(originals, copies) {
                    if let action = original.action as? PDFActionGoTo, let destination = mapped(action.destination) { copy.action = PDFActionGoTo(destination: destination) }
                }
            }
        } else { input = source }
        guard let document = PDFDocument(data: try FormPDFWriter.data(input)) else {
            throw ProPDFError(L("Không thể tạo bản làm việc PDF."))
        }
        return document
    }

    /// Work on an isolated document. A failure or cancellation never publishes a partial PDF.
    static func makeSearchable(_ source: PDFDocument, languages: [String], preprocessing: OCRPreprocessingOptions = OCRPreprocessingOptions(), progress: (Double) -> Void) async throws -> BatchOutput {
        try Task.checkCancellation()
        guard !source.isLocked, source.pageCount > 0, source.pageCount <= 500 else {
            throw ProPDFError(L("OCR hàng loạt hỗ trợ PDF đã mở khóa, tối đa 500 trang mỗi file."))
        }
        let document = try workingCopy(source)
        for index in 0..<document.pageCount { if let page = document.page(at: index) { ObjectGeometry.restoreStoredStyle(on: page) } }
        // Save internal destinations before replacing pages, including nested outlines and links.
        var destinations: [(PDFOutline?, Int?, Int?, Int, CGPoint, CGFloat)] = []
        func record(_ destination: PDFDestination?, outline: PDFOutline? = nil, ownerIndex: Int? = nil, annotationIndex: Int? = nil) {
            guard let destination, let page = destination.page else { return }
            let index = document.index(for: page)
            if index >= 0, index < document.pageCount { destinations.append((outline, ownerIndex, annotationIndex, index, destination.point, destination.zoom)) }
        }
        func walk(_ outline: PDFOutline) {
            record(outline.destination ?? (outline.action as? PDFActionGoTo)?.destination, outline: outline)
            for index in 0..<outline.numberOfChildren { if let child = outline.child(at: index) { walk(child) } }
        }
        if let root = document.outlineRoot { walk(root) }
        for index in 0..<document.pageCount {
            for (offset, annotation) in (document.page(at: index)?.annotations ?? []).enumerated() {
                record((annotation.action as? PDFActionGoTo)?.destination, ownerIndex: index, annotationIndex: offset)
            }
        }
        var recognized = 0, skipped = 0, empty = 0, lineCount = 0
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            guard let page = document.page(at: index) else { throw ProPDFError(L("Không đọc được trang %@." , String(describing: index + 1))) }
            if hasStoredText(page) { skipped += 1 }
            else {
                var lines: [OCRTextLine]
                if preprocessing.enabled {
                    let prepared = try await OCRImagePreparation.prepare(render(page), options: preprocessing)
                    lines = try await OCRService.shared.recognizeLines(imageData: prepared.data, languages: languages, wordBoxes: true)
                    lines = lines.compactMap { line in
                        let bounds=prepared.originalBounds(line.bounds)
                        guard !bounds.isNull, !bounds.isEmpty else { return nil }
                        let words = line.words.compactMap { word -> OCRWord? in let box=prepared.originalBounds(word.bounds); return box.isNull || box.isEmpty ? nil : OCRWord(text:word.text,bounds:box) }
                        return OCRTextLine(id:line.id,text:line.text,bounds:bounds,words:words.count == line.words.count ? words : [])
                    }
                } else {
                    lines = try await OCRService.shared.recognizeLines(image: OCRImage(image: renderImage(page)), languages: languages, wordBoxes: true)
                }
                try Task.checkCancellation()
                if lines.isEmpty { empty += 1 }
                else {
                    let replacement = try searchablePage(page, lines: lines)
                    document.removePage(at: index); document.insert(replacement, at: index)
                    recognized += 1; lineCount += lines.count
                }
            }
            progress(Double(index + 1) / Double(document.pageCount)); await Task.yield()
        }
        for (outline, ownerIndex, annotationIndex, index, point, zoom) in destinations {
            guard let page = document.page(at: index) else { continue }
            let destination = PDFDestination(page: page, at: point); destination.zoom = zoom
            if let outline { outline.destination = destination }
            if let ownerIndex, let annotationIndex, let annotations = document.page(at: ownerIndex)?.annotations, annotations.indices.contains(annotationIndex) {
                annotations[annotationIndex].action = PDFActionGoTo(destination: destination)
            }
        }
        try Task.checkCancellation()
        return BatchOutput(document: document, recognizedPages: recognized, skippedPages: skipped, emptyPages: empty, lineCount: lineCount)
    }
    /// PDFView can expose Live Text that does not exist in the PDF content stream.
    /// Inspect stored text operators so a scan remains eligible for persistent OCR.
    static func hasStoredText(_ page: PDFPage) -> Bool {
        guard let ref = page.pageRef, let table = CGPDFOperatorTableCreate() else { return false }
        let stream = CGPDFContentStreamCreateWithPage(ref)
        let probe = StoredTextProbe(table: table)
        CGPDFOperatorTableSetCallback(table, "Tj", StoredTextProbe.text)
        CGPDFOperatorTableSetCallback(table, "TJ", StoredTextProbe.array)
        CGPDFOperatorTableSetCallback(table, "'", StoredTextProbe.text)
        CGPDFOperatorTableSetCallback(table, "\"", StoredTextProbe.text)
        CGPDFOperatorTableSetCallback(table, "Do", StoredTextProbe.form)
        CGPDFScannerScan(CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(probe).toOpaque()))
        return probe.found
    }
    static func originalPoint(_ point: CGPoint, crop: CGRect, rotation: Int) -> CGPoint {
        let u = point.x, v = point.y
        let p: CGPoint
        switch (rotation % 360 + 360) % 360 {
        case 90: p = CGPoint(x: 1-v, y: u)
        case 180: p = CGPoint(x: 1-u, y: 1-v)
        case 270: p = CGPoint(x: v, y: 1-u)
        default: p = point
        }
        return CGPoint(x: crop.minX + p.x * crop.width, y: crop.minY + p.y * crop.height)
    }
    static func render(_ page: PDFPage, maxDimension: CGFloat = 2400) throws -> Data {
        let image = try renderImage(page, maxDimension: maxDimension)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw ProPDFError(L("Không thể render trang OCR.")) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ProPDFError(L("Không thể mã hóa trang OCR.")) }
        return data as Data
    }
    /// The displayed crop box (rotation included) in 8-bit gray, long side
    /// `maxDimension` px. On synthetic Vietnamese scans 2400 px gave the lowest
    /// error of 2000/2400/3000 px and 200/300/400 dpi.
    static func renderImage(_ page: PDFPage, maxDimension: CGFloat = 2400) throws -> CGImage {
        guard let ref = page.pageRef else { throw ProPDFError(L("Không đọc được dữ liệu trang để OCR.")) }
        let crop = page.bounds(for: .cropBox), rotated = page.rotation % 180 != 0
        let size = rotated ? CGSize(width: crop.height, height: crop.width) : crop.size
        guard size.width > 0, size.height > 0 else { throw ProPDFError(L("Kích thước trang không hợp lệ.")) }
        let factor = maxDimension / max(size.width, size.height)
        let width = max(1, Int(size.width * factor)), height = max(1, Int(size.height * factor))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw ProPDFError(L("Không đủ bộ nhớ để OCR trang.")) }
        let target = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 1, alpha: 1); context.fill(target); context.interpolationQuality = .high
        context.scaleBy(x:CGFloat(width)/size.width,y:CGFloat(height)/size.height)
        let transform:CGAffineTransform
        switch (page.rotation % 360 + 360) % 360 {
        case 90:transform=CGAffineTransform(a:0,b:-1,c:1,d:0,tx:-crop.minY,ty:crop.maxX)
        case 180:transform=CGAffineTransform(a:-1,b:0,c:0,d:-1,tx:crop.maxX,ty:crop.maxY)
        case 270:transform=CGAffineTransform(a:0,b:1,c:-1,d:0,tx:crop.maxY,ty:-crop.minX)
        default:transform=CGAffineTransform(translationX:-crop.minX,y:-crop.minY)
        }
        context.concatenate(transform)
        context.drawPDFPage(ref)
        guard let image = context.makeImage() else { throw ProPDFError(L("Không thể render trang OCR.")) }
        return image
    }
    static func searchablePage(_ original: PDFPage, lines: [OCRTextLine]) throws -> PDFPage {
        guard let reference = original.pageRef else { throw ProPDFError(L("Không đọc được trang gốc.")) }
        var media = original.bounds(for: .mediaBox)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &media, nil) else { throw ProPDFError(L("Không thể tạo lớp chữ OCR.")) }
        context.beginPDFPage(nil)
        context.drawPDFPage(reference) // keep the original vectors and scan, without rendering a new bitmap
        let crop = original.bounds(for: .cropBox)
        let rotation = (original.rotation % 360 + 360) % 360
        let displayedWidth = rotation % 180 == 0 ? crop.width : crop.height
        let displayedHeight = rotation % 180 == 0 ? crop.height : crop.width
        // Each recognized word is placed over its own box; the space after a
        // word is stretched to the next word, so text extraction and phrase
        // search keep the original spacing.
        var runs: [OCRTextLine] = []
        for line in lines {
            guard let words = line.usableWords else { runs.append(line); continue }
            var wordRuns: [OCRTextLine] = []
            for (index, word) in words.enumerated() {
                let last = index == words.count - 1
                let right = last ? word.bounds.maxX : max(word.bounds.maxX, words[index + 1].bounds.minX)
                let box = CGRect(x: word.bounds.minX, y: line.bounds.minY, width: right - word.bounds.minX, height: line.bounds.height)
                    .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                wordRuns.append(OCRTextLine(text: last ? word.text : word.text + " ", bounds: box))
            }
            // Out-of-order or degenerate word boxes: keep the whole-line run.
            let ordered = zip(words, words.dropFirst()).allSatisfy { $0.bounds.minX < $1.bounds.minX }
            runs += ordered && wordRuns.allSatisfy({ !$0.bounds.isNull && $0.bounds.width > 0 && $0.bounds.height > 0 }) ? wordRuns : [line]
        }
        for item in runs where !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard item.bounds.isFiniteRect, item.bounds.width > 0, item.bounds.height > 0,
                  CGRect(x: 0, y: 0, width: 1, height: 1).contains(item.bounds), item.text.count <= 10000 else { throw ProPDFError(L("Tọa độ hoặc nội dung dòng OCR không hợp lệ.")) }
            let fontSize = max(1, item.bounds.height * displayedHeight)
            let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
            let text = NSAttributedString(string: item.text, attributes: [.font: font])
            let line = CTLineCreateWithAttributedString(text)
            let naturalWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let scale = item.bounds.width * displayedWidth / max(1, naturalWidth)
            let descent = CTFontGetDescent(font)
            let baseline = CGPoint(x: item.bounds.minX, y: item.bounds.minY + descent / displayedHeight)
            let origin = originalPoint(baseline, crop: crop, rotation: rotation)
            context.saveGState()
            context.translateBy(x: origin.x, y: origin.y); context.rotate(by: CGFloat(rotation) * .pi / 180)
            context.scaleBy(x: scale, y: 1); context.textMatrix = .identity
            context.setTextDrawingMode(.invisible); context.textPosition = .zero
            CTLineDraw(line, context)
            context.restoreGState()
        }
        context.endPDFPage(); context.closePDF()
        guard let document = PDFDocument(data: data as Data), let page = document.page(at: 0) else { throw ProPDFError(L("Không thể đọc lại trang OCR.")) }
        page.setBounds(crop, for: .cropBox); page.rotation = original.rotation
        for annotation in original.annotations {
            if let copy = annotation.copy() as? PDFAnnotation { page.addAnnotation(copy) }
        }
        ObjectGeometry.restoreStoredStyle(on: page)
        return page
    }
}
private extension CGRect {
    var isFiniteRect: Bool { [minX, minY, width, height].allSatisfy(\.isFinite) }
}

/// Callbacks execute synchronously within one scan. Form resources can be nested.
private final class StoredTextProbe {
    let table: CGPDFOperatorTableRef
    var found = false
    var depth = 0
    var visited = Set<CGPDFStreamRef>()
    init(table: CGPDFOperatorTableRef) { self.table = table }
    static let text: CGPDFOperatorCallback = { scanner, info in
        guard let info else { return }
        var value: CGPDFStringRef?
        if CGPDFScannerPopString(scanner, &value), let value, CGPDFStringGetLength(value) > 0 {
            Unmanaged<StoredTextProbe>.fromOpaque(info).takeUnretainedValue().found = true
        }
    }
    static let array: CGPDFOperatorCallback = { scanner, info in
        guard let info else { return }
        var values: CGPDFArrayRef?
        guard CGPDFScannerPopArray(scanner, &values), let values else { return }
        for i in 0..<CGPDFArrayGetCount(values) {
            var value: CGPDFStringRef?
            if CGPDFArrayGetString(values, i, &value), let value, CGPDFStringGetLength(value) > 0 {
                Unmanaged<StoredTextProbe>.fromOpaque(info).takeUnretainedValue().found = true; return
            }
        }
    }
    static let form: CGPDFOperatorCallback = { scanner, info in
        guard let info else { return }
        let probe = Unmanaged<StoredTextProbe>.fromOpaque(info).takeUnretainedValue()
        guard !probe.found, probe.depth < 30 else { return }
        var name: UnsafePointer<CChar>?
        guard CGPDFScannerPopName(scanner, &name), let name else { return }
        let parent = CGPDFScannerGetContentStream(scanner)
        guard let object = CGPDFContentStreamGetResource(parent, "XObject", name) else { return }
        var stream: CGPDFStreamRef?
        guard CGPDFObjectGetValue(object, .stream, &stream), let stream, probe.visited.insert(stream).inserted else { return }
        guard let dictionary = CGPDFStreamGetDictionary(stream) else { return }
        var subtype: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype, String(cString: subtype) == "Form" else { return }
        var resources: CGPDFDictionaryRef?
        CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources)
        let content = CGPDFContentStreamCreateWithStream(stream, resources ?? dictionary, parent)
        probe.depth += 1
        CGPDFScannerScan(CGPDFScannerCreate(content, probe.table, info))
        probe.depth -= 1
    }
}

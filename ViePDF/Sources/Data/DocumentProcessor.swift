import AppKit
import PDFKit

/// Xử lý trang: đổi chỗ, chèn trang trắng, tách, gộp, nén, xuất ảnh.
/// Tất cả @MainActor vì chạm PDFKit. File gốc trên đĩa không bị đụng tới
/// cho đến khi user bấm lưu/xuất tường minh.
@MainActor
enum DocumentProcessor {
    // MARK: - Sắp xếp trang

    /// Đổi chỗ 2 trang (dùng cho nút lên/xuống).
    /// LƯU Ý: `exchangePage(at:withPageAt:)` crash trên SDK này (nil dictionary,
    /// đã verify) nên đổi chỗ bằng remove+insert — cùng object trang, giữ annotation.
    static func exchange(_ session: PDFDocumentSession, _ a: Int, _ b: Int) {
        guard let doc = session.document,
              a >= 0, b >= 0, a < doc.pageCount, b < doc.pageCount, a != b,
              let pageA = doc.page(at: a), let pageB = doc.page(at: b)
        else { return }
        let lo = min(a, b), hi = max(a, b)
        doc.removePage(at: hi); doc.removePage(at: lo)
        doc.insert(a < b ? pageB : pageA, at: lo)
        doc.insert(a < b ? pageA : pageB, at: hi)
    }

    static func insertBlankPage(in session: PDFDocumentSession, at index: Int) {
        guard let doc = session.document else { return }
        let safeIndex = min(max(index, 0), doc.pageCount)
        doc.insert(PDFPage(), at: safeIndex)
    }

    // MARK: - Tách / gộp

    /// Tài liệu mới gồm các trang trong range (0-based, upperBound exclusive).
    static func extract(_ session: PDFDocumentSession, range: Range<Int>) throws -> PDFDocument {
        guard let doc = session.document, !range.isEmpty else { throw PDFError.emptyDocument }
        guard range.lowerBound >= 0, range.upperBound <= doc.pageCount else {
            throw PDFError.pageOutOfRange
        }
        let out = PDFDocument()
        for (slot, i) in range.enumerated() {
            if let page = doc.page(at: i)?.copy() as? PDFPage {
                out.insert(page, at: slot)
            }
        }
        guard out.pageCount > 0 else { throw PDFError.emptyDocument }
        return out
    }

    static func merge(urls: [URL], into session: PDFDocumentSession) throws -> Int {
        guard let target = session.document else { throw PDFError.emptyDocument }
        // Validate and copy every input before changing the current document.
        // A bad/locked later input must not leave untracked partially merged pages.
        var pages: [PDFPage] = []
        for url in urls {
            let input = PDFDocumentSession(); try input.open(url: url)
            guard let source = input.document, !source.isLocked else { throw PDFError.cannotOpen(url.lastPathComponent) }
            guard source.pageCount > 0 else { throw PDFError.emptyDocument }
            for index in 0..<source.pageCount {
                guard let copy = source.page(at: index)?.copy() as? PDFPage else { throw PDFError.cannotOpen(url.lastPathComponent) }
                pages.append(copy)
            }
        }
        for page in pages { target.insert(page, at: target.pageCount) }
        return pages.count
    }

    // MARK: - Render / nén / xuất ảnh

    static func thumbnail(
        _ page: PDFPage,
        maxDimension: CGFloat,
        box: PDFDisplayBox = .mediaBox,
        allowUpscale: Bool = false
    ) -> NSImage {
        let bounds = page.bounds(for: box)
        let longest = max(bounds.width, bounds.height)
        let requested = max(1, min(maxDimension.isFinite ? maxDimension : 2000, 12000))
        let scale: CGFloat = longest > 0 ? (allowUpscale ? requested / longest : min(1, requested / longest)) : 1
        let size = NSSize(width: bounds.width * scale, height: bounds.height * scale)
        guard page.rotation % 360 != 0, !page.annotations.isEmpty, let reference = page.pageRef else { return page.thumbnail(of: size, for: box) }
        // PDFKit thumbnails rotate content but leave an unrotated annotation overlay.
        // Draw both through the same page transform, including live unsaved objects.
        let turned = page.rotation % 180 != 0
        let outputSize = turned ? CGSize(width: size.height, height: size.width) : size
        let width = max(1, Int(outputSize.width.rounded())), height = max(1, Int(outputSize.height.rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return page.thumbnail(of: size, for: box) }
        let target = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(NSColor.white.cgColor); context.fill(target)
        let pdfBox: CGPDFBox
        switch box {
        case .cropBox: pdfBox = .cropBox
        case .bleedBox: pdfBox = .bleedBox
        case .trimBox: pdfBox = .trimBox
        case .artBox: pdfBox = .artBox
        default: pdfBox = .mediaBox
        }
        context.concatenate(reference.getDrawingTransform(pdfBox, rect: target, rotate: Int32(page.rotation) - reference.rotationAngle, preserveAspectRatio: true))
        context.drawPDFPage(reference)
        for annotation in page.annotations where annotation.shouldDisplay { annotation.draw(with: box, in: context) }
        guard let image = context.makeImage() else { return page.thumbnail(of: size, for: box) }
        return NSImage(cgImage: image, size: outputSize)
    }

    /// Nén bằng cách render lại (hiệu quả với PDF scan). PDF text thuần có thể không nhỏ hơn.
    /// Async + cooperative cancellation: hủy giữa chừng thì tài liệu gốc nguyên vẹn.
    /// Bản nhận PDFDocument trực tiếp để dùng cho batch/intents không cần session.
    static func compressedDocument(
        _ doc: PDFDocument,
        quality: CompressQuality,
        onProgress: ((Double) -> Void)? = nil
    ) async throws -> PDFDocument {
        guard doc.pageCount > 0 else {
            throw PDFError.emptyDocument
        }
        let out = PDFDocument()
        for i in 0..<doc.pageCount {
            try Task.checkCancellation()
            if let page = doc.page(at: i)
            {
                let media = page.bounds(for: .mediaBox).size
                let size = page.rotation % 180 == 0 ? media : NSSize(width: media.height, height: media.width)
                let pixels = max(size.width, size.height) / 72 * quality.dpi
                let image = thumbnail(page, maxDimension: pixels, allowUpscale: true)
                guard let newPage = jpegPage(image, size: size, quality: quality.jpegQuality) else { throw PDFError.cannotOpen(L("trang %@" , String(describing: i+1))) }
                out.insert(newPage, at: out.pageCount)
            }
            onProgress?(Double(i + 1) / Double(doc.pageCount))
            await Task.yield()
        }
        guard out.pageCount > 0 else { throw PDFError.emptyDocument }
        return out
    }

    /// One page holding a JPEG (DCT) image. Pages without colour are encoded
    /// as 8-bit gray, about a third of the bytes of an RGB JPEG.
    static func jpegPage(_ image: NSImage, size: CGSize, quality: CGFloat) -> PDFPage? {
        guard var cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        if isGray(cg), let gray = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) {
            gray.setFillColor(gray: 1, alpha: 1); gray.fill(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            gray.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            if let converted = gray.makeImage() { cg = converted }
        }
        let jpeg = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(jpeg, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination), let provider = CGDataProvider(data: jpeg),
              let encoded = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        var box = CGRect(origin: .zero, size: size)
        let pdf = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdf), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage(nil); context.draw(encoded, in: box); context.endPDFPage(); context.closePDF()
        return PDFDocument(data: pdf as Data)?.page(at: 0)?.copy() as? PDFPage
    }

    /// True when sampled pixels carry no visible colour (spread ≤ 12/255).
    static func isGray(_ image: CGImage) -> Bool {
        let width = min(image.width, 256), height = max(1, image.height * width / max(image.width, 1))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let _ = Optional(context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))), let data = context.data else { return false }
        let bytes = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        var colored = 0
        for index in 0..<(width * height) {
            let r = Int(bytes[index*4]), g = Int(bytes[index*4+1]), b = Int(bytes[index*4+2])
            if max(r, g, b) - min(r, g, b) > 12 { colored += 1 }
        }
        return colored * 1000 < width * height // fewer than 0.1% coloured pixels
    }

    static func compressedDocument(
        _ session: PDFDocumentSession,
        quality: CompressQuality,
        onProgress: ((Double) -> Void)? = nil
    ) async throws -> PDFDocument {
        guard let doc = session.document else {
            throw PDFError.emptyDocument
        }
        return try await compressedDocument(doc, quality: quality, onProgress: onProgress)
    }

    enum ImageFormat: String, Sendable {
        case png
        case jpeg
    }

    /// Xuất các trang thành ảnh vào thư mục. Trả về số file đã ghi.
    /// - Parameters:
    ///   - range: nil = toàn bộ, ngược lại 0-based upperBound exclusive.
    static func exportAllPages(
        _ session: PDFDocumentSession,
        format: ImageFormat,
        maxDimension: CGFloat = 2000,
        to folder: URL,
        prefix: String = "trang-",
        range: Range<Int>? = nil,
        onProgress: ((Double) -> Void)? = nil,
        onWritten: ((URL) -> Void)? = nil
    ) async throws -> Int {
        guard let doc = session.document, doc.pageCount > 0 else {
            throw PDFError.emptyDocument
        }
        let lo = max(range?.lowerBound ?? 0, 0)
        let hi = min(range?.upperBound ?? doc.pageCount, doc.pageCount)
        guard lo < hi else { throw PDFError.pageOutOfRange }
        var written = 0
        for i in lo..<hi {
            try Task.checkCancellation()
            if let page = doc.page(at: i) {
                let image = thumbnail(page, maxDimension: maxDimension, allowUpscale: true)
                let data: Data? = switch format {
                case .png: pngData(for: image)
                case .jpeg: jpegData(for: image)
                }
                if let data {
                    var url = folder.appendingPathComponent("\(prefix)\(i + 1).\(format.rawValue)")
                    var suffix = 2
                    while FileManager.default.fileExists(atPath: url.path) {
                        url = folder.appendingPathComponent("\(prefix)\(i + 1)-\(suffix).\(format.rawValue)"); suffix += 1
                    }
                    try SourceFileProtection.shared.write(data, to: url)
                    onWritten?(url)
                    written += 1
                }
            }
            onProgress?(Double(i - lo + 1) / Double(hi - lo))
            await Task.yield()
        }
        return written
    }

    /// Text thô để index Spotlight / kiểm tra nhanh (giới hạn ký tự).
    static func fullText(
        _ session: PDFDocumentSession,
        maxPages: Int = 10,
        maxChars: Int = 30000
    ) -> String {
        guard let doc = session.document else { return "" }
        var parts: [String] = []
        var total = 0
        for i in 0..<max(0,min(doc.pageCount, maxPages)) {
            guard let s = doc.page(at: i)?.string, !s.isEmpty else { continue }
            parts.append(s)
            total += s.count
            if total >= maxChars { break }
        }
        return String(parts.joined(separator: "\n").prefix(max(0,maxChars)))
    }

    static func pngData(for image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff)
        else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    static func jpegData(for image: NSImage, quality: CGFloat = 0.8) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff)
        else { return nil }
        return rep.representation(
            using: .jpeg,
            properties: [.compressionFactor: quality]
        )
    }
}

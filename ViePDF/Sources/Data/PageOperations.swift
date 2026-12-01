import AppKit
import ImageIO
import PDFKit

enum SplitPDFMode: String, CaseIterable, Identifiable {
    case eachPage, everyCount, customRanges, selectedPages
    var id: String { rawValue }
    var title: String {
        switch self {
        case .eachPage: return L("Từng trang thành một PDF")
        case .everyCount: return L("Theo số trang mỗi PDF")
        case .customRanges: return L("Theo khoảng trang tùy chọn")
        case .selectedPages: return L("Trích các trang đã chọn")
        }
    }
}

enum PageInsertionSource: String, CaseIterable, Identifiable {
    case pdf, images
    var id: String { rawValue }
    var title: String { self == .pdf ? L("Từ PDF") : L("Từ ảnh") }
}

enum PageInsertionPosition: String, CaseIterable, Identifiable {
    case afterCurrent, beforeCurrent, beginning, end, atPage
    var id: String { rawValue }
    var title: String {
        switch self {
        case .afterCurrent: return L("Sau trang hiện tại")
        case .beforeCurrent: return L("Trước trang hiện tại")
        case .beginning: return L("Đầu tài liệu")
        case .end: return L("Cuối tài liệu")
        case .atPage: return L("Trước trang số…")
        }
    }
    func index(current: Int, count: Int, page: Int) -> Int {
        switch self {
        case .afterCurrent: return min(current + 1, count)
        case .beforeCurrent: return current
        case .beginning: return 0
        case .end: return count
        case .atPage: return page - 1
        }
    }
}

enum ImagePDFLayout: String, CaseIterable, Identifiable {
    case a4Portrait, a4Landscape, imageRatio
    var id: String { rawValue }
    var title: String {
        switch self {
        case .a4Portrait: return L("A4 dọc")
        case .a4Landscape: return "A4 ngang"
        case .imageRatio: return L("Theo tỉ lệ ảnh")
        }
    }
}

enum PageOperationError: LocalizedError {
    case invalidRange, repeatedPage, tooManyParts, noImages, invalidImage(String), lockedSource, documentChanged
    var errorDescription: String? {
        switch self {
        case .invalidRange: return L("Khoảng trang không hợp lệ. Dùng số trang từ 1 đến hết tài liệu, ví dụ 1-3,5.")
        case .repeatedPage: return L("Một trang đang được lặp lại trong cùng một PDF kết quả. Hãy bỏ số trang trùng.")
        case .tooManyParts: return L("Tối đa 1.000 PDF mỗi lần tách. Hãy tăng số trang mỗi PDF hoặc chọn ít trang hơn.")
        case .noImages: return L("Hãy chọn ít nhất một ảnh.")
        case .invalidImage(let name): return L("Không đọc được ảnh: %@. Hãy dùng PNG, JPEG, HEIC, TIFF hoặc định dạng ảnh được macOS hỗ trợ." , String(describing: name))
        case .lockedSource: return L("PDF nguồn đang khóa hoặc mật khẩu chưa đúng. Hãy nhập mật khẩu PDF nguồn rồi thử lại.")
        case .documentChanged: return L("Tài liệu đã thay đổi trong lúc chuẩn bị chèn. Hãy thực hiện lại thao tác.")
        }
    }
}

/// All PDFKit work remains on the main actor. Imported pages and split outputs
/// own independent copies; originals are never transferred between documents.
@MainActor
enum PageOperations {
    static func pageNumbers(_ text: String, count: Int) throws -> [Int] {
        guard count > 0, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PageOperationError.invalidRange
        }
        let normalized = text.replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-")
        var result: [Int] = [], seen = Set<Int>()
        for token in normalized.components(separatedBy: ",") {
            let bounds = token.components(separatedBy: "-").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard (1...2).contains(bounds.count), let first = Int(bounds[0]),
                  let last = Int(bounds.last!), first >= 1, last >= first, last <= count else {
                throw PageOperationError.invalidRange
            }
            for page in first...last {
                guard seen.insert(page - 1).inserted else { throw PageOperationError.repeatedPage }
                result.append(page - 1)
            }
        }
        return result
    }

    static func splitGroups(mode: SplitPDFMode, count: Int, pagesPerFile: Int,
                            ranges: String, selected: [Int]) throws -> [[Int]] {
        guard count > 0 else { throw PDFError.emptyDocument }
        let groups: [[Int]]
        switch mode {
        case .eachPage:
            guard count <= 1000 else { throw PageOperationError.tooManyParts }
            groups = (0..<count).map { [$0] }
        case .everyCount:
            guard pagesPerFile > 0 else { throw PageOperationError.invalidRange }
            guard (count - 1) / pagesPerFile + 1 <= 1000 else { throw PageOperationError.tooManyParts }
            groups = stride(from: 0, to: count, by: pagesPerFile).map { start in
                Array(start..<(start + min(pagesPerFile, count - start)))
            }
        case .customRanges:
            let parts = ranges.components(separatedBy: ";")
            guard parts.count <= 1000 else { throw PageOperationError.tooManyParts }
            groups = try parts.map { try pageNumbers($0, count: count) }
        case .selectedPages:
            guard !selected.isEmpty, selected.allSatisfy({ (0..<count).contains($0) }),
                  Set(selected).count == selected.count else { throw PageOperationError.invalidRange }
            groups = [selected.sorted()]
        }
        return groups
    }

    static func copyPages(_ document: PDFDocument, indices: [Int]) throws -> PDFDocument {
        guard !document.isLocked else { throw PageOperationError.lockedSource }
        guard !indices.isEmpty, indices.allSatisfy({ (0..<document.pageCount).contains($0) }) else {
            throw PDFError.pageOutOfRange
        }
        let output = PDFDocument()
        output.documentAttributes = document.documentAttributes
        for index in indices {
            guard let page = document.page(at: index)?.copy() as? PDFPage else { throw PDFError.pageOutOfRange }
            output.insert(page, at: output.pageCount)
        }
        return output
    }

    static func pdfPages(url: URL, range: String, password: String = "",
                         progress: (Double) -> Void = { _ in }) async throws -> [PDFPage] {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let document = PDFDocument(data: try Data(contentsOf: url)) else { throw PDFError.cannotOpen(url.lastPathComponent) }
        if document.isLocked { _ = document.unlock(withPassword: password) }
        guard !document.isLocked else { throw PageOperationError.lockedSource }
        guard document.pageCount > 0 else { throw PDFError.emptyDocument }
        let indices = range.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? Array(0..<document.pageCount) : try pageNumbers(range, count: document.pageCount)
        var pages: [PDFPage] = []
        for (slot, index) in indices.enumerated() {
            try Task.checkCancellation()
            guard let page = document.page(at: index)?.copy() as? PDFPage else { throw PDFError.pageOutOfRange }
            ObjectGeometry.restoreStoredStyle(on: page)
            pages.append(page)
            progress(Double(slot + 1) / Double(indices.count))
            await Task.yield()
        }
        return pages
    }

    static func imagePage(url: URL, layout: ImagePDFLayout, margin: CGFloat) throws -> PDFPage {
        guard margin.isFinite, (0...144).contains(margin) else { throw PageOperationError.invalidRange }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 6000,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw PageOperationError.invalidImage(url.lastPathComponent) }
        let ratio = CGFloat(image.width) / CGFloat(image.height)
        let size: CGSize
        switch layout {
        case .a4Portrait: size = CGSize(width: 595.276, height: 841.89)
        case .a4Landscape: size = CGSize(width: 841.89, height: 595.276)
        case .imageRatio:
            size = ratio >= 1 ? CGSize(width: 841.89, height: 841.89 / ratio)
                : CGSize(width: 841.89 * ratio, height: 841.89)
        }
        // Clamp margins for very narrow images while keeping their aspect ratio.
        let inset = min(margin, min(size.width, size.height) / 4)
        let available = CGSize(width: size.width - inset * 2, height: size.height - inset * 2)
        let scale = min(available.width / CGFloat(image.width), available.height / CGFloat(image.height))
        let drawnSize = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        var box = CGRect(origin: .zero, size: size)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw PageOperationError.invalidImage(url.lastPathComponent)
        }
        context.beginPDFPage(nil)
        context.setFillColor(NSColor.white.cgColor); context.fill(box)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: (size.width - drawnSize.width) / 2,
                                      y: (size.height - drawnSize.height) / 2,
                                      width: drawnSize.width, height: drawnSize.height))
        context.endPDFPage(); context.closePDF()
        guard let page = PDFDocument(data: data as Data)?.page(at: 0)?.copy() as? PDFPage else {
            throw PageOperationError.invalidImage(url.lastPathComponent)
        }
        return page
    }

    static func imagePages(urls: [URL], layout: ImagePDFLayout, margin: CGFloat,
                           progress: (Double) -> Void = { _ in }) async throws -> [PDFPage] {
        guard !urls.isEmpty else { throw PageOperationError.noImages }
        var pages: [PDFPage] = []
        for (index, url) in urls.enumerated() {
            try Task.checkCancellation()
            pages.append(try imagePage(url: url, layout: layout, margin: margin))
            progress(Double(index + 1) / Double(urls.count))
            await Task.yield()
        }
        return pages
    }

    /// Publish one unique results folder after every part has passed readback.
    /// Cancellation/failure removes staging and leaves existing files untouched.
    static func exportSplit(document: PDFDocument, groups: [[Int]], folder: URL,
                            basename: String, progress: (Double) -> Void = { _ in }) async throws -> URL {
        guard !groups.isEmpty, groups.count <= 1000 else { throw PageOperationError.invalidRange }
        try Task.checkCancellation()
        let parts = try groups.map { try copyPages(document, indices: $0) }
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let staging = folder.appendingPathComponent(".viopdf-split-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        var published = false
        defer { if !published { try? fm.removeItem(at: staging) } }
        let safeName = URL(fileURLWithPath: basename).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let name = safeName.isEmpty || safeName == "." || safeName == ".." ? "tai-lieu" : safeName
        let width = max(3, String(parts.count).count)
        for (index, part) in parts.enumerated() {
            try Task.checkCancellation()
            let path = staging.appendingPathComponent(name + "-" + String(format: "%0*d", width, index + 1) + ".pdf")
            let data = try FormPDFWriter.data(part)
            try SourceFileProtection.shared.write(data, to: path)
            guard let reopened = PDFDocument(url: path), !reopened.isLocked, reopened.pageCount == groups[index].count else {
                throw PDFError.cannotSave(path.lastPathComponent)
            }
            progress(Double(index + 1) / Double(parts.count))
            await Task.yield()
        }
        try Task.checkCancellation()
        var suffix = 1
        while true {
            let destination = folder.appendingPathComponent(name + "-tach" + (suffix == 1 ? "" : "-\(suffix)"), isDirectory: true)
            if fm.fileExists(atPath: destination.path) { suffix += 1; continue }
            do {
                try fm.moveItem(at: staging, to: destination)
                published = true
                return destination
            } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError {
                suffix += 1
            }
        }
    }
}

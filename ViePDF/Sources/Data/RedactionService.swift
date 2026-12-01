import AppKit
import PDFKit

/// Che đen (redaction) 2 mức:
/// - Che phủ: ô đen (annotation), xóa được, undo được.
/// - Đốt cháy: render lại trang thành ảnh — chữ bên dưới mất hẳn, chỉ còn hình.
@MainActor
enum RedactionService {
    static let marker = "MoPDF.Redaction"

    /// A new image-only sharing file: remove text layers, form values, outlines,
    /// attachments and metadata throughout the output, not just the marked pages.
    static func shareCopy(_ source: PDFDocument, covered: Set<Int>, progress: (Double) -> Void) async throws -> Data {
        guard !covered.isEmpty, covered.allSatisfy({ index in
            index >= 0 && index < source.pageCount && source.page(at: index)?.annotations.contains(where: { $0.userName == marker }) == true
        }) else { throw ProPDFError(L("Vùng che không còn khớp tài liệu. Đánh dấu lại trước khi xuất.")) }
        let copy = try SearchableOCRService.workingCopy(source)
        let options = PDFCleanupOptions(metadata: true, attachments: true, actions: true, comments: true, rasterOnly: true)
        return try await PDFCleanupService.clean(copy, options: options, progress: progress)
    }

    static func coveredPages(in session: PDFDocumentSession) -> Set<Int> {
        Set((0..<session.pageCount).filter { index in
            session.page(at: index)?.annotations.contains { $0.userName == marker } == true
        })
    }

    /// Che đen mọi chỗ khớp text. Trả về (pageIndex, annotation) để undo.
    static func coverAll(
        in session: PDFDocumentSession,
        text: String,
        selections displayed: [PDFSelection]? = nil
    ) -> [(Int, PDFAnnotation)] {
        guard let doc = session.document, !text.isEmpty else { return [] }
        // Cover exactly the listed search results when they are for this text.
        let selections = displayed ?? doc.findString(text, withOptions: [.caseInsensitive])
        var created: [(Int, PDFAnnotation)] = []
        for selection in selections {
            for page in selection.pages {
                let bounds = selection.bounds(for: page)
                guard !bounds.isNull, !bounds.isEmpty else { continue }
                let ann = PDFAnnotation(bounds: bounds, forType: .square, withProperties: nil)
                ann.userName = marker
                ann.color = .black
                ann.interiorColor = .black
                let border = PDFBorder()
                border.lineWidth = 0
                ann.border = border
                page.addAnnotation(ann)
                created.append((doc.index(for: page), ann))
            }
        }
        return created
    }

    /// Render lại các trang thành ảnh (đốt nội dung). Trả về (index, trang gốc) để undo.
    static func rasterizePages(
        in session: PDFDocumentSession,
        indices: Set<Int>,
        scale: CGFloat = 2.0
    ) -> [(Int, PDFPage)] {
        guard let doc = session.document, !indices.isEmpty else { return [] }
        return rasterizePages(document: doc, indices: indices, scale: scale)
    }

    static func rasterizePages(document doc: PDFDocument, indices: Set<Int>, scale: CGFloat = 2.0) -> [(Int, PDFPage)] {
        var originals: [(Int, PDFPage)] = []
        for idx in indices.sorted() {
            guard let page = doc.page(at: idx) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width > 0, bounds.height > 0,
                  let image = rasterize(page: page, scale: scale),
                  let burned = PDFPage(image: image)
            else { continue }
            originals.append((idx, page))
            doc.removePage(at: idx)
            doc.insert(burned, at: idx)
        }
        return originals
    }

    private static func rasterize(page: PDFPage, scale: CGFloat) -> NSImage? {
        let bounds = page.bounds(for: .mediaBox)
        let size = NSSize(width: bounds.width * scale, height: bounds.height * scale)
        guard size.width >= 10, size.height >= 10 else { return nil }
        return page.thumbnail(of: size, for: .mediaBox)
    }
}

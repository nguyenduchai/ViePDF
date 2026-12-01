import AppKit
import PDFKit

/// Mọi hàm chạm vào PDFKit → @MainActor (PDFDocument không thread-safe).
@MainActor
enum AnnotationService {
    private static func centeredRect(on page: PDFPage, size: CGSize) -> CGRect {
        let bounds = page.bounds(for: .cropBox)
        return clampedRect(
            center: NSPoint(x: bounds.midX, y: bounds.midY),
            size: size,
            in: bounds
        )
    }

    /// Rect tâm `center`, kẹp trong trang.
    static func clampedRect(center: NSPoint, size: CGSize, in bounds: CGRect) -> CGRect {
        var r = CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
        if r.width < bounds.width {
            r.origin.x = min(max(r.origin.x, bounds.minX), bounds.maxX - r.width)
        }
        if r.height < bounds.height {
            r.origin.y = min(max(r.origin.y, bounds.minY), bounds.maxY - r.size.height)
        }
        return r
    }

    static func addNote(
        in session: PDFDocumentSession,
        pageIndex: Int,
        text: String,
        color: NSColor = .systemYellow,
        center: NSPoint? = nil
    ) -> PDFAnnotation? {
        guard let page = session.page(at: pageIndex) else { return nil }
        let body = text.isEmpty ? L("Ghi chú") : text
        let bounds = page.bounds(for: .cropBox)
        let at = center ?? NSPoint(x: bounds.midX, y: bounds.midY)
        let ann = PDFAnnotation(
            bounds: clampedRect(center: at, size: CGSize(width: 24, height: 24), in: bounds),
            forType: .text,
            withProperties: nil
        )
        ann.contents = body
        // Có màu thì icon ghi chú mới rõ (mặc định xám nhạt dễ "mất").
        ann.color = color
        ObjectGeometry.setOpacity(color.alphaComponent, on: ann)
        page.addAnnotation(ann)
        return ann
    }

    static func addFreeText(
        in session: PDFDocumentSession,
        pageIndex: Int,
        text: String,
        color: NSColor,
        center: NSPoint? = nil
    ) -> PDFAnnotation? {
        guard let page = session.page(at: pageIndex) else { return nil }
        let body = text.isEmpty ? L("Nhập nội dung") : text
        let bounds = page.bounds(for: .cropBox)
        let at = center ?? NSPoint(x: bounds.midX, y: bounds.midY)
        let ann = LiveFreeTextAnnotation(
            bounds: clampedRect(center: at, size: CGSize(width: 260, height: 44), in: bounds),
            forType: .freeText,
            withProperties: nil
        )
        ann.contents = body
        ann.font = NSFont.systemFont(ofSize: AppPreferences.number("defaultTextSize", range: 8...72, fallback: 14))
        ann.fontColor = color
        ObjectGeometry.setOpacity(color.alphaComponent, on: ann)
        ann.color = .clear
        let border = PDFBorder(); border.lineWidth = 0; ann.border = border
        ObjectGeometry.storeTextStyle(ann)
        page.addAnnotation(ann)
        return ann
    }

    /// Nét vẽ mẫu (gạch chéo). User di chuyển/sửa trực tiếp trong PDFView rồi lưu.
    static func addInk(
        in session: PDFDocumentSession,
        pageIndex: Int,
        color: NSColor
    ) -> PDFAnnotation? {
        guard let page = session.page(at: pageIndex) else { return nil }
        let rect = centeredRect(on: page, size: CGSize(width: 220, height: 80))
        let ann = PDFAnnotation(bounds: rect, forType: .ink, withProperties: nil)
        ann.color = color
        let path = NSBezierPath()
        path.move(to: NSPoint(x: rect.minX + 10, y: rect.minY + 10))
        path.line(to: NSPoint(x: rect.midX, y: rect.maxY - 10))
        path.line(to: NSPoint(x: rect.maxX - 10, y: rect.minY + 10))
        let local = path.copy() as! NSBezierPath
        local.transform(using: AffineTransform(translationByX: -ann.bounds.minX, byY: -ann.bounds.minY))
        ann.add(local)
        ObjectGeometry.setOpacity(color.alphaComponent, on: ann)
        page.addAnnotation(ann)
        return ann
    }

    static func addShape(
        in session: PDFDocumentSession,
        pageIndex: Int,
        kind: AnnotationTool,
        color: NSColor,
        center: NSPoint? = nil
    ) -> PDFAnnotation? {
        guard let page = session.page(at: pageIndex) else { return nil }
        let type: PDFAnnotationSubtype = (kind == .ellipse) ? .circle : .square
        let bounds = page.bounds(for: .cropBox)
        let at = center ?? NSPoint(x: bounds.midX, y: bounds.midY)
        let ann = PDFAnnotation(
            bounds: clampedRect(center: at, size: CGSize(width: 220, height: 140), in: bounds),
            forType: type,
            withProperties: nil
        )
        ann.color = color
        ann.interiorColor = .clear
        let border = PDFBorder()
        border.lineWidth = 2
        ann.border = border
        ObjectGeometry.setOpacity(color.alphaComponent, on: ann)
        page.addAnnotation(ann)
        return ann
    }

    /// Chữ ký dạng chữ (gõ tên). Đủ cho nhu cầu cá nhân, không phải ký số.
    static func addSignature(
        in session: PDFDocumentSession,
        pageIndex: Int,
        name: String
    ) -> PDFAnnotation? {
        guard let page = session.page(at: pageIndex) else { return nil }
        let body = name.isEmpty ? L("Chữ ký") : name
        let ann = LiveFreeTextAnnotation(
            bounds: centeredRect(on: page, size: CGSize(width: 260, height: 60)),
            forType: .freeText,
            withProperties: nil
        )
        ann.contents = body
        ann.font = NSFont.boldSystemFont(ofSize: 20)
        ann.fontColor = NSColor.systemBlue
        ObjectGeometry.setOpacity(1, on: ann)
        ann.color = .clear
        let border = PDFBorder(); border.lineWidth = 0; ann.border = border
        ObjectGeometry.storeTextStyle(ann)
        page.addAnnotation(ann)
        return ann
    }

    /// Nét vẽ từ overlay chuột/trackpad (tọa độ trang). Mỗi lần nhấc chuột = 1 annotation.
    static func addInkPath(
        in session: PDFDocumentSession,
        pageIndex: Int,
        path: NSBezierPath,
        color: NSColor,
        width: CGFloat
    ) -> PDFAnnotation? {
        guard let page = session.page(at: pageIndex), !path.isEmpty else { return nil }
        var bounds = path.bounds.insetBy(dx: -width * 2, dy: -width * 2)
        // Chấm/nét quá ngắn: bounds suy biến → dùng ô vuông tối thiểu tại điểm đầu.
        if bounds.isNull || bounds.isEmpty || bounds.width <= 0 || bounds.height <= 0 {
            let p = path.bounds.origin
            let s = max(width * 2, 8)
            bounds = CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)
        }
        // Kẹp vào trong trang để annotation luôn hợp lệ.
        bounds = bounds.intersection(page.bounds(for: .cropBox))
        guard !bounds.isNull, !bounds.isEmpty else { return nil }
        let ann = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        ann.color = color
        let border = PDFBorder()
        border.lineWidth = width
        ann.border = border
        let local = path.copy() as! NSBezierPath
        local.transform(using: AffineTransform(translationByX: -ann.bounds.minX, byY: -ann.bounds.minY))
        ann.add(local)
        ObjectGeometry.setOpacity(color.alphaComponent, on: ann)
        page.addAnnotation(ann)
        return ann
    }

    /// Đóng dấu chữ ký đã lưu vào rect (tọa độ PDF). Trục y lật vì pad vẽ y-xuống.
    static func stampSignature(
        in session: PDFDocumentSession,
        pageIndex: Int,
        signature: SavedSignature,
        rect: CGRect,
        color: NSColor
    ) -> PDFAnnotation? {
        guard let page = session.page(at: pageIndex),
              !signature.strokes.isEmpty
        else { return nil }
        let ann = PDFAnnotation(bounds: rect, forType: .ink, withProperties: nil)
        ann.color = color
        let border = PDFBorder()
        border.lineWidth = CGFloat(signature.lineWidth)
        ann.border = border
        var drew = false
        for stroke in signature.strokes where stroke.count >= 2 {
            let path = NSBezierPath()
            let first = pdfPoint(stroke[0], in: rect)
            path.move(to: first)
            for u in stroke.dropFirst() {
                path.line(to: pdfPoint(u, in: rect))
            }
            let local = path.copy() as! NSBezierPath
            local.transform(using: AffineTransform(translationByX: -ann.bounds.minX, byY: -ann.bounds.minY))
            ann.add(local)
            drew = true
        }
        guard drew else { return nil }
        ObjectGeometry.setOpacity(color.alphaComponent, on: ann)
        page.addAnnotation(ann)
        return ann
    }

    private static func pdfPoint(_ u: UnitPoint, in rect: CGRect) -> NSPoint {
        NSPoint(
            x: rect.minX + CGFloat(u.x) * rect.width,
            y: rect.minY + (1 - CGFloat(u.y)) * rect.height
        )
    }

    /// Watermark chữ mờ (freeText trong suốt).
    static func addWatermark(
        in session: PDFDocumentSession,
        pageIndex: Int,
        text: String,
        color: NSColor,
        fontSize: CGFloat,
        rect: CGRect
    ) -> PDFAnnotation? {
        guard let page = session.page(at: pageIndex), !text.isEmpty else { return nil }
        let ann = LiveFreeTextAnnotation(bounds: rect, forType: .freeText, withProperties: nil)
        ann.contents = text
        ann.font = NSFont.systemFont(ofSize: fontSize)
        ann.fontColor = color
        ObjectGeometry.setOpacity(color.alphaComponent, on: ann)
        ann.color = .clear
        ann.alignment = .center
        let border = PDFBorder(); border.lineWidth = 0; ann.border = border
        ObjectGeometry.storeTextStyle(ann)
        page.addAnnotation(ann)
        return ann
    }

    static func list(pageIndex: Int, in session: PDFDocumentSession) -> [AnnotationInfo] {
        guard let page = session.page(at: pageIndex) else { return [] }
        // Ẩn Popup (con do PDFKit tự sinh kèm ghi chú) — xóa cha là popup tự mất.
        // Giữ id = index thật trong page.annotations để remove(at:) xóa đúng.
        return page.annotations.enumerated().compactMap { i, ann in
            guard ann.type != "Popup" else { return nil }
            return AnnotationInfo(
                id: i,
                pageIndex: pageIndex,
                typeName: ann.type ?? "?",
                contents: ann.contents ?? ""
            )
        }
    }

    static func remove(at index: Int, pageIndex: Int, in session: PDFDocumentSession) {
        guard let page = session.page(at: pageIndex),
              page.annotations.indices.contains(index)
        else { return }
        page.removeAnnotation(page.annotations[index])
    }

    // MARK: - Private
}

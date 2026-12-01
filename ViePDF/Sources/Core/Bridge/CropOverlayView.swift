import AppKit
import PDFKit

/// Lớp phủ cắt phối cảnh: 4 góc kéo được trên trang.
/// Tọa độ báo về luôn là tọa độ trang (gốc dưới-trái, khớp PDFKit).
final class CropOverlayView: NSView {
    weak var pdfView: PDFView?
    private(set) weak var targetPage: PDFPage?
    private var pagePoints: [NSPoint] = []

    /// 4 góc theo thứ tự: trên-trái, trên-phải, dưới-phải, dưới-trái (tọa độ view).
    var points: [NSPoint] = []
    var handleRadius: CGFloat = 12

    /// Báo khung mới (tọa độ trang) mỗi lần kéo.
    var onChange: (([NSPoint]) -> Void)?

    private var dragIndex: Int?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func layout() {
        super.layout()
        viewportChanged()
    }

    func configure(page:PDFPage?,reset:Bool=false) {
        if targetPage !== page || reset {
            targetPage=page
            pagePoints=page.map { CropService.defaultQuad(page:$0) } ?? []
            let quad=pagePoints
            Task { @MainActor [weak self, weak page] in
                guard let self, self.targetPage === page, self.pagePoints == quad else { return }
                self.onChange?(quad)
            }
        }
        viewportChanged()
    }

    func viewportChanged() {
        guard !isHidden, let pdfView, let targetPage else { return }
        points=pagePoints.map { convert(pdfView.convert($0,from:targetPage),from:pdfView) }
        needsDisplay=true
    }

    override func scrollWheel(with event:NSEvent) {
        pdfView.flatMap(PDFViewWrapper.scrollView(in:))?.scrollWheel(with:event)
        viewportChanged()
    }

    override func mouseDown(with event: NSEvent) {
        guard !isHidden else { return }
        let loc = convert(event.locationInWindow, from: nil)
        dragIndex = points.firstIndex { hypot($0.x - loc.x, $0.y - loc.y) <= handleRadius + 6 }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let i = dragIndex, points.indices.contains(i) else { return }
        guard let pdfView, let targetPage else { return }
        let loc=pdfView.convert(event.locationInWindow,from:nil)
        var point=pdfView.convert(loc,to:targetPage)
        let box=targetPage.bounds(for:.cropBox)
        point.x=min(max(point.x,box.minX),box.maxX)
        point.y=min(max(point.y,box.minY),box.maxY)
        pagePoints[i]=point
        viewportChanged()
        report()
    }

    override func mouseUp(with event: NSEvent) {
        dragIndex = nil
    }

    private func report() {
        guard pagePoints.count == 4 else { return }
        onChange?(pagePoints)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard points.count == 4 else { return }
        // Làm tối xung quanh, trừ khung chọn (even-odd).
        let dim = NSBezierPath(rect: bounds)
        let quad = NSBezierPath()
        quad.move(to: points[0])
        for p in points.dropFirst() { quad.line(to: p) }
        quad.close()
        dim.append(quad)
        dim.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.45).setFill()
        dim.fill()
        // Viền khung + tay cầm.
        NSColor.systemBlue.setStroke()
        quad.lineWidth = 2
        quad.stroke()
        NSColor.white.setFill()
        NSColor.systemBlue.setStroke()
        for p in points {
            let r = NSRect(x: p.x - handleRadius / 2, y: p.y - handleRadius / 2,
                           width: handleRadius, height: handleRadius)
            let dot = NSBezierPath(ovalIn: r)
            dot.fill()
            dot.lineWidth = 2
            dot.stroke()
        }
    }
}

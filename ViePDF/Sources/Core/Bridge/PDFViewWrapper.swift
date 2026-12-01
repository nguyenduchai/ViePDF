import AppKit
import CoreImage
import PDFKit
import SwiftUI

/// Cầu SwiftUI -> PDFView (AppKit) + lớp vẽ tay phủ trên.
/// Container chứa PDFView (dưới) và InkOverlayView (trên, chỉ hiện khi vẽ).
struct PDFViewWrapper: NSViewRepresentable {
    @Bindable var session: PDFDocumentSession
    @Binding var currentPageIndex: Int
    var isDrawingEnabled: Bool = false
    var strokeColor: NSColor = .red
    var strokeWidth: CGFloat = 3
    var displayMode: PDFDisplayMode = .singlePageContinuous
    var nightMode: Bool = false
    var zoomPercent: Double = 0 // 0 = tự động
    var interactionSelectMode: Bool = false
    var cropModeEnabled: Bool = false
    var placeArmed: Bool = false
    var selection: ViewerViewModel.SelectedAnnotation?
    var searchSelection: PDFSelection?
    var editorModel: ViewerViewModel?
    var objectPreviewRevision: Int = 0
    var onTextSelection: ((PDFSelection?) -> Void)?
    var onScaleChange: ((Double) -> Void)?
    /// Actual displayed scale, including automatic and fit-width modes.
    var onDisplayedScale: ((Double) -> Void)?
    /// Single-key tool shortcuts while the PDF view has focus.
    var onKey: ((NSEvent) -> Bool)?
    var onFormChange: (() -> Void)?
    var onDelete: (() -> Void)?
    var onCancel: (() -> Void)?
    var onPageChange: ((Int) -> Void)?
    var onStroke: ((Int, NSBezierPath) -> Void)?
    var onSelect: ((Int, NSPoint) -> Void)?
    var onCropChange: (([NSPoint]) -> Void)?
    var onMoveEnd: ((PDFPage, NSPoint) -> Void)?

    @MainActor
    /// PDFKit's internal scroll view. `documentView?.enclosingScrollView` is
    /// nil on recent macOS, so search the view tree instead.
    static func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = (view as? PDFView)?.documentView?.enclosingScrollView { return scroll }
        var queue = view.subviews
        while !queue.isEmpty {
            let next = queue.removeFirst()
            if let scroll = next as? NSScrollView { return scroll }
            queue += next.subviews
        }
        return nil
    }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        let pdf = SourceProtectedPDFView()
        pdf.autoScales = true
        pdf.displayMode = .singlePageContinuous
        pdf.displayBox = .cropBox
        pdf.backgroundColor = .underPageBackgroundColor
        pdf.delegate = context.coordinator
        pdf.pageOverlayViewProvider = context.coordinator
        pdf.translatesAutoresizingMaskIntoConstraints = false

        let overlay = InkOverlayView()
        overlay.pdfView = pdf
        overlay.translatesAutoresizingMaskIntoConstraints = false

        let cropper = CropOverlayView()
        cropper.pdfView = pdf
        cropper.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(pdf)
        container.addSubview(overlay)
        container.addSubview(cropper)
        NSLayoutConstraint.activate([
            pdf.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            pdf.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            pdf.topAnchor.constraint(equalTo: container.topAnchor),
            pdf.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            overlay.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: container.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            cropper.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            cropper.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            cropper.topAnchor.constraint(equalTo: container.topAnchor),
            cropper.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        context.coordinator.pdfView = pdf
        context.coordinator.overlay = overlay
        context.coordinator.cropper = cropper
        context.coordinator.observe(pdf)
        cropper.onChange = { [weak coordinator = context.coordinator] quad in
            coordinator?.ownerOnCropChange?(quad)
        }
        // In qua notification (ViewModel không giữ ref PDFView).
        // Định danh bằng UUID string (Sendable) để so sánh đúng pane khi so sánh 2 file.
        context.coordinator.printToken = NotificationCenter.default.addObserver(
            forName: .printCurrentDocument, object: nil, queue: nil
        ) { [weak pdf, weak coordinator = context.coordinator] note in
            let sid = note.userInfo?["sid"] as? String
            Task { @MainActor [weak pdf, weak coordinator, sid] in
                guard let pdf, let coordinator,
                      coordinator.sessionID?.uuidString == sid,
                      pdf.document != nil
                else { return }
                // In đúng bằng API của PDFView: đủ số trang + vừa khổ giấy
                // (NSPrintOperation(view:) chỉ in 1 trang và lệch).
                pdf.print(with: .shared, autoRotate: true, pageScaling: .pageScaleToFit)
            }
        }
        overlay.onStroke = { [weak coordinator = context.coordinator] page, path in
            guard let coordinator, let doc = coordinator.pdfView?.document else { return }
            let idx = doc.index(for: page)
            if idx >= 0 {
                coordinator.ownerOnStroke?(idx, path)
                // Ép vẽ lại để nét hiện ngay (đề phòng tile cache cũ).
                coordinator.pdfView?.needsDisplay = true
            }
        }
        overlay.onSelect = { [weak coordinator = context.coordinator] page, point in
            guard let coordinator, let doc = coordinator.pdfView?.document else { return }
            let idx = doc.index(for: page)
            if idx >= 0 {
                coordinator.ownerOnSelect?(idx, point)
                // Ép vẽ lại để object đặt/chọn hiện ngay (đề phòng tile cache cũ).
                coordinator.pdfView?.needsDisplay = true
            }
        }
        overlay.onMoveEnd = { [weak coordinator = context.coordinator] page, origin in
            guard coordinator?.pdfView?.document != nil else { return }
            coordinator?.ownerOnMoveEnd?(page, origin)
        }
        return container
    }

    @MainActor
    func updateNSView(_ container: NSView, context: Context) {
        guard let pdf = context.coordinator.pdfView,
              let overlay = context.coordinator.overlay,
              let cropper = context.coordinator.cropper
        else { return }
        context.coordinator.updatingView = true
        defer { context.coordinator.updatingView = false }
        context.coordinator.onPageChange = onPageChange
        context.coordinator.ownerOnStroke = onStroke
        context.coordinator.ownerOnTextSelection = onTextSelection
        context.coordinator.ownerOnScaleChange = onScaleChange
        context.coordinator.ownerOnDisplayedScale = onDisplayedScale
        (pdf as? SourceProtectedPDFView)?.onKey = onKey
        context.coordinator.ownerOnFormChange = onFormChange
        overlay.model = editorModel
        overlay.onDelete = onDelete
        overlay.onCancel = onCancel
        context.coordinator.ownerOnCropChange = onCropChange
        context.coordinator.ownerOnMoveEnd = onMoveEnd
        // Khung chọn hiện tại (tọa độ trang) cho overlay vẽ viền + kéo di chuyển.
        if let sel = selection,
           let page = session.page(at: sel.pageIndex),
           page.annotations.indices.contains(sel.id)
        {
            overlay.selectedPageRect = (page, page.annotations[sel.id].bounds)
        } else {
            overlay.selectedPageRect = nil
        }
        context.coordinator.ownerOnSelect = onSelect
        context.coordinator.sessionID = session.instanceID
        context.coordinator.session = session
        (pdf as? SourceProtectedPDFView)?.sourceReadOnly = !session.isWorkingCopy
        if pdf.document !== session.document {
            (pdf as? SourceProtectedPDFView)?.pendingInitialPageIndex = currentPageIndex
            pdf.document = session.document
            context.coordinator.observeScrollBounds()
        } else if context.coordinator.observedClip == nil
                    || context.coordinator.observedClip !== PDFViewWrapper.scrollView(in: pdf)?.contentView {
            context.coordinator.observeScrollBounds()
        }
        // Zoom: tự động hoặc % cố định.
        (pdf as? SourceProtectedPDFView)?.fitsPageWidth = zoomPercent == -1
        if zoomPercent == -1 {
            pdf.autoScales = false
            (pdf as? SourceProtectedPDFView)?.fitPageWidth()
        } else if zoomPercent > 0 {
            pdf.autoScales = false
            let factor = max(zoomPercent, 10) / 100
            if abs(pdf.scaleFactor - factor) > 0.001 { pdf.scaleFactor = factor }
        } else if pdf.autoScales == false {
            pdf.autoScales = true
        }
        // Chế độ hiển thị + đêm (đảo màu toàn khung).
        if pdf.displayMode != displayMode {
            pdf.displayMode = displayMode
        }
        if context.coordinator.lastSearchSelection !== searchSelection {
            context.coordinator.lastSearchSelection = searchSelection
            pdf.highlightedSelections = searchSelection.map { [$0] } ?? []
            if let searchSelection { pdf.go(to: searchSelection) }
        }
        container.wantsLayer = true
        if nightMode {
            let invert = CIFilter(name: "CIColorInvert")
            container.layer?.filters = [invert].compactMap { $0 }
        } else {
            container.layer?.filters = []
        }
        // PDFKit can send its initial page notification while the restored
        // window is still laying out. Keep the model's requested page until
        // that first layout can position the document at a valid viewport.
        if let protected = pdf as? SourceProtectedPDFView, protected.pendingInitialPageIndex != nil {
            protected.pendingInitialPageIndex = currentPageIndex
            protected.applyPendingInitialPage()
        }
        // Đồng bộ trang khi ViewModel đổi (sidebar, search jump...).
        if let doc = session.document,
           let current = pdf.currentPage
        {
            let idx = doc.index(for: current)
            if idx != currentPageIndex, let page = doc.page(at: currentPageIndex) {
                pdf.go(to: page)
            }
        }
        // Trạng thái vẽ / chọn / đặt / cắt.
        overlay.isHidden = !session.isWorkingCopy || (!isDrawingEnabled && !interactionSelectMode && !placeArmed && editorModel?.lassoEnabled != true && editorModel?.erasing != true)
        overlay.selectMode = interactionSelectMode
        overlay.placeArmed = placeArmed
        overlay.strokeColor = strokeColor
        overlay.lineWidth = strokeWidth
        overlay.syncFromModel()
        let wasCropHidden = cropper.isHidden
        cropper.isHidden = !session.isWorkingCopy || !cropModeEnabled
        if cropModeEnabled { cropper.configure(page:session.page(at:currentPageIndex),reset:wasCropHidden) }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onPageChange: onPageChange)
    }

    @MainActor
    final class Coordinator: NSObject, PDFViewDelegate, @MainActor PDFPageOverlayViewProvider {
        var onPageChange: ((Int) -> Void)?
        /// Last page sent to the model, so scrolling reports each page once.
        var lastReportedPage = -1
        /// The clip view whose bounds are observed (rebuilt if PDFKit swaps it).
        weak var observedClip: NSClipView?
        var ownerOnStroke: ((Int, NSBezierPath) -> Void)?
        var ownerOnSelect: ((Int, NSPoint) -> Void)?
        var ownerOnCropChange: (([NSPoint]) -> Void)?
        var ownerOnMoveEnd: ((PDFPage, NSPoint) -> Void)?
        weak var pdfView: PDFView?
        weak var overlay: InkOverlayView?
        weak var cropper: CropOverlayView?
        var sessionID: UUID?
        weak var session: PDFDocumentSession?
        func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
            session?.prepareForDisplay(page)
            return nil
        }
        var updatingView = false
        var ownerOnTextSelection: ((PDFSelection?) -> Void)?
        var ownerOnScaleChange: ((Double) -> Void)?
        var ownerOnDisplayedScale: ((Double) -> Void)?
        var ownerOnFormChange: (() -> Void)?
        var lastSearchSelection: PDFSelection?
        var formChangeScheduled = false
        nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
        nonisolated(unsafe) var printToken: NSObjectProtocol?
        nonisolated(unsafe) private var scrollToken: NSObjectProtocol?

        init(onPageChange: ((Int) -> Void)?) {
            self.onPageChange = onPageChange
        }

        deinit {
            if let token = printToken {
                NotificationCenter.default.removeObserver(token)
            }
            for token in observers { NotificationCenter.default.removeObserver(token) }
            if let scrollToken { NotificationCenter.default.removeObserver(scrollToken) }
        }

        func observe(_ pdf: PDFView) {
            observers.append(NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: pdf, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.pdfViewPageChanged() }
            })
            observers.append(NotificationCenter.default.addObserver(forName: .PDFViewSelectionChanged, object: pdf, queue: .main) { [weak self, weak pdf] _ in
                Task { @MainActor [weak self, weak pdf] in self?.ownerOnTextSelection?(pdf?.currentSelection) }
            })
            observers.append(NotificationCenter.default.addObserver(forName: .PDFViewScaleChanged, object: pdf, queue: .main) { [weak self, weak pdf] _ in
                MainActor.assumeIsolated {
                    self?.overlay?.viewportChanged()
                    self?.cropper?.viewportChanged()
                    if let self, let pdf { self.ownerOnDisplayedScale?(Double(pdf.scaleFactor) * 100) }
                    guard let self, let pdf, !self.updatingView, !pdf.autoScales,
                          (pdf as? SourceProtectedPDFView)?.fitsPageWidth != true else { return }
                    let percent = Double(pdf.scaleFactor) * 100
                    Task { @MainActor [weak self] in self?.ownerOnScaleChange?(percent) }
                }
            })
            observers.append(NotificationCenter.default.addObserver(forName: .PDFViewAnnotationHit, object: pdf, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.ownerOnFormChange?() }
            })
            // Typing in another window (or a sheet of another document) cannot
            // change this PDF's widgets. Coalesce bursts into one form scan.
            observers.append(NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: nil, queue: .main) { [weak self, weak pdf] note in
                // Delivered on the main queue; only the sender's identity is read.
                nonisolated(unsafe) let sender = note.object
                MainActor.assumeIsolated {
                    guard let self, let pdf, let editor = sender as? NSView, editor.window === pdf.window, !self.formChangeScheduled else { return }
                    self.formChangeScheduled = true
                    Task { @MainActor [weak self] in self?.formChangeScheduled = false; self?.ownerOnFormChange?() }
                }
            })
        }

        func observeScrollBounds() {
            if let scrollToken { NotificationCenter.default.removeObserver(scrollToken); self.scrollToken = nil }
            observedClip = nil
            // PDFKit builds its scroll view after the document lays out; retry
            // until it exists instead of silently never following scrolling.
            guard let clip = pdfView.flatMap(PDFViewWrapper.scrollView(in:))?.contentView else {

                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(120))
                    guard let self, self.scrollToken == nil, self.pdfView?.document != nil else { return }
                    self.observeScrollBounds()
                }
                return
            }
            observedClip = clip

            clip.postsBoundsChangedNotifications = true
            scrollToken = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.overlay?.viewportChanged(); self?.cropper?.viewportChanged()
                    self?.scrollPageChanged()
                }
            }
        }
        /// PDFKit does not always post a page change while the reader scrolls
        /// continuously. Follow the page under the middle of the viewport so the
        /// page field, subtitle and thumbnails track scrolling.
        func scrollPageChanged() {
            guard !updatingView, (pdfView as? SourceProtectedPDFView)?.pendingInitialPageIndex == nil,
                  let view = pdfView, let doc = view.document,
                  let page = view.page(for: CGPoint(x: view.bounds.midX, y: view.bounds.midY), nearest: true)
            else { return }
            let idx = doc.index(for: page)
            guard idx >= 0, idx != lastReportedPage else { return }
            lastReportedPage = idx
            onPageChange?(idx)
        }
        func pdfViewPageChanged() {
            guard !updatingView, (pdfView as? SourceProtectedPDFView)?.pendingInitialPageIndex == nil else { return }
            guard let view = pdfView,
                  let doc = view.document,
                  let page = view.currentPage
            else { return }
            let idx = doc.index(for: page)
            if idx >= 0 { lastReportedPage = idx; onPageChange?(idx) }
        }
    }
}

/// PDFKit normally permits editing widgets by mouse/Tab even when custom tools
/// are disabled. Keep text selection and scrolling on sources, block field entry.
final class SourceProtectedPDFView: PDFView {
    var fitsPageWidth = false
    var pendingInitialPageIndex: Int?
    var onKey: ((NSEvent) -> Bool)?
    override func layout() {
        super.layout()
        fitPageWidth()
        applyPendingInitialPage()
        // PDFKit's scroll view never autohides, so a horizontal scroller
        // shown while a side column slid in stayed as an empty track after
        // the page fitted again. Let AppKit hide scrollers that aren't needed.
        if let scroll = PDFViewWrapper.scrollView(in: self), !scroll.autohidesScrollers {
            scroll.autohidesScrollers = true
        }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // The frame may already be final when the view joins the window, so
        // layout() is not guaranteed to run again; apply on the next turn.
        DispatchQueue.main.async { [weak self] in self?.applyPendingInitialPage() }
    }
    /// Shows the requested restore page once the view can display it, then
    /// clears the flag so scrolling updates the page field again. Until then
    /// PDFKit's initial page notifications are ignored.
    @discardableResult func applyPendingInitialPage() -> Bool {
        guard window != nil, bounds.width > 30, bounds.height > 30,
              let index = pendingInitialPageIndex, let page = document?.page(at: index) else { return false }
        go(to: page)
        pendingInitialPageIndex = nil
        return true
    }
    func fitPageWidth() {
        guard fitsPageWidth, bounds.width > 30, let page = currentPage ?? document?.page(at: 0) else { return }
        let rect = page.bounds(for: .cropBox)
        var width = page.rotation % 180 == 0 ? rect.width : rect.height
        if displayMode == .twoUp || displayMode == .twoUpContinuous { width = width * 2 + 10 }
        guard width > 0 else { return }
        // Measure the visible width: an always-visible vertical scroller
        // (System Settings › Appearance) and PDFKit's page margins take room
        // that would otherwise leave a horizontal scroll bar.
        let visible = PDFViewWrapper.scrollView(in: self)?.contentView.frame.width ?? bounds.width
        let usable = visible - pageBreakMargins.left - pageBreakMargins.right - 12
        let factor = min(max(usable / width, minScaleFactor), maxScaleFactor)
        guard abs(scaleFactor - factor) > 0.002 else { return }
        scaleFactor = factor
        // A side column sliding in shrinks the page over several frames; let
        // the scroll view drop a horizontal scroller shown mid-animation.
        layoutDocumentView()
    }
    var sourceReadOnly = true
    override func mouseDown(with event: NSEvent) {
        if sourceReadOnly {
            let point = convert(event.locationInWindow, from: nil)
            if let page = page(for: point, nearest: false),
               page.annotations.contains(where: { $0.type == "Widget" && $0.bounds.contains(convert(point, to: page)) }) { return }
        }
        super.mouseDown(with: event)
    }
    override func keyDown(with event: NSEvent) {
        // Tab is the only key that can focus a widget (clicks on widgets are
        // blocked above), so Space/Return keep scrolling a read-only source.
        if sourceReadOnly && event.keyCode == 48 { return }
        if onKey?(event) == true { return }
        super.keyDown(with: event)
    }
}



import AppKit
import SwiftUI

/// A document canvas with contextual controls; commands live in the native menu.
struct ViewerView: View {
    @Bindable var model: ViewerViewModel
    @Environment(LibraryStore.self) var library
    @AppStorage("showDocSidebar") private var showDocSidebar = true
    @State private var pageInput = "1"
    @State private var confirmCrop = false
    var libraryItemID: UUID?

    var body: some View {
        VStack(spacing: 0) {
            WorkspaceNoticeBar(model: model)
            // Task tools in one flat strip under the tabs; reading has none.
            if model.task != .read || model.cropMode {
                TaskContextBar(model: model, onCrop: { confirmCrop = true })
            }
            // The page area runs edge to edge, with a small page pill.
            Group {
                if showsPageGrid { PageGridView(model: model) }
                else { canvas.help(model.task == .annotate && model.canEdit ? interactionLabel : "") }
            }
            .overlay(alignment: .bottom) {
                if !showsPageGrid && model.session.document != nil && !model.session.isLocked {
                    PagePill(model: model, pageInput: $pageInput).padding(.bottom, 14)
                }
            }
            .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .fileImporter(isPresented: $model.showImagePicker, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { model.importObjectImage(url) }
            else if case .failure(let error) = result { model.errorMessage = error.localizedDescription }
        }
        .fileImporter(isPresented: $model.showMergeImporter, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.mergePDFs(urls: urls) }
            else if case .failure(let error) = result { model.errorMessage = error.localizedDescription }
        }
        .sheet(isPresented: $model.showSearchableOCRSheet) { SearchableOCRView(model: model) }
        .sheet(isPresented: $model.showPageEditorSheet) { PageEditorView(model: model) }
        .sheet(isPresented: $model.showSplitPDFSheet) { SplitPDFView(model: model) }
        .sheet(isPresented: $model.showPageInsertionSheet) { InsertPagesView(model: model) }
        .sheet(isPresented: $model.showExportSheet) { ExportView(model: model) }
        .sheet(isPresented: $model.showSignatureSheet) { SignaturePadView(model: model) }
        .focusedSceneValue(\.viewerModel, model)
        .alert(L("File bị khóa"), isPresented: $model.passwordNeeded) {
            SecureField(L("Mật khẩu"), text: $model.passwordInput)
            Button(L("Mở khóa")) { model.unlock() }
            Button(L("Để sau"), role: .cancel) { model.passwordInput = "" }
        } message: { Text(L("Nhập mật khẩu để đọc file này.")) }
        .alert(L("Lỗi"), isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
        .confirmationDialog(L("Cắt phối cảnh chuyển trang này thành ảnh, mất lớp chữ và biểu mẫu của trang. Có thể hoàn tác trong phiên đang mở."), isPresented: $confirmCrop, titleVisibility: .visible) {
            Button(L("Áp dụng cắt")) { model.applyCrop() }
            Button(L("Hủy"), role: .cancel) { }
        }
        .onDisappear {
            _ = model.finishInlineEditing?()
            model.cancelObjectEdit(); model.objectPointerGesture = false
        }
        .onAppear { pageInput = String(model.currentPageIndex + 1) }
        .onChange(of: model.currentPageIndex) { _, index in pageInput = String(index + 1) }
        .onChange(of: model.showSearch) { _, shown in
            if shown { showDocSidebar = true; model.sidebarTab = .search }

        }
        .onChange(of: model.task) { _, _ in
            if let editor=NSApp.keyWindow?.firstResponder as? NSTextView, !editor.hasMarkedText() {
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
        }
        .onChange(of: model.searchText) { _, _ in model.cancelSearch(); model.searchHits = []; model.searchSelections = []; model.visibleSearchSelection = nil }
        .onChange(of: model.passwordNeeded) { _, needed in
            if !needed, let url = model.session.url { library.touch(url: url, pageCount: model.pageCount, lastPage: 0) }
        }
        .onChange(of: model.session.url) { _, url in
            if let url, model.session.isWorkingCopy { library.touch(url: url, pageCount: model.pageCount, lastPage: model.currentPageIndex) }
            else if let id = libraryItemID, let url { library.relink(itemID: id, url: url) }
        }
    }

    private var canvas: some View {
        PDFViewWrapper(
            session: model.session,
            currentPageIndex: $model.currentPageIndex,
            isDrawingEnabled: model.inkDrawingEnabled,
            strokeColor: NSColor(model.inkColor),
            strokeWidth: model.inkLineWidth,
            displayMode: model.displayMode.pdfMode,
            nightMode: model.nightMode,
            zoomPercent: model.zoomPercent,
            interactionSelectMode: model.selectMode,
            cropModeEnabled: model.cropMode,
            placeArmed: model.placeTool != nil,
            selection: model.selectedAnnotation,
            searchSelection: model.visibleSearchSelection,
            editorModel: model,
            objectPreviewRevision: model.objectPreviewRevision,
            onTextSelection: { model.updateTextSelection($0) },
            onScaleChange: { model.zoomPercent = $0 },
            onDisplayedScale: { model.displayedZoomPercent = $0 },
            onKey: { model.handleToolShortcut($0) },
            onFormChange: { model.observeFormChanges() },
            onDelete: { model.deleteSelected() },
            onCancel: { model.interaction = .text; model.selectedAnnotation = nil },
            onPageChange: { index in
                model.currentPageIndex = index
                model.refreshAnnotations()
                if let id = libraryItemID { library.updateProgress(itemID: id, page: index) }
            },
            onStroke: { model.commitStroke(pageIndex: $0, path: $1) },
            onSelect: { model.handlePageClick(pageIndex: $0, point: $1) },
            onCropChange: { model.cropQuad = $0 },
            onMoveEnd: { _, point in model.moveSelected(to: point) }
        )
        .overlay {
            if model.session.isLocked {
                VStack(spacing: 12) {
                    Image(systemName: "lock.doc").font(.largeTitle).foregroundStyle(.secondary)
                    Text(L("Tài liệu đang khóa")).font(.headline)
                    Button(L("Mở khóa")) { model.passwordNeeded = true }.buttonStyle(.borderedProminent)
                }.padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            } else if model.session.document == nil {
                ContentUnavailableView(L("Không mở được tài liệu"), systemImage: "doc.badge.ellipsis", description: Text(L("Dùng ⌘O để mở PDF khác.")))
            }
        }
    }

    private var interactionLabel: String {
        if model.lassoEnabled { return L("Khoanh vùng chọn nhiều nét/đối tượng · ⌘ để thêm lựa chọn") }
        if model.erasing { return model.eraseWholeStroke ? L("Tẩy cả nét · Esc để kết thúc") : L("Tẩy đoạn nét · Esc để kết thúc") }
        if model.cropMode { return L("Kéo 4 góc để nắn tài liệu; trang kết quả là ảnh") }
        if let tool = model.placeTool { return L("Bấm hoặc kéo trên trang để đặt %@" , String(describing: tool.title.lowercased())) }
        if model.inkDrawingEnabled { return L("Vẽ trực tiếp trên trang · cuộn để di chuyển · Esc để kết thúc") }
        return L("Bấm chọn chú thích · kéo để di chuyển · Delete để xóa")
    }

    private var showsPageGrid: Bool { model.task == .pages && !model.cropMode && model.canRead }
}

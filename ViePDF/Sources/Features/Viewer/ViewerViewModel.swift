import AppKit
import PDFKit
import SwiftUI

/// ViewModel của màn đọc: giữ session PDFKit + trạng thái UI.
/// @MainActor vì PDFDocument bắt buộc main-thread.
@MainActor
@Observable
final class ViewerViewModel {
    let session = PDFDocumentSession()
    var currentPageIndex: Int = 0
    var searchText: String = ""
    var searchHits: [PDFSearchHit] = []
    var errorMessage: String?
    var task: WorkspaceTask = .read
    var interaction: DocumentInteraction = .text
    var showInspector = false
    var showSearch = false
    var searchFocusRequest = 0
    var showMergeImporter = false
    var toolsExpanded = true
    var zoomPercent = Double(UserDefaults.standard.integer(forKey: "defaultZoom"))
    var selectedPageIndices = Set<Int>()
    var searchHitIndex = 0
    var searchSelections: [PDFSelection] = []
    var visibleSearchSelection: PDFSelection?
    var textSelection: PDFSelection?
    var hasTextSelection = false
    var pendingSignatureID: UUID?
    var saveInProgress = false
    var saveNotice: String?

    var canRead: Bool { session.document != nil && !session.isLocked && pageCount > 0 }
    var canEdit: Bool { canRead && session.isWorkingCopy }
    var canStartReadWork: Bool { canRead && !exportRunning && !compressRunning && !ocrRunning && !saveInProgress }

    func activateTask(_ task: WorkspaceTask) {
        if let finish = finishInlineEditing, !finish() { return }
        if objectPointerGesture { cancelObjectEdit() } else { commitObjectEdit() }
        self.task = task
        interaction = .text
        selectedAnnotation = nil
        cropQuad = []
        pendingSignatureID = nil
        showInspector = task == .annotate || task == .forms || task == .ocr || task == .protect
        if task == .forms { refreshFormFields() }
        if task == .pages && selectedPageIndices.isEmpty { selectedPageIndices = [currentPageIndex] }
        if task == .annotate, canEdit,
           UserDefaults.standard.object(forKey: "rememberAnnotationTool") as? Bool ?? true,
           let raw = UserDefaults.standard.string(forKey: "lastAnnotationTool"),
           let tool = WorkspaceAnnotationTool(rawValue: raw), tool != .image {
            switch tool {
            case .draw: interaction = .draw; annotationTool = .ink
            case .select: interaction = .select
            case .lasso: interaction = .lasso
            case .note: interaction = .place(.note); annotationTool = .note
            case .text: interaction = .place(.text); annotationTool = .text
            case .rectangle: interaction = .place(.rectangle); annotationTool = .rectangle
            case .ellipse: interaction = .place(.ellipse); annotationTool = .ellipse
            case .eraseStroke: interaction = .erase(whole: true)
            case .eraseSegment: interaction = .erase(whole: false)
            default: break
            }
        }
    }

    // MARK: - Sheets

    var showAnnotateSheet = false
    var showPageEditorSheet = false
    var showSplitPDFSheet = false
    var showPageInsertionSheet = false
    var pageInsertionSource: PageInsertionSource = .pdf
    var pageOperationError: String?
    var showOCRSheet = false
    var showSignatureSheet = false
    var showFormSheet = false
    var showExportSheet = false
    var showImagePicker = false
    var ocrPreprocessing = OCRPreprocessingOptions()
    var showSearchableOCRSheet = false
    var pendingImageData: Data?
    var proError: String?
    var proNotice: String?
    var searchableLines: [Int: [OCRTextLine]] = [:]
    var searchableRevision: Int?
    var searchableDocument: PDFDocument?


    /// true khi bản làm việc có thay đổi chưa lưu.
    var isDirty = false

    /// Chỉ lưu bản làm việc; bản gốc không có đường ghi đè/tự lưu.
    func save(completion: @escaping @MainActor (Bool) -> Void = { _ in }) {
        guard finishRealtimeEditing() else { completion(false); return }
        // An autosave is writing in the background: run this save after it,
        // so two writers never race on the same file.
        if backgroundSave != nil { pendingSaveCompletions.append(completion); return }
        guard canEdit, !saveInProgress, let url = session.url else { completion(false); return }
        cancelAutosave()
        saveInProgress = true
        do {
            let started = ProcessInfo.processInfo.systemUptime
            try session.save(to: url)
            lastSaveSeconds = ProcessInfo.processInfo.systemUptime - started
            isDirty = false
            saveInProgress = false
            saveNotice = session.safetyNotice ?? L("Đã lưu bản làm việc")
            completion(true)
        } catch let safety as DocumentSafetyError {
            saveInProgress = false
            errorMessage = safety.localizedDescription
            completion(false)
        } catch {
            saveWithFallback(suggestedName: url.lastPathComponent, completion: completion)
        }
    }

    private func saveWithFallback(suggestedName: String, completion: @escaping @MainActor (Bool) -> Void) {
        let panel = NSSavePanel()
        ExportDirectoryPreference.configure(panel)
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = suggestedName
        let delegate = SafeSavePanelDelegate { try SourceFileProtection.shared.validate($0) }
        panel.delegate = delegate
        let currentURL = session.url
        panel.begin { [self, delegate] response in
            _ = delegate
            guard response == .OK, let url = panel.url else {
                saveInProgress = false
                completion(false)
                return
            }
            do {
                guard canEdit, session.url == currentURL else { throw PageOperationError.documentChanged }
                try session.save(to: url)
                session.adoptSavedURL(url)
                ExportDirectoryPreference.remember(url)
                isDirty = false
                saveInProgress = false
                saveNotice = session.safetyNotice ?? L("Đã lưu bản làm việc")
                completion(true)
            } catch {
                saveInProgress = false
                errorMessage = error.localizedDescription
                completion(false)
            }
        }
    }

    // MARK: - Annotate state

    var annotationTool: AnnotationTool = .highlight
    var annotationColor: Color = .yellow
    var annotationText: String = ""
    var signatureName: String = ""
    var pageAnnotations: [AnnotationInfo] = []
    var annotateNotice: String?

    // MARK: - Chèn tại điểm bấm

    /// Công cụ đang chờ đặt lên trang (nil = tắt). Bật từ sheet Chú thích.
    var placeTool: AnnotationTool? {
        get { if case .place(let tool) = interaction { tool } else { nil } }
        set { if let tool = newValue { interaction = .place(tool) } else if case .place = interaction { interaction = .text } }
    }

    static let placeableTools: [AnnotationTool] = [.note, .text, .rectangle, .ellipse]

    func armPlace(_ tool: AnnotationTool) {
        guard canEdit, Self.placeableTools.contains(tool) else { return }
        showAnnotateSheet = false
        setDrawMode(false)
        setSelectMode(false)
        cancelCrop()
        placeTool = tool
        task = .annotate
        selectedAnnotation = nil
        if annotationTool != tool {
            annotationColor = tool == .text ? .black : tool == .note ? .yellow : .blue
        }
        annotationTool = tool
        showInspector = true
    }

    func cancelPlace() {
        placeTool = nil
        pendingSignatureID = nil
    }

    func armSignature(id: UUID) {
        guard canEdit else { return }
        task = .forms
        selectedAnnotation = nil
        pendingSignatureID = id
        interaction = .place(.signature)
        showInspector = true
    }

    /// Bấm lên trang: đang gài đặt thì chèn tại điểm, không thì chọn như cũ.
    func handlePageClick(pageIndex: Int, point: NSPoint) {
        guard canEdit else { return }
        if let tool = placeTool {
            placeAt(tool, pageIndex: pageIndex, point: point)
            placeTool = nil
        } else {
            selectAnnotationAt(pageIndex: pageIndex, point: point)
        }
    }

    private func placeAt(_ tool: AnnotationTool, pageIndex: Int, point: NSPoint) {
        guard canEdit else { return }
        let color = NSColor(annotationColor)
        let created: PDFAnnotation?
        switch tool {
        case .note:
            created = AnnotationService.addNote(
                in: session, pageIndex: pageIndex, text: annotationText,
                color: color, center: point
            )
        case .text:
            created = AnnotationService.addFreeText(
                in: session, pageIndex: pageIndex, text: annotationText, color: color, center: point
            )
        case .rectangle, .ellipse:
            created = AnnotationService.addShape(
                in: session, pageIndex: pageIndex, kind: tool, color: color, center: point
            )
        case .signature:
            if let id = pendingSignatureID, let signature = signatures.items.first(where: { $0.id == id }),
               let page = session.page(at: pageIndex) {
                let rect = AnnotationService.clampedRect(center: point, size: signatureSize, in: page.bounds(for: .cropBox))
                created = AnnotationService.stampSignature(in: session, pageIndex: pageIndex, signature: signature, rect: rect, color: NSColor(inkColor))
            } else { created = nil }
        default:
            created = nil
        }
        guard let ann = created else {
            annotateNotice = L("Đặt thất bại.")
            return
        }
        pushUndo(.addedAnnotations([(pageIndex, ann)]))
        // Chọn luôn để user kéo/sửa tiếp ngay: bật chế độ chọn luôn
        // (đúng thiết kế "đặt 1 lần, chọn luôn để kéo/sửa tiếp").
        setSelectMode(true)
        if let page = session.page(at: pageIndex),
           let i = page.annotations.firstIndex(where: { $0 === ann })
        {
            selectedAnnotation = SelectedAnnotation(id: i, pageIndex: pageIndex)
        }
        annotateNotice = L("Đã đặt %@ — kéo để di chuyển, bấm để sửa." , String(describing: tool.title))
        showInspector = true
        pendingSignatureID = nil
        docChanged()
    }

    // MARK: - Chọn & sửa annotation

    struct SelectedAnnotation: Identifiable, Hashable, Sendable {
        let id: Int // index trong page.annotations
        let pageIndex: Int
    }

    var objectSelection: [PDFObjectRef] = []
    var objectPreviewRevision = 0
    var objectEditBefore: [ObjectPageSnapshot]?
    /// Partial-erase fragments added on top during a gesture; their z-order is
    /// restored once when the edit commits.
    @ObservationIgnored var eraseReplacements: [(original: PDFAnnotation, pieces: [PDFAnnotation])] = []
    var objectEditChanged = false
    var objectEditLabel = L("Sửa đối tượng")
    var objectPointerGesture = false
    var keepObjectTool = false
    var eraserRadius: Double = 10
    @ObservationIgnored var propertyCommitTask: Task<Void, Never>?
    @ObservationIgnored var finishInlineEditing: (() -> Bool)?
    var selectedAnnotation: SelectedAnnotation? {
        didSet { if oldValue != selectedAnnotation { objectSelection = [] } }
    }

    /// Bấm vào trang ở chế độ chọn: lấy annotation trên cùng chứa điểm (bỏ popup).
    func selectAnnotationAt(pageIndex: Int, point: NSPoint) {
        guard let page = session.page(at: pageIndex) else { return }
        selectObject(at: point, page: page)
    }

    func selectedPair() -> (page: PDFPage, ann: PDFAnnotation)? {
        guard let sel = selectedAnnotation,
              let page = session.page(at: sel.pageIndex),
              page.annotations.indices.contains(sel.id)
        else { return nil }
        return (page, page.annotations[sel.id])
    }

    /// Tên loại + nội dung của annotation đang chọn (để hiện UI sửa).
    var selectedTypeName: String? {
        selectedPair()?.ann.type
    }

    var selectedContents: String {
        let _ = objectPreviewRevision
        return         selectedPair()?.ann.contents ?? ""
    }

    var allAnnotations: [AnnotationInfo] {
        (0..<pageCount).flatMap { AnnotationService.list(pageIndex: $0, in: session) }.filter { $0.typeName != "Widget" }
    }

    func selectAnnotation(_ info: AnnotationInfo) {
        commitObjectEdit()
        guard let page = session.page(at: info.pageIndex), page.annotations.indices.contains(info.id) else { return }
        task = .annotate
        interaction = .select
        goToPage(info.pageIndex)
        selectedAnnotation = SelectedAnnotation(id: info.id, pageIndex: info.pageIndex)
        annotationColor = Color(nsColor: page.annotations[info.id].color)
        annotationText = page.annotations[info.id].contents ?? ""
        showInspector = true
    }

    /// Đổi màu annotation đang chọn (chữ thì đổi cả màu chữ).
    func setSelectedColor(_ color: NSColor) {
        guard canEdit else { return }
        changeSelectedStyle(color: color); commitObjectEdit()
    }
    func setSelectedText(_ text: String) {
        guard canEdit else { return }
        previewSelectedText(text, coalescing: false); commitObjectEdit()
    }
    func deleteSelected() { removeSelectedObjects() }
    func moveSelected(to origin: NSPoint) {
        guard canEdit else { return }
        guard let bounds = objectBounds, let page = selectedObjects.first?.page else { return }
        beginObjectEdit(label: L("Di chuyển đối tượng"))
        previewTransform(from: bounds, to: clampObjectRect(CGRect(origin: origin, size: bounds.size), page: page))
        commitObjectEdit()
    }

    private func removeAnnotation(id: Int, pageIndex: Int) {
        guard let page = session.page(at: pageIndex),
              page.annotations.indices.contains(id)
        else { return }
        let ann = page.annotations[id]
        page.removeAnnotation(ann)
        pushUndo(.removedAnnotation(pageIndex: pageIndex, annotation: ann))
        if pageIndex == currentPageIndex {
            // Giữ currentPageIndex, chỉ tươi sidebar.
            refreshAnnotations()
        }
        docChanged()
    }

    var inkDrawingEnabled: Bool {
        get { if case .draw = interaction { true } else { false } }
        set { if newValue { interaction = .draw } else if case .draw = interaction { interaction = .text } }
    }
    var inkColor: Color = Color(nsColor: AppPreferences.inkColor())
    var inkLineWidth: Double = AppPreferences.number("defaultInkWidth", range: 1...10, fallback: 3)
    /// Chế độ bấm chọn annotation để sửa (tắt vẽ khi bật).
    var selectMode: Bool {
        get { if case .select = interaction { true } else { false } }
        set { if newValue { interaction = .select } else if case .select = interaction { interaction = .text } }
    }

    func setDrawMode(_ on: Bool) {
        guard !on || canEdit else { return }
        guard finishRealtimeEditing() else { return }
        if on { selectedAnnotation = nil; objectSelection = [] }
        inkDrawingEnabled = on
        if on {
            selectMode = false
            placeTool = nil
            task = .annotate
            showInspector = true
        }
    }

    func setSelectMode(_ on: Bool) {
        guard !on || canEdit else { return }
        guard finishRealtimeEditing() else { return }
        selectMode = on
        if on {
            inkDrawingEnabled = false
            placeTool = nil
        }
    }

    func commitStroke(pageIndex: Int, path: NSBezierPath) {
        guard canEdit else { return }
        guard let ann = AnnotationService.addInkPath(
            in: session,
            pageIndex: pageIndex,
            path: path,
            color: NSColor(inkColor),
            width: inkLineWidth
        ) else {
            errorMessage = L("Nét vẽ nằm ngoài trang.")
            return
        }
        pushUndo(.addedAnnotations([(pageIndex, ann)]))
        docChanged()
    }

    // MARK: - Chữ ký điện tử

    let signatures = SignatureStore()
    var signaturePosition: SignaturePosition = .botRight
    var signatureSizePreset: Int = 1 // 0 nhỏ, 1 vừa, 2 lớn

    var signatureSize: CGSize {
        switch signatureSizePreset {
        case 0: return CGSize(width: 160, height: 60)
        case 2: return CGSize(width: 300, height: 120)
        default: return CGSize(width: 220, height: 90)
        }
    }

    func stampSignature(id: UUID) {
        guard canEdit else { return }
        guard let sig = signatures.items.first(where: { $0.id == id }),
              let page = session.page(at: currentPageIndex)
        else { return }
        let rect = signaturePosition.rect(
            pageBounds: page.bounds(for: .cropBox),
            size: signatureSize
        )
        guard let ann = AnnotationService.stampSignature(
            in: session, pageIndex: currentPageIndex,
            signature: sig, rect: rect, color: NSColor(inkColor)
        ) else {
            annotateNotice = L("Đóng dấu thất bại.")
            return
        }
        pushUndo(.addedAnnotations([(currentPageIndex, ann)]))
        annotateNotice = L("Đã đóng dấu vào trang %@." , String(describing: currentPageIndex + 1))
        docChanged()
    }

    // MARK: - Form

    private struct ReadCacheKey: Equatable {
        let document: ObjectIdentifier?
        let revision: Int
    }
    private var readCacheKey: ReadCacheKey {
        ReadCacheKey(document: session.document.map(ObjectIdentifier.init), revision: session.revision)
    }
    @ObservationIgnored private var formCache: (ReadCacheKey, [FormFieldInfo])?
    private var formCacheVersion = 0
    var formFields: [FormFieldInfo] {
        get {
            _ = formCacheVersion
            let key = readCacheKey
            if formCache?.0 != key {
                formCache = (key, FormService.fields(in: session))
                formSnapshots = FormService.snapshots(in: session)
            }
            return formCache?.1 ?? []
        }
        set { formCache = (readCacheKey, newValue); formCacheVersion += 1 }
    }
    @ObservationIgnored private var formSnapshots: [FormValueSnapshot] = []

    func refreshFormFields() {
        formFields = FormService.fields(in: session)
        formSnapshots = FormService.snapshots(in:session)
    }

    func observeFormChanges() {
        guard canEdit else { FormService.restoreValues(formSnapshots); return }
        let fields = FormService.fields(in: session)
        guard fields != formFields else { return }
        let after=FormService.snapshots(in:session)
        let before=formSnapshots.filter { old in after.contains { $0.annotation === old.annotation } }
        if before.count == after.count, !zip(before,after).allSatisfy({$0.same(as:$1)}) {
            pushUndo(.formValues(before:before,after:after))
        }
        docChanged()
    }

    /// Ghi giá trị form + cập nhật đúng dòng (không tải lại cả danh sách để
    /// TextField không mất focus khi đang gõ).
    func setFormText(field: FormFieldInfo, value: String) {
        guard canEdit else { return }
        guard field.textValue != value else { return }
        guard finishRealtimeEditing() else { return }
        let before=FormService.snapshots(in:session)
        FormService.setText(value, fieldID: field.id, pageIndex: field.pageIndex, in: session)
        let after=FormService.snapshots(in:session)
        guard !zip(before,after).allSatisfy({$0.same(as:$1)}) else { return }
        pushUndo(.formValues(before:before,after:after))
        if let i = formFields.firstIndex(where: { $0.id == field.id && $0.pageIndex == field.pageIndex }) {
            formFields[i] = FormFieldInfo(
                id: field.id, pageIndex: field.pageIndex, name: field.name,
                kind: field.kind, textValue: value, boolValue: field.boolValue
            )
        }
        docChanged()
    }

    func setFormBool(field: FormFieldInfo, on: Bool) {
        guard canEdit else { return }
        guard field.boolValue != on else { return }
        guard finishRealtimeEditing() else { return }
        let before=FormService.snapshots(in:session)
        FormService.setBool(on, fieldID: field.id, pageIndex: field.pageIndex, in: session)
        let after=FormService.snapshots(in:session)
        guard !zip(before,after).allSatisfy({$0.same(as:$1)}) else { return }
        pushUndo(.formValues(before:before,after:after))
        if let i = formFields.firstIndex(where: { $0.id == field.id && $0.pageIndex == field.pageIndex }) {
            formFields[i] = FormFieldInfo(
                id: field.id, pageIndex: field.pageIndex, name: field.name,
                kind: field.kind, textValue: field.textValue, boolValue: on
            )
        }
        docChanged()
    }

    func clearForm() {
        guard canEdit, finishRealtimeEditing() else { return }
        let before=FormService.snapshots(in:session)
        let n = FormService.clearAll(in: session)
        let after=FormService.snapshots(in:session)
        let changed = !zip(before,after).allSatisfy({$0.same(as:$1)})
        if changed { pushUndo(.formValues(before:before,after:after)) }
        annotateNotice = n > 0 ? L("Đã xóa trắng %@ field." , String(describing: n)) : L("PDF này không có form.")
        refreshFormFields()
        if changed { docChanged() }
    }

    // MARK: - OCR state

    var ocrTextByPage: [Int: String] = [:]
    var ocrRunning = false
    var ocrProgress: Double = 0
    var ocrLanguage: OCRLanguage = OCRLanguage(rawValue: UserDefaults.standard.string(forKey: "defaultOCRLanguage") ?? "") ?? .vietnameseEnglish
    var ocrTask: Task<Void, Never>?
    private var ocrGeneration = 0

    // MARK: - Compress state

    var lastCompressInfo: String?
    var compressionPreviewDocument: PDFDocument?
    var showCompressionPreview = false

    var pageCount: Int { session.pageCount }

    // MARK: - Đọc: hiển thị, đêm, mục lục

    var displayMode: ReadingDisplayMode = ReadingDisplayMode(
        rawValue: UserDefaults.standard.string(forKey: "displayMode") ?? ""
    ) ?? .single
    var nightMode = UserDefaults.standard.bool(forKey: "nightMode")
    var sidebarTab = SidebarTab.pages
    @ObservationIgnored private var outlineCache: (ReadCacheKey, [OutlineNode])?
    private var outlineCacheVersion = 0
    var outlineNodes: [OutlineNode] {
        get {
            _ = outlineCacheVersion
            let key = readCacheKey
            if outlineCache?.0 != key { outlineCache = (key, OutlineService.outline(session)) }
            return outlineCache?.1 ?? []
        }
        set { outlineCache = (readCacheKey, newValue); outlineCacheVersion += 1 }
    }

    // MARK: - Thu phóng

    static let zoomSteps: [Double] = [25, 50, 75, 100, 125, 150, 200, 300, 400, 600, 800]
    /// Scale PDFKit is showing now (also in Automatic / Fit width), for steps.
    @ObservationIgnored var displayedZoomPercent: Double = 100
    private var effectiveZoom: Double { zoomPercent > 0 ? zoomPercent : displayedZoomPercent }
    func zoomIn() { zoomPercent = Self.zoomSteps.first { $0 > effectiveZoom + 0.5 } ?? Self.zoomSteps.last! }
    func zoomOut() { zoomPercent = Self.zoomSteps.last { $0 < effectiveZoom - 0.5 } ?? Self.zoomSteps.first! }
    func actualSize() { zoomPercent = 100 }

    func setDisplayMode(_ mode: ReadingDisplayMode) {
        displayMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "displayMode")
    }

    func toggleNight() {
        nightMode.toggle()
        UserDefaults.standard.set(nightMode, forKey: "nightMode")
    }

    func refreshOutline() {
        outlineNodes = OutlineService.outline(session)
    }

    // MARK: - File khóa mật khẩu

    var passwordNeeded = false
    var passwordInput = ""
    var pageAfterUnlock: Int?

    func unlock() {
        if session.unlock(password: passwordInput) {
            if session.isWorkingCopy { for index in 0..<session.pageCount { _ = session.page(at: index) } }
            passwordInput = ""
            passwordNeeded = false
            currentPageIndex = min(max(pageAfterUnlock ?? 0, 0), max(session.pageCount - 1, 0))
            pageAfterUnlock = nil
            errorMessage = nil
            annotateNotice = nil
            saveNotice = nil
            objectSelection = []
            objectPointerGesture = false
            cropQuad = []
            searchSelections = []
            visibleSearchSelection = nil
            textSelection = nil
            hasTextSelection = false
            searchHitIndex = 0
            refreshAnnotations()
            session.bumpRevision()
            if session.isWorkingCopy { refreshOutline(); refreshFormFields() }
        } else {
            errorMessage = L("Sai mật khẩu.")
        }
    }

    // MARK: - Undo / Redo

    private var undoStack: [(String, EditAction)] = []
    private var redoStack: [(String, EditAction)] = []
    private let maxUndoDepth = 50

    var canUndo: Bool { canEdit && !undoStack.isEmpty }
    var canRedo: Bool { canEdit && !redoStack.isEmpty }
    var undoLabel: String { undoStack.last?.0 ?? L("Hoàn tác") }
    var redoLabel: String { redoStack.last?.0 ?? L("Làm lại") }

    func pushUndo(_ action: EditAction) {
        undoStack.append((action.label, action))
        if undoStack.count > maxUndoDepth { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    /// Gọi sau mọi đổi cấu trúc/nội dung: tươi thumbnail + sidebar + kẹp trang.
    /// `pages`: the only pages whose content changed, when the caller knows
    /// them. Thumbnails of other pages are then kept.
    func docChanged(operation: String? = nil, pages: [PDFPage]? = nil) {
        guard canEdit else { return }
        editGeneration += 1
        session.bumpRevision(changedPages: pages)
        isDirty = true
        if currentPageIndex >= pageCount {
            currentPageIndex = max(pageCount - 1, 0)
        }
        refreshAnnotations()
        // Outline and redaction lists are cached by revision and rebuilt only
        // when a view or command reads them. Form snapshots stay eager: they
        // are the undo baseline for the next typed field value.
        refreshFormFields()
        selectedPageIndices = selectedPageIndices.filter { $0 >= 0 && $0 < pageCount }
        textSelection = nil
        hasTextSelection = false
        saveNotice = nil
        // Annotation edits leave page text and PDFSelection pages valid.
        // Clear search results only when pages were added, removed or replaced.
        if !searchHits.isEmpty || searchRunning, currentPageIdentities() != searchPageIdentities {
            cancelSearch()
            visibleSearchSelection = nil
            searchSelections = []
            searchHits = []
        }
        scheduleAutosave()
    }

    @ObservationIgnored private var searchPageIdentities: [ObjectIdentifier] = []
    private func currentPageIdentities() -> [ObjectIdentifier] {
        guard let doc = session.document else { return [] }
        return (0..<doc.pageCount).compactMap { doc.page(at: $0).map(ObjectIdentifier.init) }
    }

    func undo() {
        guard canEdit else { return }
        if let finish = finishInlineEditing, !finish() { return }
        if objectPointerGesture { cancelObjectEdit(); return }
        commitObjectEdit()
        guard let (_, action) = undoStack.popLast() else { return }
        selectedAnnotation = nil
        applyUndo(action)
        // Gộp file / cắt phối cảnh chỉ undo được, không redo.
        if !isUndoOnly(action) {
            redoStack.append((action.label, action))
        }
        docChanged(operation: L("Hoàn tác: %@" , String(describing: action.label)), pages: objectPages(action))
    }

    func redo() {
        guard canEdit else { return }
        if let finish = finishInlineEditing, !finish() { return }
        if objectPointerGesture { cancelObjectEdit(); return }
        commitObjectEdit()
        guard let (_, action) = redoStack.popLast() else { return }
        selectedAnnotation = nil
        applyRedo(action)
        // Gộp file là no-op khi redo → không đẩy lại vào undo (tránh undo sau
        // xóa nhầm trang thật). Cắt phối cảnh cũng vậy (cần khung người dùng).
        if !isUndoOnly(action) {
            undoStack.append((action.label, action))
        }
        docChanged(operation: L("Làm lại: %@" , String(describing: action.label)), pages: objectPages(action))
    }

    /// Object edits touch only their snapshot pages; other actions may change
    /// page order or geometry and refresh every thumbnail.
    private func objectPages(_ action: EditAction) -> [PDFPage]? {
        if case .objectEdit(_, let before, _) = action { return before.map(\.page) }
        return nil
    }

    private func isUndoOnly(_ action: EditAction) -> Bool {
        switch action {
        case .mergedPages, .croppedPage:
            return true
        default:
            return false
        }
    }

    private func isMergeOnly(_ action: EditAction) -> Bool {
        isUndoOnly(action)
    }

    private func applyUndo(_ action: EditAction) {
        switch action {
        case .document(_, let old, _): selectObjects([]); session.replaceDocument(old)
        case .formValues(let before, _): FormService.restoreValues(before)
        case .objectEdit(_, let before, _):
            for snapshot in before { snapshot.apply() }
        case .replacedPages(_, let old, _), .pageOrder(let old, _):
            restorePages(old)
        case .insertedPages(let old, _, let previousIndex, _, _):
            selectObjects([])
            restorePages(old)
            currentPageIndex = previousIndex
            selectedPageIndices = [previousIndex]
        case .rotatedPages(let pages):
            for (page, rotation) in pages { page.rotation = rotation }
        case .addedAnnotations(let items):
            for (pIdx, ann) in items {
                if let page = session.page(at: pIdx),
                   let i = page.annotations.firstIndex(where: { $0 === ann })
                {
                    page.removeAnnotation(page.annotations[i])
                }
            }
        case .removedAnnotation(let pIdx, let ann):
            session.page(at: pIdx)?.addAnnotation(ann)
        case .removedPage(let idx, let page):
            if let doc = session.document {
                doc.insert(page, at: min(idx, doc.pageCount))
                currentPageIndex = min(idx, max(doc.pageCount - 1, 0))
            }
        case .insertedPage(let idx):
            try? session.remove(pageIndex: idx)
        case .rotatedPage(let idx, let page, let delta):
            // Chỉ xoay khi đúng object trang (tránh xoay nhầm sau khi xóa/chèn).
            if session.page(at: idx) === page {
                page.rotation -= delta
            }
        case .exchangedPages(let a, let b):
            DocumentProcessor.exchange(session, a, b)
            // Giữ nguyên trang đang xem, docChanged kẹp lại nếu lệch.
        case .burnedPages(let originals):
            // Undo đốt = gỡ trang ảnh, chèn lại trang gốc.
            if let doc = session.document {
                for (idx, page) in originals.sorted(by: { $0.0 < $1.0 }) {
                    if idx >= 0, idx < doc.pageCount {
                        doc.removePage(at: idx)
                        doc.insert(page, at: idx)
                    }
                }
            }
        case .croppedPage(let idx, let page):
            // Undo cắt = gỡ trang ảnh, chèn lại trang gốc.
            if let doc = session.document, idx >= 0, idx < doc.pageCount {
                doc.removePage(at: idx)
                doc.insert(page, at: idx)
            }
        case .modifiedAnnotation(let pIdx, let idx, let oldColor, let oldFont, let oldText, let oldRect, _, _, _, _):
            if let page = session.page(at: pIdx),
               page.annotations.indices.contains(idx)
            {
                let ann = page.annotations[idx]
                if let oldColor { ann.color = oldColor }
                if let oldFont { ann.fontColor = oldFont }
                ann.contents = oldText
                ann.bounds = oldRect
            }
        case .mergedPages(let previousCount):
            if let doc = session.document, doc.pageCount > previousCount {
                for _ in previousCount..<doc.pageCount {
                    doc.removePage(at: previousCount)
                }
            }
        }
    }

    private func applyRedo(_ action: EditAction) {
        switch action {
        case .document(_, _, let new): selectObjects([]); session.replaceDocument(new)
        case .formValues(_, let after): FormService.restoreValues(after)
        case .objectEdit(_, _, let after):
            for snapshot in after { snapshot.apply() }
        case .replacedPages(_, _, let new), .pageOrder(_, let new):
            restorePages(new)
        case .insertedPages(let old, let new, _, let insertedIndex, _):
            selectObjects([])
            restorePages(new)
            currentPageIndex = insertedIndex
            selectedPageIndices = Set(insertedIndex..<(insertedIndex + new.count - old.count))
        case .rotatedPages(let pages):
            for (page, rotation) in pages { page.rotation = rotation + 90 }
        case .addedAnnotations(let items):
            for (pIdx, ann) in items {
                session.page(at: pIdx)?.addAnnotation(ann)
            }
        case .removedAnnotation(let pIdx, let ann):
            if let page = session.page(at: pIdx),
               let i = page.annotations.firstIndex(where: { $0 === ann })
            {
                page.removeAnnotation(page.annotations[i])
            }
        case .removedPage(let idx, _):
            try? session.remove(pageIndex: idx)
        case .insertedPage(let idx):
            DocumentProcessor.insertBlankPage(in: session, at: idx)
        case .rotatedPage(let idx, let page, let delta):
            if session.page(at: idx) === page {
                page.rotation += delta
            }
        case .exchangedPages(let a, let b):
            DocumentProcessor.exchange(session, a, b)
        case .burnedPages(let originals):
            // Redo đốt = render lại các trang đó.
            _ = RedactionService.rasterizePages(
                in: session,
                indices: Set(originals.map(\.0))
            )
        case .croppedPage:
            break // Không redo cắt (cần khung người dùng mới).
        case .modifiedAnnotation(let pIdx, let idx, _, _, _, _, let newColor, let newFont, let newText, let newRect):
            if let page = session.page(at: pIdx),
               page.annotations.indices.contains(idx)
            {
                let ann = page.annotations[idx]
                if let newColor { ann.color = newColor }
                if let newFont { ann.fontColor = newFont }
                ann.contents = newText
                ann.bounds = newRect
            }
        case .mergedPages:
            break // Không redo gộp file.
        }
    }

    func open(url: URL) {
        _ = finishInlineEditing?()
        cancelObjectEdit()
        // Hủy task nền của tài liệu cũ trước khi mở mới.
        cancelOCR()
        cancelWork()
        cancelSearch()
        autosaveTask?.cancel()
        let start = Date()
        do {
            try session.open(url: url)
            if session.isWorkingCopy { for index in 0..<session.pageCount { _ = session.page(at: index) } }
            errorMessage = nil; annotateNotice = nil; saveNotice = nil
            objectSelection = []; objectPointerGesture = false; cropQuad = []
            searchSelections = []; visibleSearchSelection = nil; searchHitIndex = 0
            textSelection = nil; hasTextSelection = false
            currentPageIndex = 0
            searchHits = []
            ocrTextByPage = [:]
            pendingImageData = nil; searchableLines = [:]; searchableDocument = nil; searchableRevision = nil; proError = nil; proNotice = nil
            compressionPreviewDocument = nil; showCompressionPreview = false
            undoStack.removeAll()
            redoStack.removeAll()
            redactionCache = nil; formCache = nil; outlineCache = nil; formSnapshots = []
            passwordInput = ""
            passwordNeeded = session.isLocked
            isDirty = false
            placeTool = nil
            interaction = .text
            selectedAnnotation = nil
            selectedPageIndices = []
            refreshAnnotations()
            if session.isWorkingCopy {
                refreshOutline(); refreshFormFields()
                redactedPages = RedactionService.coveredPages(in: session)
            }
            MoLog.perf.info("mo \(url.lastPathComponent, privacy: .public): \(self.session.pageCount) trang trong \(String(format: "%.2f", Date().timeIntervalSince(start)))s")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func goToPage(_ index: Int) {
        guard index >= 0, index < pageCount else { return }
        if index != currentPageIndex, UserDefaults.standard.object(forKey: "rememberAnnotationTool") as? Bool == false {
            interaction = .text; pendingSignatureID = nil
        }
        currentPageIndex = index
        refreshAnnotations()
    }

    func rotateCurrentPageRight() {
        guard canEdit, finishRealtimeEditing() else { return }
        let idx = currentPageIndex
        guard let page = session.page(at: idx) else { return }
        do {
            try session.rotate(pageIndex: idx)
            pushUndo(.rotatedPage(index: idx, page: page, delta: 90))
            docChanged()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteCurrentPage() {
        guard canEdit, finishRealtimeEditing() else { return }
        guard pageCount > 1 else { annotateNotice = L("PDF cần giữ ít nhất một trang."); return }
        let idx = currentPageIndex
        guard let page = session.page(at: idx) else { return }
        do {
            try session.remove(pageIndex: idx)
            pushUndo(.removedPage(index: idx, page: page))
            docChanged()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Tìm kiếm

    /// Vietnamese text is often typed without marks; đ/Đ has no Unicode
    /// decomposition, so it is mapped to d/D explicitly (length-preserving).
    var searchIgnoresDiacritics = UserDefaults.standard.bool(forKey: "searchIgnoresDiacritics") {
        didSet { UserDefaults.standard.set(searchIgnoresDiacritics, forKey: "searchIgnoresDiacritics") }
    }
    var searchRunning = false
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// Larger documents are searched in slices that yield to the run loop.
    static let incrementalSearchPages = 150

    @ObservationIgnored private var searchedQuery: (text: String, ignoresDiacritics: Bool)?
    /// The result list shown in the sidebar, when it belongs to the current
    /// query and is complete; otherwise nil (callers fall back to PDFKit).
    func displayedSearchSelections() -> [PDFSelection]? {
        guard !searchRunning, !searchSelections.isEmpty, let searchedQuery, searchedQuery.text == searchText,
              searchedQuery.ignoresDiacritics == searchIgnoresDiacritics, currentPageIdentities() == searchPageIdentities else { return nil }
        return searchSelections
    }

    func cancelSearch() { searchTask?.cancel(); searchTask = nil; searchRunning = false }

    func search() {
        cancelSearch()
        guard let doc = session.document, !searchText.isEmpty else {
            searchHits = []
            searchSelections = []
            visibleSearchSelection = nil
            return
        }
        let matcher = PDFTextMatcher(query: searchText, ignoreDiacritics: searchIgnoresDiacritics)
        searchedQuery = (searchText, searchIgnoresDiacritics)
        searchPageIdentities = currentPageIdentities()
        searchSelections = []; searchHits = []; searchHitIndex = 0; visibleSearchSelection = nil
        sidebarTab = .search
        if doc.pageCount <= Self.incrementalSearchPages {
            var selections: [PDFSelection] = [], hits: [PDFSearchHit] = []
            for index in 0..<doc.pageCount { matcher.collect(doc, pageIndex: index, selections: &selections, hits: &hits) }
            searchSelections = selections; searchHits = hits
            if !searchHits.isEmpty { goToSearchHit(0) }
            return
        }
        searchRunning = true
        searchTask = Task { @MainActor [weak self] in
            var index = 0
            while index < doc.pageCount {
                guard let self, !Task.isCancelled, self.session.document === doc else { return }
                var selections: [PDFSelection] = [], hits: [PDFSearchHit] = []
                let slice = ProcessInfo.processInfo.systemUptime
                // About 10 ms of extraction per slice keeps typing and scrolling responsive.
                while index < doc.pageCount, ProcessInfo.processInfo.systemUptime - slice < 0.010 {
                    matcher.collect(doc, pageIndex: index, offset: self.searchSelections.count + selections.count, selections: &selections, hits: &hits)
                    index += 1
                }
                let wasEmpty = self.searchHits.isEmpty
                self.searchSelections += selections; self.searchHits += hits
                if wasEmpty, !self.searchHits.isEmpty { self.goToSearchHit(0) }
                do { try await Task.sleep(for: .milliseconds(1)) } catch { return }
            }
            self?.searchRunning = false; self?.searchTask = nil
        }
    }

    func goToSearchHit(_ index: Int) {
        guard searchHits.indices.contains(index) else { return }
        searchHitIndex = index
        let hit = searchHits[index]
        goToPage(hit.pageIndex)
        if searchSelections.indices.contains(hit.matchIndex) { visibleSearchSelection = searchSelections[hit.matchIndex] }
    }

    func stepSearchHit(_ delta: Int) {
        guard !searchHits.isEmpty else { return }
        goToSearchHit((searchHitIndex + delta + searchHits.count) % searchHits.count)
    }

    func updateTextSelection(_ selection: PDFSelection?) {
        textSelection = selection
        hasTextSelection = !(selection?.string?.isEmpty ?? true)
    }

    func highlightSelection() {
        guard canEdit, let selection = textSelection, let doc = session.document else { return }
        var created: [(Int, PDFAnnotation)] = []
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let bounds = line.bounds(for: page)
                guard !bounds.isEmpty, !bounds.isNull else { continue }
                let annotation = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
                annotation.color = NSColor(annotationColor)
                page.addAnnotation(annotation)
                created.append((doc.index(for: page), annotation))
            }
        }
        guard !created.isEmpty else { return }
        pushUndo(.addedAnnotations(created))
        docChanged()
        annotateNotice = L("Đã đánh dấu đoạn chữ đã chọn.")
    }

    func exportFlattened() {
        guard canStartReadWork, finishRealtimeEditing(), let doc = session.document else { return }
        do {
            let options: [PDFDocumentWriteOption: Any] = flattenAnnotations ? [.burnInAnnotationsOption: true] : [:]
            let data = try FormPDFWriter.outputData(doc, options: options)
            presentDataExport(data, type: .pdf, name: (session.url?.deletingPathExtension().lastPathComponent ?? "tai-lieu") + "-ban-xuat.pdf", operation: flattenAnnotations ? L("Xuất PDF gộp chú thích") : L("Xuất PDF"))
        } catch { errorMessage = error.localizedDescription }
    }

    // MARK: - Bảo mật: mã hóa + tối ưu

    /// Gộp chú thích vào nội dung trang khi xuất (không xóa được nữa).
    var flattenAnnotations = false
    var encryptUserPassword = ""
    var encryptOwnerPassword = ""

    func exportEncrypted() {
        guard canStartReadWork, finishRealtimeEditing(), let doc = session.document else { return }
        guard !encryptUserPassword.isEmpty else { errorMessage = L("Nhập mật khẩu mở file trước."); return }
        do {
            let owner = encryptOwnerPassword.isEmpty ? encryptUserPassword : encryptOwnerPassword
            let data = try FormPDFWriter.outputData(doc, options: [.userPasswordOption: encryptUserPassword, .ownerPasswordOption: owner])
            presentDataExport(data, type: .pdf, name: "tai-lieu-ma-hoa.pdf", operation: L("Xuất PDF có mật khẩu"))
        } catch { errorMessage = error.localizedDescription }
    }

    func exportOptimized() {
        guard canStartReadWork, finishRealtimeEditing(), let doc = session.document else { return }
        do {
            let data = try FormPDFWriter.outputData(doc, options: [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true])
            presentDataExport(data, type: .pdf, name: "tai-lieu-toi-uu.pdf", operation: L("Xuất PDF tối ưu ảnh"))
        } catch { errorMessage = error.localizedDescription }
    }

    // MARK: - Che đen (redaction)

    /// Các trang đang có ô che (để đốt). Xóa khi mở file mới.
    @ObservationIgnored private var redactionCache: (ReadCacheKey, Set<Int>)?
    private var redactionCacheVersion = 0
    var redactedPages: Set<Int> {
        get {
            _ = redactionCacheVersion
            let key = readCacheKey
            if redactionCache?.0 != key { redactionCache = (key, RedactionService.coveredPages(in: session)) }
            return redactionCache?.1 ?? []
        }
        set { redactionCache = (readCacheKey, newValue); redactionCacheVersion += 1 }
    }

    func redactSearchResults() {
        guard canEdit, finishRealtimeEditing() else { return }
        let created = RedactionService.coverAll(in: session, text: searchText, selections: displayedSearchSelections())
        if created.isEmpty {
            annotateNotice = L("Không tìm thấy gì để che.")
            return
        }
        pushUndo(.addedAnnotations(created))
        redactedPages.formUnion(created.map(\.0))
        annotateNotice = L("Đã che %@ vị trí." , String(describing: created.count))
        docChanged()
    }

    /// Đốt các trang đã che thành ảnh (chữ bên dưới mất hẳn). Undo được tới khi lưu.
    func burnRedactedPages() {
        guard canEdit, finishRealtimeEditing() else { return }
        let targets = redactedPages.filter { $0 >= 0 && $0 < pageCount }
        guard !targets.isEmpty else {
            annotateNotice = L("Chưa có trang nào được che.")
            return
        }
        let originals = RedactionService.rasterizePages(in: session, indices: Set(targets))
        guard !originals.isEmpty else {
            annotateNotice = L("Đốt thất bại.")
            return
        }
        pushUndo(.burnedPages(originals))
        redactedPages.removeAll()
        annotateNotice = L("Đã đốt %@ trang (undo được)." , String(describing: originals.count))
        docChanged()
    }

    func exportRedactedCopy() {
        guard canStartReadWork, finishRealtimeEditing(), let doc = session.document, !redactedPages.isEmpty else { return }
        cancelWork(); let generation = workGeneration, targets = redactedPages, revision = session.revision
        exportRunning = true; exportProgress = 0
        workTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let data = try await RedactionService.shareCopy(doc, covered: targets) { self.exportProgress = $0 }
                try Task.checkCancellation()
                guard generation == self.workGeneration, self.session.document === doc, self.session.revision == revision else { throw PageOperationError.documentChanged }
                self.exportRunning = false
                self.presentDataExport(data, type: .pdf, name: "tai-lieu-da-che.pdf", operation: L("Xuất bản chia sẻ đã che · chỉ hình ảnh"))
            } catch {
                guard generation == self.workGeneration else { return }
                self.errorMessage = error is CancellationError ? L("Đã hủy; chưa xuất bản đã che.") : error.localizedDescription
            }
            guard generation == self.workGeneration else { return }
            self.exportRunning = false; self.workTask = nil
        }
    }

    // MARK: - Cắt phối cảnh

    var cropMode: Bool {
        get { if case .crop = interaction { true } else { false } }
        set { if newValue { interaction = .crop } else if case .crop = interaction { interaction = .text } }
    }
    /// Khung 4 góc (tọa độ trang): TL, TR, BR, BL.
    var cropQuad: [NSPoint] = []

    func startCrop() {
        guard session.page(at: currentPageIndex) != nil else { return }
        showPageEditorSheet = false
        setDrawMode(false)
        setSelectMode(false)
        placeTool = nil
        cropMode = true
        cropQuad = []
    }

    func cancelCrop() {
        cropMode = false
        cropQuad = []
    }

    func applyCrop() {
        guard canEdit, finishRealtimeEditing() else { return }
        guard let page = session.page(at: currentPageIndex) else { return }
        let bounds = page.bounds(for: .cropBox)
        var quad = cropQuad.count == 4 ? cropQuad : CropService.defaultQuad(page:page)
        // Kẹp vào trong trang.
        quad = quad.map { p in
            NSPoint(
                x: min(max(p.x, bounds.minX), bounds.maxX),
                y: min(max(p.y, bounds.minY), bounds.maxY)
            )
        }
        guard let cropped = CropService.cropPage(page, quad: quad),
              let doc = session.document
        else {
            errorMessage = L("Cắt thất bại.")
            return
        }
        doc.removePage(at: currentPageIndex)
        doc.insert(cropped, at: currentPageIndex)
        pushUndo(.croppedPage(index: currentPageIndex, page: page))
        cropMode = false
        cropQuad = []
        annotateNotice = L("Đã cắt phối cảnh trang %@ (undo được)." , String(describing: currentPageIndex + 1))
        docChanged()
    }

    // MARK: - Tự động lưu

    var autosaveEnabled = UserDefaults.standard.bool(forKey: "autosave") {
        didSet {
            if autosaveEnabled { scheduleAutosave() } else { cancelAutosave() }
        }
    }
    private var autosaveTask: Task<Void, Never>?
    private var autosaveGen = 0
    /// Main-thread duration of the last save. Large files autosave less often,
    /// so a pause in editing is not repeatedly interrupted by a long write.
    @ObservationIgnored var lastSaveSeconds: Double = 0
    /// Main-actor part of the last autosave (serialization only).
    @ObservationIgnored var lastSaveMainSeconds: Double = 0
    @ObservationIgnored var editGeneration = 0
    @ObservationIgnored var backgroundSave: Task<Void, Never>?
    @ObservationIgnored var pendingSaveCompletions: [@MainActor (Bool) -> Void] = []
    var autosaveDelay: Duration { .milliseconds(Int(min(30, max(1.5, lastSaveSeconds * 8)) * 1000)) }

    func cancelAutosave() { autosaveTask?.cancel(); autosaveTask = nil }

    /// Hẹn lưu đè sau 1.5s im ắng. Gọi trong docChanged().
    func resumeAutosave() { scheduleAutosave() }

    private func scheduleAutosave() {
        guard canEdit, objectEditBefore == nil, autosaveEnabled else { return }
        autosaveGen += 1
        let gen = autosaveGen
        autosaveTask?.cancel()
        let delay = autosaveDelay
        autosaveTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, gen == autosaveGen else { return }
            saveQuietly()
        }
    }

    /// Autosave: only validation and PDFKit serialization use the main actor;
    /// the atomic write and SHA-256 run in the background. Edits made while
    /// writing keep the document dirty and schedule another autosave.
    private func saveQuietly() {
        guard canEdit, autosaveEnabled, !saveInProgress, backgroundSave == nil, !session.isLocked,
              objectEditBefore == nil, !objectPointerGesture, isDirty, let url = session.url else { return }
        let started = ProcessInfo.processInfo.systemUptime, generation = editGeneration
        let data: Data
        do { data = try session.prepareSave(to: url) }
        catch { autosaveFailed(); return }
        lastSaveMainSeconds = ProcessInfo.processInfo.systemUptime - started
        saveInProgress = true
        // Strong capture: a tab closed during the write still records the
        // saved hash, so the working copy reopens as editable.
        backgroundSave = Task { @MainActor in
            let result = await Task.detached(priority: .utility) { Result { try FileIntegrity.writeAndHash(data, to: url) } }.value
            self.saveInProgress = false; self.backgroundSave = nil
            self.lastSaveSeconds = ProcessInfo.processInfo.systemUptime - started
            switch result {
            case .success(let hash):
                if self.session.url == url { self.session.completeSave(to: url, hash: hash) }
                if self.editGeneration == generation { self.isDirty = false; self.saveNotice = self.session.safetyNotice ?? L("Đã lưu bản làm việc") }
                else { self.scheduleAutosave() }
            case .failure: self.autosaveFailed()
            }
            let waiting = self.pendingSaveCompletions; self.pendingSaveCompletions = []
            guard !waiting.isEmpty else { return }
            if self.isDirty { self.save { ok in waiting.forEach { $0(ok) } } }
            else { let ok: Bool = if case .success = result { true } else { false }; waiting.forEach { $0(ok) } }
        }
    }
    private func autosaveFailed() {
        // Giữ bẩn để user bấm Lưu tay (panel fallback).
        annotateNotice = L("Không tự lưu được — bấm Lưu (⌘S).")
        saveNotice = L("Không tự lưu được — bấm Lưu")
    }

    // MARK: - Watermark

    var watermarkText = L("BẢN NHÁP")
    var watermarkOpacity = 0.25
    var watermarkFontSize: Double = 48
    var watermarkPosition = SignaturePosition.center
    var watermarkAllPages = false

    func applyWatermark() {
        guard canEdit, finishRealtimeEditing() else { return }
        let text = watermarkText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            annotateNotice = L("Nhập chữ watermark trước.")
            return
        }
        let pages = watermarkAllPages ? Array(0..<pageCount) : [currentPageIndex]
        var created: [(Int, PDFAnnotation)] = []
        for p in pages {
            guard let page = session.page(at: p) else { continue }
            let bounds = page.bounds(for: .cropBox)
            let rect = watermarkPosition.rect(
                pageBounds: bounds,
                size: CGSize(width: bounds.width * 0.6, height: watermarkFontSize * 1.5)
            )
            if let ann = AnnotationService.addWatermark(
                in: session, pageIndex: p, text: text,
                color: NSColor.black.withAlphaComponent(watermarkOpacity),
                fontSize: watermarkFontSize, rect: rect
            ) {
                created.append((p, ann))
            }
        }
        if created.isEmpty {
            annotateNotice = L("Đóng watermark thất bại.")
            return
        }
        pushUndo(.addedAnnotations(created))
        annotateNotice = L("Đã đóng watermark %@ trang." , String(describing: created.count))
        docChanged()
    }

    func requestPrint() {
        NotificationCenter.default.post(
            name: .printCurrentDocument,
            object: nil,
            userInfo: ["sid": session.instanceID.uuidString]
        )
    }

    // MARK: - Annotate

    func runAnnotateAction() {
        let color = NSColor(annotationColor)
        let created: [(Int, PDFAnnotation)]
        switch annotationTool {
        case .highlight:
            // Highlighting marks selected text (see highlightSelection).
            highlightSelection()
            return
        case .note:
            created = AnnotationService.addNote(
                in: session, pageIndex: currentPageIndex, text: annotationText
            ).map { [(currentPageIndex, $0)] } ?? []
        case .text:
            created = AnnotationService.addFreeText(
                in: session, pageIndex: currentPageIndex, text: annotationText, color: color
            ).map { [(currentPageIndex, $0)] } ?? []
        case .ink:
            created = AnnotationService.addInk(
                in: session, pageIndex: currentPageIndex, color: color
            ).map { [(currentPageIndex, $0)] } ?? []
        case .rectangle, .ellipse:
            created = AnnotationService.addShape(
                in: session, pageIndex: currentPageIndex, kind: annotationTool, color: color
            ).map { [(currentPageIndex, $0)] } ?? []
        case .signature:
            created = AnnotationService.addSignature(
                in: session, pageIndex: currentPageIndex, name: signatureName
            ).map { [(currentPageIndex, $0)] } ?? []
        case .image: showImagePicker = true; return
        case .redact:
            redactSearchResults()
            return
        }
        if created.isEmpty {
            annotateNotice = L("Thêm thất bại.")
            return
        }
        pushUndo(.addedAnnotations(created))
        annotateNotice = L("Đã thêm %@ vào trang %@." , String(describing: annotationTool.title), String(describing: currentPageIndex + 1))
        docChanged()
    }

    func refreshAnnotations() {
        pageAnnotations = AnnotationService.list(pageIndex: currentPageIndex, in: session)
    }

    func removeAnnotation(id: Int) {
        guard canEdit else { return }
        guard let page = session.page(at: currentPageIndex),
              page.annotations.indices.contains(id)
        else { return }
        let ann = page.annotations[id]
        AnnotationService.remove(at: id, pageIndex: currentPageIndex, in: session)
        pushUndo(.removedAnnotation(pageIndex: currentPageIndex, annotation: ann))
        docChanged()
    }

    // MARK: - Page edit

    func moveCurrentPageUp() {
        guard canEdit, finishRealtimeEditing() else { return }
        let a = currentPageIndex, b = a - 1
        guard b >= 0 else { return }
        DocumentProcessor.exchange(session, a, b)
        pushUndo(.exchangedPages(a: a, b: b))
        currentPageIndex = b
        docChanged()
    }

    var actionPageIndices: [Int] {
        let indices = selectedPageIndices.filter { $0 >= 0 && $0 < pageCount }.sorted()
        return indices.isEmpty && pageCount > 0 ? [currentPageIndex] : indices
    }

    func selectPage(_ index: Int, modifiers: NSEvent.ModifierFlags = []) {
        guard index >= 0 && index < pageCount else { return }
        if modifiers.contains(.shift) {
            selectedPageIndices.formUnion(min(currentPageIndex, index)...max(currentPageIndex, index))
        } else if modifiers.contains(.command) {
            if selectedPageIndices.contains(index) { selectedPageIndices.remove(index) }
            else { selectedPageIndices.insert(index) }
        } else { selectedPageIndices = [index] }
        goToPage(index)
    }

    func pagesInOrder() -> [PDFPage] { (0..<pageCount).compactMap { session.page(at: $0) } }

    func restorePages(_ pages: [PDFPage]) {
        guard let doc = session.document else { return }
        while doc.pageCount > 0 { doc.removePage(at: 0) }
        for (index, page) in pages.enumerated() { doc.insert(page, at: index) }
        selectedAnnotation = nil
    }

    func movePages(_ indices: Set<Int>, before target: Int) {
        guard canEdit, finishRealtimeEditing() else { return }
        let old = pagesInOrder()
        let valid = indices.filter { old.indices.contains($0) }.sorted()
        guard !valid.isEmpty, target >= 0, target <= old.count else { return }
        let moving = valid.map { old[$0] }
        var new = old.enumerated().filter { !indices.contains($0.offset) }.map(\.element)
        let position = target - valid.filter { $0 < target }.count
        new.insert(contentsOf: moving, at: min(max(position, 0), new.count))
        guard zip(old, new).contains(where: { $0 !== $1 }) else { return }
        restorePages(new)
        pushUndo(.pageOrder(old: old, new: new))
        selectedPageIndices = Set(new.indices.filter { index in moving.contains(where: { $0 === new[index] }) })
        currentPageIndex = selectedPageIndices.min() ?? 0
        docChanged()
    }

    func rotateSelectedPages() {
        guard canEdit, finishRealtimeEditing() else { return }
        let pages = actionPageIndices.compactMap { index -> (PDFPage, Int)? in
            guard let page = session.page(at: index) else { return nil }
            return (page, page.rotation)
        }
        guard !pages.isEmpty else { return }
        for (page, rotation) in pages { page.rotation = rotation + 90 }
        pushUndo(.rotatedPages(pages))
        docChanged()
    }

    func deleteSelectedPages() {
        guard canEdit, finishRealtimeEditing() else { return }
        let old = pagesInOrder()
        let indices = Set(actionPageIndices)
        let new = old.enumerated().filter { !indices.contains($0.offset) }.map(\.element)
        guard !new.isEmpty else { annotateNotice = L("PDF cần giữ ít nhất một trang. Bỏ chọn một trang rồi thử lại."); return }
        guard old.count != new.count else { return }
        restorePages(new)
        pushUndo(.pageOrder(old: old, new: new))
        selectedPageIndices = []
        docChanged()
    }

    func extractSelectedPages() {
        guard canStartReadWork, finishRealtimeEditing(), let doc = session.document else { return }
        do {
            let indices = actionPageIndices
            let result = try PageOperations.copyPages(doc, indices: indices)
            presentDataExport(try FormPDFWriter.outputData(result), type: .pdf, name: "trang-da-chon.pdf", operation: L("Trích trang ") + indices.map { String($0 + 1) }.joined(separator: ","))
        } catch { errorMessage = error.localizedDescription }
    }

    func moveCurrentPageDown() {
        guard canEdit, finishRealtimeEditing() else { return }
        let a = currentPageIndex, b = a + 1
        guard b < pageCount else { return }
        DocumentProcessor.exchange(session, a, b)
        pushUndo(.exchangedPages(a: a, b: b))
        currentPageIndex = b
        docChanged()
    }

    func insertBlankAfterCurrent() {
        guard canEdit, finishRealtimeEditing() else { return }
        let idx = currentPageIndex + 1
        DocumentProcessor.insertBlankPage(in: session, at: idx)
        pushUndo(.insertedPage(index: idx))
        currentPageIndex = min(idx, max(pageCount - 1, 0))
        docChanged()
    }

    func mergePDFs(urls: [URL]) {
        guard canEdit, finishRealtimeEditing() else { return }
        do {
            let previousCount = pageCount
            let added = try DocumentProcessor.merge(urls: urls, into: session)
            if added > 0 {
                // Undo gộp = xóa đoạn đã gộp (best-effort), không redo.
                pushUndo(.mergedPages(previousCount: previousCount))
            }
            annotateNotice = L("Đã gộp thêm %@ trang." , String(describing: added))
            docChanged()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// from/to theo số trang 1-based mà user nhìn thấy (inclusive).
    func extractPages(from: Int, to: Int) {
        guard canStartReadWork, finishRealtimeEditing(), from >= 1, to >= from, to <= pageCount else { errorMessage = PDFError.pageOutOfRange.localizedDescription; return }
        do {
            let result = try DocumentProcessor.extract(session, range: (from - 1)..<to)
            presentDataExport(try FormPDFWriter.outputData(result), type: .pdf, name: "trich-trang-\(from)-\(to).pdf", operation: L("Trích trang %@-%@" , String(describing: from), String(describing: to)))
        } catch { errorMessage = error.localizedDescription }
    }

    // MARK: - Nén / xuất (async, có progress + hủy)

    var canStartPageOperation: Bool { canEdit && !exportRunning && !compressRunning }

    func presentInsertPages(_ source: PageInsertionSource) {
        guard canStartPageOperation, finishRealtimeEditing() else { return }
        pageInsertionSource = source
        pageOperationError = nil
        showPageInsertionSheet = true
    }

    func insertPages(source: PageInsertionSource, pdfURL: URL?, range: String = "", password: String = "",
                     imageURLs: [URL] = [], layout: ImagePDFLayout = .a4Portrait, margin: CGFloat = 24, at index: Int) {
        guard canStartPageOperation, finishRealtimeEditing(), let document = session.document,
              (0...pageCount).contains(index) else { return }
        let revision = session.revision
        pageOperationError = nil
        cancelWork()
        let generation = workGeneration
        exportRunning = true; exportProgress = 0
        workTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let pages: [PDFPage]
                if source == .pdf {
                    guard let pdfURL else { throw PDFError.fileNotFound }
                    pages = try await PageOperations.pdfPages(url: pdfURL, range: range, password: password) {
                        if self.workGeneration == generation { self.exportProgress = $0 }
                    }
                } else {
                    pages = try await PageOperations.imagePages(urls: imageURLs, layout: layout, margin: margin) {
                        if self.workGeneration == generation { self.exportProgress = $0 }
                    }
                }
                try Task.checkCancellation()
                guard self.workGeneration == generation, self.session.document === document,
                      self.session.revision == revision else { throw PageOperationError.documentChanged }
                guard !pages.isEmpty else { throw PDFError.emptyDocument }
                let old = self.pagesInOrder(), previousIndex = self.currentPageIndex
                self.selectObjects([]); self.interaction = .text
                for (offset, page) in pages.enumerated() { document.insert(page, at: index + offset) }
                self.pushUndo(.insertedPages(old: old, new: self.pagesInOrder(), previousIndex: previousIndex,
                    insertedIndex: index, label: source == .pdf ? L("Chèn trang từ PDF") : L("Thêm ảnh thành trang PDF")))
                self.currentPageIndex = index
                self.selectedPageIndices = Set(index..<(index + pages.count))
                self.docChanged()
                self.annotateNotice = L("Đã chèn %@ trang từ %@. Có thể hoàn tác hoặc làm lại." , String(describing: pages.count), String(describing: source == .pdf ? "PDF" : L("ảnh")))
                self.exportRunning = false; self.workTask = nil
                self.showPageInsertionSheet = false
            } catch is CancellationError {
                guard self.workGeneration == generation else { return }
                self.annotateNotice = L("Đã hủy chèn trang.")
                self.exportRunning = false; self.workTask = nil
            } catch {
                guard self.workGeneration == generation else { return }
                self.pageOperationError = error.localizedDescription
                self.exportRunning = false; self.workTask = nil
            }
        }
    }

    func splitPDF(groups: [[Int]], into folder: URL, revealInFinder: Bool = true) {
        guard canStartReadWork, finishRealtimeEditing(), let document = session.document else { return }
        let revision = session.revision
        guard (try? session.outputContext()) != nil else { return }
        pageOperationError = nil
        let basename = session.url?.deletingPathExtension().lastPathComponent ?? "tai-lieu"
        cancelWork()
        let generation = workGeneration
        exportRunning = true; exportProgress = 0
        workTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                guard self.workGeneration == generation, self.session.document === document,
                      self.session.revision == revision else { throw PageOperationError.documentChanged }
                let result = try await PageOperations.exportSplit(document: document, groups: groups,
                    folder: folder, basename: basename) {
                        if self.workGeneration == generation { self.exportProgress = $0 }
                    }
                guard self.workGeneration == generation, self.session.document === document else { return }
                self.annotateNotice = L("Đã tách thành %@ PDF trong %@." , String(describing: groups.count), String(describing: result.lastPathComponent))
                self.exportRunning = false; self.workTask = nil
                self.showSplitPDFSheet = false
                if revealInFinder { NSWorkspace.shared.activateFileViewerSelecting([result]) }
            } catch is CancellationError {
                guard self.workGeneration == generation else { return }
                self.annotateNotice = L("Đã hủy tách PDF.")
                self.exportRunning = false; self.workTask = nil
            } catch {
                guard self.workGeneration == generation else { return }
                self.pageOperationError = error.localizedDescription
                self.exportRunning = false; self.workTask = nil
            }
        }
    }

    var compressRunning = false
    var compressProgress: Double = 0
    var exportRunning = false
    var exportProgress: Double = 0
    var workTask: Task<Void, Never>?
    var workGeneration = 0

    func cancelWork() {
        workGeneration += 1
        workTask?.cancel()
        workTask = nil
        compressRunning = false
        exportRunning = false
    }

    enum ImageScope: String, CaseIterable, Identifiable, Sendable {
        case current
        case all
        case range

        var id: String { rawValue }
        var title: String {
            switch self {
            case .current: return L("Trang này")
            case .all: return L("Tất cả")
            case .range: return L("Khoảng")
            }
        }
    }

    /// Xuất ảnh tùy chọn (dùng cho sheet Xuất). scale 0.5–3x trên nền 1000px.
    func exportImagesCustom(
        scope: ImageScope,
        from: Int,
        to: Int,
        format: DocumentProcessor.ImageFormat,
        scale: Double
    ) {
        guard canStartReadWork, finishRealtimeEditing(), scale.isFinite, scale > 0,
              let document=session.document else { return }
        cancelWork()
        let generation=workGeneration, page=currentPageIndex
        guard (try? session.outputContext()) != nil else { return }
        let range: Range<Int>? = switch scope {
        case .current: page..<(page + 1)
        case .all: nil
        case .range: (max(1,min(from,to))-1)..<max(1,max(from,to))
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("Xuất vào đây")
        panel.begin { [self] response in
            guard response == .OK, let folder = panel.url,
                  generation == workGeneration, session.document === document else { return }
            exportRunning = true
            exportProgress = 0
            workTask = Task {
                do {
                    let n = try await DocumentProcessor.exportAllPages(
                        self.session, format: format,
                        maxDimension: 1000 * scale, to: folder,
                        range: range,
                        onProgress: { p in if generation == self.workGeneration { self.exportProgress = p } }
                    )
                    guard !Task.isCancelled, generation == workGeneration else { return }
                    annotateNotice = L("Đã xuất %@ ảnh vào %@." , String(describing: n), String(describing: folder.lastPathComponent))
                    revealInFinder([folder])
                } catch is CancellationError {
                    guard generation == workGeneration else { return }
                    annotateNotice = L("Đã hủy xuất ảnh.")
                } catch {
                    guard generation == workGeneration else { return }
                    errorMessage = error.localizedDescription
                }
                exportRunning = false
                workTask = nil
            }
        }
    }

    private func revealInFinder(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func compressAndSave(quality: CompressQuality) {
        guard canStartReadWork, finishRealtimeEditing(), let document=session.document else { return }
        cancelWork()
        let generation=workGeneration
        compressRunning = true
        compressProgress = 0
        workTask = Task {
            let start = Date()
            do {
                let newDoc = try await DocumentProcessor.compressedDocument(
                    document, quality: quality,
                    onProgress: { p in if generation == self.workGeneration { self.compressProgress = p } }
                )
                guard !Task.isCancelled, generation == workGeneration, session.document === document else { return }
                // Source size from disk; the preview is serialized once.
                let oldSize = (try? self.session.url?.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 } ?? (self.session.document?.dataRepresentation()?.count ?? 0)
                let newSize = newDoc.dataRepresentation()?.count ?? 0
                MoLog.perf.info("nen \(self.session.pageCount) trang trong \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
                lastCompressInfo = L("Trước: %@ → Sau: %@. " , String(describing: formatBytes(oldSize)), String(describing: formatBytes(newSize))) +
                    (newSize < oldSize ? L("Nhỏ hơn, nên lưu.") : L("Không nhỏ hơn (PDF text thuần thường không nén được kiểu này)."))
                compressionPreviewDocument = newDoc
                showCompressionPreview = true
            } catch is CancellationError {
                guard generation == workGeneration else { return }
                annotateNotice = L("Đã hủy nén.")
            } catch {
                guard generation == workGeneration else { return }
                errorMessage = error.localizedDescription
            }
            compressRunning = false
            workTask = nil
        }
    }

    func exportCurrentPageAsImage() {
        guard canStartReadWork, finishRealtimeEditing(), let page = session.page(at: currentPageIndex) else { return }
        let image = DocumentProcessor.thumbnail(page, maxDimension: 2000, allowUpscale: true)
        guard let data = DocumentProcessor.pngData(for: image) else { return }
        presentDataExport(data, type: .png, name: "trang-\(currentPageIndex + 1).png", operation: L("Xuất ảnh trang %@" , String(describing: currentPageIndex + 1)))
    }

    // MARK: - OCR

    func recognizeCurrentPage() {
        recognizePages([currentPageIndex])
    }

    func recognizeAllPages() {
        recognizePages(Array(0..<pageCount))
    }

    func cancelOCR() {
        ocrGeneration += 1
        ocrTask?.cancel()
        ocrTask = nil
        ocrRunning = false
    }

    private func recognizePages(_ pages: [Int]) {
        cancelOCR()
        guard let document=session.document, !document.isLocked, !pages.isEmpty, finishRealtimeEditing() else { return }
        let generation=ocrGeneration, languages=ocrLanguage.recognitionLanguages
        ocrRunning = true
        ocrProgress = 0
        ocrTask = Task { [pages] in
            var done = 0
            for p in pages {
                guard !Task.isCancelled, generation == ocrGeneration, session.document === document else { return }
                guard let page = session.page(at: p), let image = try? SearchableOCRService.renderImage(page) else {
                    done += 1
                    continue
                }
                do {
                    let text = try await OCRService.shared.recognize(image: OCRImage(image: image), languages: languages)
                    guard !Task.isCancelled, generation == ocrGeneration, session.document === document else { return }
                    ocrTextByPage[p] = text
                } catch {
                    guard !Task.isCancelled, generation == ocrGeneration, session.document === document else { return }
                    ocrTextByPage[p] = ""
                    errorMessage = error.localizedDescription
                }
                done += 1
                ocrProgress = Double(done) / Double(max(pages.count, 1))
            }
            ocrRunning = false
            ocrTask = nil
        }
    }


    private func formatBytes(_ n: Int) -> String {
        if n < 1024 { return "\(n) B" }
        if n < 1024 * 1024 { return String(format: "%.1f KB", Double(n) / 1024) }
        return String(format: "%.1f MB", Double(n) / (1024 * 1024))
    }
}

/// Thao tác sửa tài liệu, giữ đủ thông tin để hoàn tác/làm lại.
/// Chỉ sống trong @MainActor (giữ PDFAnnotation/PDFPage không Sendable).
enum EditAction {
    case document(label: String, old: PDFDocument, new: PDFDocument)
    case formValues(before:[FormValueSnapshot],after:[FormValueSnapshot])
    case objectEdit(label: String, before: [ObjectPageSnapshot], after: [ObjectPageSnapshot])
    case replacedPages(label: String, old: [PDFPage], new: [PDFPage])
    case pageOrder(old: [PDFPage], new: [PDFPage])
    case insertedPages(old: [PDFPage], new: [PDFPage], previousIndex: Int, insertedIndex: Int, label: String)
    case rotatedPages([(PDFPage, Int)])
    case addedAnnotations([(Int, PDFAnnotation)])
    case removedAnnotation(pageIndex: Int, annotation: PDFAnnotation)
    case removedPage(index: Int, page: PDFPage)
    case insertedPage(index: Int)
    case rotatedPage(index: Int, page: PDFPage, delta: Int)
    case exchangedPages(a: Int, b: Int)
    case mergedPages(previousCount: Int)
    case burnedPages([(Int, PDFPage)])
    case croppedPage(index: Int, page: PDFPage)
    case modifiedAnnotation(
        pageIndex: Int, index: Int,
        oldColor: NSColor?, oldFontColor: NSColor?, oldContents: String?, oldRect: CGRect,
        newColor: NSColor?, newFontColor: NSColor?, newContents: String?, newRect: CGRect
    )

    var label: String {
        switch self {
        case .document(let label, _, _): return label
        case .formValues: return L("Điền biểu mẫu")
        case .objectEdit(let label, _, _): return label
        case .replacedPages(let label, _, _): return label
        case .pageOrder: return L("Sắp xếp trang")
        case .insertedPages(_, _, _, _, let label): return label
        case .rotatedPages: return L("Xoay các trang đã chọn")
        case .addedAnnotations(let items):
            return items.count > 1 ? L("Thêm %@ chú thích" , String(describing: items.count)) : L("Thêm chú thích")
        case .removedAnnotation:
            return L("Xóa chú thích")
        case .removedPage:
            return L("Xóa trang")
        case .insertedPage:
            return L("Chèn trang")
        case .rotatedPage:
            return L("Xoay trang")
        case .exchangedPages:
            return L("Đổi chỗ trang")
        case .mergedPages:
            return L("Gộp PDF")
        case .modifiedAnnotation:
            return L("Sửa chú thích")
        case .burnedPages(let items):
            return items.count > 1 ? L("Đốt %@ trang" , String(describing: items.count)) : L("Đốt trang che đen")
        case .croppedPage:
            return L("Cắt phối cảnh")
        }
    }
}

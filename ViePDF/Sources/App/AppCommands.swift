import SwiftUI
import AppKit
import UniformTypeIdentifiers

@MainActor
struct WorkspaceActions {
    var open: () -> Void
    var search: () -> Void
    var selectTab: (Int) -> Void
    var recents: [LibraryItem] = []
    var openRecent: (UUID) -> Void = { _ in }
}
struct WorkspaceActionsKey: FocusedValueKey { typealias Value = WorkspaceActions }
extension FocusedValues {
    var workspaceActions: WorkspaceActions? {
        get { self[WorkspaceActionsKey.self] }
        set { self[WorkspaceActionsKey.self] = newValue }
    }
}

/// All document operations remain reachable without a permanent task ribbon.
struct AppCommands: Commands {
    var language: String = "vi"
    @FocusedValue(\.viewerModel) var viewer
    @FocusedValue(\.workspaceActions) var workspace
    @AppStorage("showDocSidebar") private var showDocSidebar = true

    private func openPDF() {
        if let workspace { workspace.open(); return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]; panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        panel.begin { response in
            if response == .OK { ExternalPDFOpenRouter.shared.submit(panel.urls) }
        }
    }

    private var canRead: Bool { viewer?.canRead == true }
    private var canWork: Bool { viewer?.canStartReadWork == true }
    private var canEdit: Bool { viewer?.canEdit == true }
    private var canPageOp: Bool { viewer?.canStartPageOperation == true }

    /// Menu bar: each command appears once. Tệp = tệp và xuất · Sửa = hoàn tác,
    /// tìm · Xem = bố cục, thu phóng · Chú thích/Trang/OCR = theo tác vụ ·
    /// Công cụ = chức năng chuyên sâu · Cửa sổ = chuyển tab.
    var body: some Commands {
        let _ = language
        CommandGroup(replacing: .undoRedo) {
            Button(L("Hoàn tác")) { if let viewer { DocumentCommandRouting.undo(viewer) } }
                .keyboardShortcut("z", modifiers: [.command]).disabled(!DocumentCommandRouting.canUndo(viewer))
            Button(L("Làm lại")) { if let viewer { DocumentCommandRouting.redo(viewer) } }
                .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!DocumentCommandRouting.canRedo(viewer))
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button(L("Tìm…")) { workspace?.search() }.keyboardShortcut("f").disabled(!canRead)
            Button(L("Che đen mọi kết quả tìm")) { viewer?.redactSearchResults() }.disabled(!canEdit)
        }

        // MARK: Tệp
        CommandGroup(replacing: .newItem) {
            Button(L("Mở…")) { openPDF() }.keyboardShortcut("o")
            Menu(L("Mở gần đây")) {
                ForEach(workspace?.recents ?? []) { item in
                    Button(item.fileName) { workspace?.openRecent(item.id) }
                }
            }.disabled((workspace?.recents ?? []).isEmpty)
        }
        CommandGroup(after: .saveItem) {
            Divider()
            Button(L("Tạo bản làm việc…")) { viewer?.presentWorkingCopy() }
                .disabled(!canWork || viewer?.session.isWorkingCopy == true)
            Button(L("Lưu")) { viewer?.save() }.keyboardShortcut("s").disabled(!canEdit)
            Divider()
            Button(L("Xuất bản sao…")) { viewer?.showExportSheet = true }
                .keyboardShortcut("e", modifiers: [.command, .shift]).disabled(!canWork)
        }
        CommandGroup(replacing: .printItem) {
            Button(L("In…")) { viewer?.requestPrint() }.keyboardShortcut("p").disabled(!canWork)
        }

        // MARK: Xem (fills macOS's own View menu)
        CommandGroup(replacing: .toolbar) {
            Menu(L("Tác vụ")) {
                ForEach(Array(WorkspaceTask.primaryTasks.enumerated()), id: \.element) { index, task in
                    Toggle(Self.taskMenuTitle(task), isOn: Binding(get: { viewer?.task == task }, set: { _ in viewer?.activateTask(task) }))
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
                        .disabled(!canRead)
                }
            }
            Menu(L("Thanh bên")) {
                Toggle(L("Hiện thanh bên"), isOn: $showDocSidebar).keyboardShortcut("s", modifiers: [.command, .control])
                Picker(L("Nội dung thanh bên"), selection: Binding(
                    get: { viewer?.sidebarTab ?? .pages },
                    set: { showDocSidebar = true; viewer?.sidebarTab = $0 })) {
                    Text(L("Trang")).tag(SidebarTab.pages)
                    Text(L("Mục lục")).tag(SidebarTab.outline)
                    Text(L("Chú thích")).tag(SidebarTab.annotations)
                }.pickerStyle(.inline).labelsHidden().disabled(!canRead)
            }
            Toggle(L("Bảng thuộc tính"), isOn: Binding(get: { viewer?.showInspector ?? false }, set: { viewer?.showInspector = $0 }))
                .keyboardShortcut("i", modifiers: [.command, .option]).disabled(!canRead)
            Picker(L("Kiểu hiển thị"), selection: Binding(get: { viewer?.displayMode ?? .single }, set: { viewer?.setDisplayMode($0) })) {
                Text(L("Một trang")).tag(ReadingDisplayMode.single)
                Text(L("Hai trang cạnh nhau")).tag(ReadingDisplayMode.twoUp)
            }.pickerStyle(.inline).labelsHidden().disabled(!canRead)
            Button(L("Phóng to")) { viewer?.zoomIn() }.keyboardShortcut("+").disabled(!canRead)
            Button(L("Thu nhỏ")) { viewer?.zoomOut() }.keyboardShortcut("-").disabled(!canRead)
            Button(L("Kích thước thật")) { viewer?.actualSize() }.keyboardShortcut("0").disabled(!canRead)
            Button(L("Vừa chiều rộng")) { viewer?.zoomPercent = -1 }.disabled(!canRead)
            Divider()
            Toggle(L("Chế độ đêm"), isOn: Binding(get: { viewer?.nightMode ?? false }, set: { _ in viewer?.toggleNight() }))
                .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(!canRead)
        }

        // MARK: Chú thích — cùng nhóm với bảng công cụ
        CommandMenu(L("Chú thích")) {
            ForEach(Self.annotationGroups, id: \.self) { group in
                ForEach(group) { tool in
                    if tool == .draw {
                        Toggle(tool.title, isOn: Binding(get: { viewer?.inkDrawingEnabled == true }, set: { _ in
                            guard let viewer else { return }
                            if viewer.inkDrawingEnabled { viewer.finishAnnotationTools() } else { viewer.chooseAnnotationTool(.draw) }
                        })).keyboardShortcut("d", modifiers: [.command, .shift]).disabled(!canWork)
                    } else {
                        Button(tool.title) { viewer?.chooseAnnotationTool(tool) }.disabled(!canWork)
                    }
                }
                if group != Self.annotationGroups.last { Divider() }
            }
        }

        // MARK: Trang
        CommandMenu(L("Trang")) {
            Button(L("Xoay phải")) { viewer?.rotateSelectedPages() }.keyboardShortcut("r").disabled(!canEdit)
            Button(L("Xóa trang đã chọn")) { viewer?.deleteSelectedPages() }.disabled(!canEdit)
            Divider()
            Menu(L("Chèn")) {
                Button(L("Trang trắng")) { viewer?.insertBlankAfterCurrent() }
                Button(L("Trang từ PDF…")) { viewer?.presentInsertPages(.pdf) }
                Button(L("Ảnh thành trang…")) { viewer?.presentInsertPages(.images) }
            }.disabled(!canPageOp)
            Button(L("Gộp PDF…")) { viewer?.showMergeImporter = true }.disabled(!canPageOp)
            Button(L("Tách PDF…")) { viewer?.showSplitPDFSheet = true }.disabled(!canWork)
            Button(L("Trích trang đã chọn…")) { viewer?.extractSelectedPages() }.disabled(!canWork)
            Divider()
            Button(L("Watermark…")) { viewer?.showPageEditorSheet = true }.disabled(!canEdit)
            Button(L("Cắt phối cảnh")) { viewer?.startCrop() }.disabled(!canEdit)
        }

        // MARK: OCR
        CommandMenu("OCR") {
            Button(L("Nhận dạng trang này")) { viewer?.activateTask(.ocr); viewer?.recognizeCurrentPage() }.disabled(!canWork)
            Button(L("Nhận dạng toàn tài liệu")) { viewer?.activateTask(.ocr); viewer?.recognizeAllPages() }.disabled(!canWork)
            Divider()
            Button(L("Tạo PDF tìm kiếm được…")) { viewer?.showSearchableOCRSheet = true }.disabled(!canWork)
        }

        // MARK: Công cụ
        CommandMenu(L("Công cụ")) {
            Button(L("Điền biểu mẫu")) { viewer?.activateTask(.forms) }.disabled(!canRead)
            Button(L("Mẫu chữ ký vẽ…")) { viewer?.showSignatureSheet = true }.disabled(!canRead)
        }

        CommandGroup(replacing: .help) {
            Button(L("Phím tắt ViePDF")) { Self.showShortcuts() }.keyboardShortcut("/", modifiers: [.command, .shift])
        }

        // MARK: Cửa sổ
        CommandGroup(before: .windowList) {
            Menu(L("Chuyển tới tab")) {
                ForEach(1...9, id: \.self) { n in
                    Button(L("Tab %@", String(describing: n))) { workspace?.selectTab(n - 1) }
                        .keyboardShortcut(KeyEquivalent(Character("\(n)")))
                }
            }.disabled(workspace == nil)
            Divider()
        }
    }

    /// Menu titles say what each task holds; the toolbar keeps the short names.
    static func taskMenuTitle(_ task: WorkspaceTask) -> String {
        switch task {
        case .read: L("Đọc")
        case .annotate: L("Chú thích")
        case .pages: L("Sắp xếp trang")
        case .ocr: L("Nhận dạng chữ (OCR)")
        case .protect: L("Xuất và bảo vệ")
        case .forms: WorkspaceTask.forms.title
        }
    }
    static let shortcutLines: [String] = [
        "Tệp — Mở ⌘O · Lưu ⌘S · Xuất bản sao ⇧⌘E · In ⌘P",
        "Sửa — Hoàn tác ⌘Z · Làm lại ⇧⌘Z · Tìm ⌘F",
        "Tác vụ — Đọc ⌥⌘1 · Chú thích ⌥⌘2 · Trang ⌥⌘3 · OCR ⌥⌘4 · Xuất ⌥⌘5",
        "Xem — Thanh bên ⌃⌘S · Bảng thuộc tính ⌥⌘I · Phóng to ⌘+ · Thu nhỏ ⌘− · Kích thước thật ⌘0 · Chế độ đêm ⇧⌘N",
        "Chú thích (khi đang ở trang) — Chọn V · Lasso L · Đánh dấu H · Ghi chú N · Chữ T · Vẽ D · Chữ nhật R · Tròn O · Tẩy đoạn E · Tẩy cả nét ⇧E",
        "Khác — Bật/tắt vẽ tự do ⇧⌘D · Xoay trang ⌘R · Chuyển tab ⌘1–9",
    ]
    @MainActor static func showShortcuts() {
        let alert = NSAlert()
        alert.messageText = L("Phím tắt ViePDF")
        alert.informativeText = shortcutLines.map { L($0) }.joined(separator: "\n\n")
        alert.addButton(withTitle: L("Đóng"))
        // A sheet on the document window keeps the menu action non-blocking.
        if let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.orderedWindows.first(where: { $0.isVisible && $0.canBecomeMain }),
           window.attachedSheet == nil {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }
    static let annotationGroups: [[WorkspaceAnnotationTool]] = [
        [.select, .lasso], [.highlight, .note, .text, .image], [.draw, .rectangle, .ellipse], [.eraseStroke, .eraseSegment]
    ]
}

extension Notification.Name {
    static let requestOpenPDF = Notification.Name("MoPDF.requestOpenPDF")
}

/// Truyền ViewerViewModel xuống menu qua FocusedValues.
struct ViewerModelKey: FocusedValueKey {
    typealias Value = ViewerViewModel
}

extension FocusedValues {
    var viewerModel: ViewerViewModel? {
        get { self[ViewerModelKey.self] }
        set { self[ViewerModelKey.self] = newValue }
    }
}

/// Giữ undo chữ của field editor; khi rời ô nhập, dùng lịch sử tài liệu.
@MainActor
enum DocumentCommandRouting {
    private static var editor: NSTextView? {
        guard let view = NSApp.keyWindow?.firstResponder as? NSTextView, view.isEditable else { return nil }
        return view
    }
    static func canUndo(_ model: ViewerViewModel?) -> Bool {
        let _ = TextCommandState.shared.revision
        if let editor { return editor.undoManager?.canUndo == true }
        return model?.canUndo == true
    }
    static func canRedo(_ model: ViewerViewModel?) -> Bool {
        let _ = TextCommandState.shared.revision
        if let editor { return editor.undoManager?.canRedo == true }
        return model?.canRedo == true
    }
    static func undo(_ model: ViewerViewModel) {
        if let editor { editor.undoManager?.undo() } else { model.undo() }
    }
    static func redo(_ model: ViewerViewModel) {
        if let editor { editor.undoManager?.redo() } else { model.redo() }
    }
}

/// UndoManager và first responder không observable; phát lại thay đổi sau khi
/// AppKit hoàn tất ghi undo để menu và toolbar đọc trạng thái mới.
@MainActor
@Observable
private final class TextCommandState {
    static let shared = TextCommandState()
    var revision = 0
    @ObservationIgnored private var scheduled = false
    @ObservationIgnored nonisolated(unsafe) private var tokens: [NSObjectProtocol] = []
    /// One keystroke posts several text/undo notifications; publish once per turn.
    private func signal() {
        guard !scheduled else { return }
        scheduled = true
        Task { @MainActor [weak self] in self?.scheduled = false; self?.revision += 1 }
    }
    private init() {
        let signals: [Notification.Name] = [
            NSText.didChangeNotification, NSText.didBeginEditingNotification, NSText.didEndEditingNotification,
            NSControl.textDidBeginEditingNotification, NSControl.textDidEndEditingNotification,
            .NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange,
            NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification
        ]
        for name in signals {
            tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.signal() }
            })
        }
    }
    deinit { for token in tokens { NotificationCenter.default.removeObserver(token) } }
}

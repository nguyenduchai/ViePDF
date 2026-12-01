import AppKit
import SwiftUI

// MARK: - Document state text

@MainActor
extension ViewerViewModel {
    /// “Bản gốc · chỉ đọc” or “Bản làm việc · Đã lưu / Chưa lưu / Đang lưu…”.
    var sourceStatusText: String {
        if !session.isWorkingCopy { return L("Bản gốc · chỉ đọc") }
        let state = saveInProgress ? L("Đang lưu…") : isDirty ? (saveNotice ?? L("Chưa lưu")) : L("Đã lưu")
        return L("Bản làm việc · ") + state
    }

    /// The toolbar subtitle under the file name: where the reader is, or which
    /// task is open, followed by the source state.
    var documentSubtitle: String {
        switch task {
        case .read:
            return L("Trang %@ / %@", String(describing: currentPageIndex + 1), String(describing: pageCount)) + " · " + sourceStatusText
        case .pages:
            return L("Sắp xếp trang") + " · " + L("%@ / %@ trang đã chọn", String(describing: selectedPageIndices.count), String(describing: pageCount))
        default:
            return AppCommands.taskMenuTitle(task) + " · " + sourceStatusText
        }
    }
}

// MARK: - Toolbar (same structure as VieFinder)

/// Reading layout chosen in the toolbar: one page, two pages, or the page grid
/// used to arrange pages.
enum DocumentViewMode: String, CaseIterable, Identifiable {
    case single, twoUp, grid
    var id: String { rawValue }
    var title: String {
        switch self {
        case .single: L("Một trang")
        case .twoUp: L("Hai trang cạnh nhau")
        case .grid: L("Lưới trang")
        }
    }
    var symbol: String {
        switch self {
        case .single: "rectangle.portrait"
        case .twoUp: "rectangle.split.2x1"
        case .grid: "square.grid.2x2"
        }
    }
}

@MainActor
extension ViewerViewModel {
    var viewMode: DocumentViewMode {
        get { task == .pages ? .grid : (displayMode == .twoUp ? .twoUp : .single) }
        set {
            switch newValue {
            case .grid: activateTask(.pages)
            case .single, .twoUp:
                if task == .pages { activateTask(.read) }
                setDisplayMode(newValue == .twoUp ? .twoUp : .single)
            }
        }
    }

    /// Zoom choices for the toolbar pop-up; a pinch zoom that is not one of
    /// the steps is listed too, so the pop-up always names the current scale.
    var zoomChoices: [Double] {
        let steps: [Double] = [-1, 0, 50, 75, 100, 125, 150, 200, 300, 400]
        return steps.contains(zoomPercent) ? steps : steps + [zoomPercent]
    }

    static func zoomTitle(_ value: Double) -> String {
        switch value {
        case -1: L("Vừa chiều rộng")
        case 0: L("Tự động")
        default: String(Int(value.rounded())) + "%"
        }
    }
}

/// Document toolbar, built like VieFinder's: the system draws the file name
/// and its page/state subtitle; every control is its own toolbar item, so
/// macOS gives each one the native glass capsule at the native size:
/// sidebar │ title ……… zoom pop-up · view mode · share ▾ · find · Tools ▾ · inspector.
struct WorkspaceToolbarItems: ToolbarContent {
    @Bindable var model: ViewerViewModel
    var showSidebar: () -> Void
    var toggleSidebar: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button(L("Thanh bên tài liệu"), systemImage: "sidebar.left", action: toggleSidebar)
                .help(L("Ẩn/hiện thanh bên (⌃⌘S)"))
        }
        if model.task == .pages {
            ToolbarItem {
                Menu {
                    Button(L("Trang trắng")) { model.insertBlankAfterCurrent() }
                    Button(L("Trang từ PDF…")) { model.presentInsertPages(.pdf) }
                    Button(L("Ảnh thành trang…")) { model.presentInsertPages(.images) }
                    Divider()
                    Button(L("Gộp PDF…")) { model.showMergeImporter = true }
                } label: { Label(L("Thêm trang"), systemImage: "plus").labelStyle(.titleAndIcon) }
                    .disabled(!model.canStartPageOperation)
                    .help(L("Chèn trang trắng, trang từ PDF khác hoặc ảnh"))
            }
        }
        if model.task != .read && model.task != .annotate && model.task != .pages {
            ToolbarItem {
                Button(L("Xong")) { model.activateTask(.read) }.help(L("Về chế độ đọc (⌥⌘1)"))
            }
        }
        ToolbarItem {
            Picker(L("Thu phóng"), selection: $model.zoomPercent) {
                ForEach(model.zoomChoices, id: \.self) { value in
                    Text(ViewerViewModel.zoomTitle(value)).tag(value)
                }
            }
            .labelsHidden().frame(minWidth: 110, maxWidth: 150)
            .disabled(!model.canRead || model.task == .pages)
            .help(L("Thu phóng (⌘+ / ⌘−)")).accessibilityIdentifier("workspace.zoom")
        }
        ToolbarItem {
            // Natural segment widths, as in VieFinder.
            Picker(L("Kiểu hiển thị"), selection: Binding(get: { model.viewMode }, set: { model.viewMode = $0 })) {
                ForEach(DocumentViewMode.allCases) { mode in
                    Image(systemName: mode.symbol).accessibilityLabel(mode.title).tag(mode).help(mode.title)
                }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .disabled(!model.canRead).accessibilityIdentifier("workspace.viewMode")
        }
        ToolbarItem {
            Menu {
                Button(L("Xuất bản sao…")) { model.showExportSheet = true }.disabled(!model.canStartReadWork)
                Button(L("Tạo PDF tìm kiếm được…")) { model.showSearchableOCRSheet = true }.disabled(!model.canStartReadWork)
                Divider()
                Button(L("Mật khẩu và che nội dung…")) { model.activateTask(.protect) }.disabled(!model.canRead)
                Divider()
                Button(L("In…")) { model.requestPrint() }.disabled(!model.canStartReadWork)
            } label: { Label(L("Chia sẻ và xuất"), systemImage: "square.and.arrow.up") }
                .disabled(!model.canRead).help(L("Chia sẻ và xuất"))
        }
        ToolbarItem {
            Button { showSidebar(); model.revealSearch() } label: { Label(L("Tìm"), systemImage: "magnifyingglass") }
                .disabled(!model.canRead).help(L("Tìm trong tài liệu (⌘F)")).accessibilityIdentifier("workspace.search")
        }
        ToolbarItem {
            Menu {
                Toggle(L("Chú thích"), isOn: Binding(get: { model.task == .annotate },
                                                     set: { model.activateTask($0 ? .annotate : .read) }))
                Button(L("Sắp xếp trang")) { model.activateTask(.pages) }
                Button(L("Nhận dạng chữ (OCR)")) { model.activateTask(.ocr) }
                Button(L("Điền biểu mẫu")) { model.activateTask(.forms) }
                Button(L("Mẫu chữ ký vẽ…")) { model.showSignatureSheet = true }
                Divider()
                Toggle(L("Chế độ đêm"), isOn: Binding(get: { model.nightMode }, set: { _ in model.toggleNight() }))
            } label: { Label(L("Công cụ"), systemImage: "wrench.and.screwdriver").labelStyle(.titleAndIcon) }
                .disabled(!model.canRead).help(L("Chú thích, trang, OCR, biểu mẫu, chữ ký"))
                .accessibilityIdentifier("workspace.tools")
        }
        ToolbarItem {
            Button { model.showInspector.toggle() } label: { Label(L("Thông tin tài liệu"), systemImage: "sidebar.right") }
                .disabled(!model.canRead).help(L("Thông tin tài liệu (⌥⌘I)"))
                .accessibilityValue(Text(model.showInspector ? L("Đang hiện") : L("Đang ẩn")))
                .accessibilityIdentifier("workspace.inspector")
        }
    }
}

/// Home toolbar: find among opened documents · Open PDF.
struct HomeToolbarItems: ToolbarContent {
    @Binding var searchText: String
    var open: () -> Void

    var body: some ToolbarContent {
        // Without a leading item the system packs automatic items next to the
        // traffic lights and hides the title; a flexible spacer keeps the
        // title on the left and the actions on the right, each in its capsule.
        if #available(macOS 26.0, *) { ToolbarSpacer(.flexible) }
        ToolbarItem {
            TextField(L("Tìm tài liệu đã mở"), text: $searchText, prompt: Text(L("Tìm tài liệu đã mở")))
                .textFieldStyle(.roundedBorder).frame(width: 220)
                .accessibilityIdentifier("home.search")
        }
        if #available(macOS 26.0, *) { ToolbarSpacer(.fixed) }
        ToolbarItem {
            Button(L("Mở PDF…"), systemImage: "plus", action: open)
                .labelStyle(.titleAndIcon).help(L("Mở PDF (⌘O)"))
        }
    }
}

// MARK: - Status bar

/// Small page indicator over the bottom of the page, like a reader's page
/// pill: ‹ page / count ›, plus progress or read-aloud controls while active.
struct PagePill: View {
    @Bindable var model: ViewerViewModel
    @Binding var pageInput: String

    var body: some View {
        HStack(spacing: 6) {
            if model.ocrRunning || model.compressRunning || model.exportRunning {
                ProgressView(value: model.ocrRunning ? model.ocrProgress : model.compressRunning ? model.compressProgress : model.exportProgress)
                    .frame(width: 60).tint(.white)
                Button(L("Hủy")) { model.cancelOCR(); model.cancelWork() }
                divider
            }
            Button(L("Trang trước"), systemImage: "chevron.left") { model.goToPage(model.currentPageIndex - 1) }
                .labelStyle(.iconOnly).disabled(model.currentPageIndex <= 0)
            TextField(L("Trang"), text: $pageInput).textFieldStyle(.plain).frame(width: 28)
                .multilineTextAlignment(.trailing).monospacedDigit()
                .onSubmit {
                    if let number = Int(pageInput) { model.goToPage(number - 1) }
                    pageInput = String(model.currentPageIndex + 1)
                }.disabled(model.pageCount == 0).accessibilityLabel(L("Trang"))
            Text("/ \(model.pageCount)").monospacedDigit()
            Button(L("Trang sau"), systemImage: "chevron.right") { model.goToPage(model.currentPageIndex + 1) }
                .labelStyle(.iconOnly).disabled(model.currentPageIndex + 1 >= model.pageCount)
        }
        .buttonStyle(.borderless).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white).tint(.white)
        .padding(.horizontal, 10).frame(height: 26)
        .background(Color.black.opacity(0.78), in: Capsule())
        .disabled(!model.canRead)
    }

    private var divider: some View { Rectangle().fill(Color.white.opacity(0.3)).frame(width: 1, height: 12) }
}

// MARK: - Liquid Glass

/// Corner radius shared by floating glass panels (sidebar, inspector).
enum GlassMetrics {
    static let panelRadius: CGFloat = 20
    static let inset: CGFloat = 10
}

extension View {
    /// Native Liquid Glass on macOS 26 and later; a translucent material with a
    /// hairline and soft shadow on earlier systems.
    @ViewBuilder func liquidGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(interactive ? Glass.regular.interactive() : Glass.regular, in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        }
    }

    /// A floating glass panel (sidebar, inspector): content clipped to the
    /// rounded shape, glass behind it, inset from the window edges.
    func glassPanel() -> some View {
        let shape = RoundedRectangle(cornerRadius: GlassMetrics.panelRadius, style: .continuous)
        return self.clipShape(shape).liquidGlass(in: shape)
    }

    /// Prominent action (Done) as tinted glass where available.
    @ViewBuilder func prominentGlassButton() -> some View {
        if #available(macOS 26.0, *) { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.borderedProminent) }
    }

    /// Task tools sit in one flat strip under the tabs, like a markup bar.
    func flatToolStripStyle() -> some View {
        self.padding(.horizontal, Space.m).frame(height: 38)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor))
            .overlay(alignment: .bottom) { Divider() }
    }
}

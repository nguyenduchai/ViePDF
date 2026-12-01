import AppKit
import CoreSpotlight
import SwiftUI
import UniformTypeIdentifiers

/// The single document window: recent documents on the home page, open PDFs
/// as tabs. The workspace manages sessions; the library store keeps metadata.
struct LibraryView: View {
    var sceneKey: String = "main"
    @State private var didRestore = false
    /// Set once this window owns the saved session and has restored it.
    @State private var canPersist = false
    @Environment(LibraryStore.self) var library
    @State private var workspace = DocumentWorkspace()
    private var viewModels: [UUID: ViewerViewModel] { workspace.viewModels }
    private var openTabs: [UUID] { workspace.openTabs }
    private var tabTitles: [UUID: String] { workspace.tabTitles }
    private var activeItemID: UUID? {
        get { workspace.activeItemID }
        nonmutating set { workspace.activeItemID = newValue }
    }
    @State private var searchText = ""
    @State private var showImporter = false
    @State private var relinkID: UUID?
    @State private var showRelinker = false
    @State private var pendingCloseID: UUID?
    @State private var showCloseConfirm = false
    @AppStorage("showDocSidebar") private var showDocSidebar = true
    @AppStorage("autosave") private var autosaveDefault = true

    var filtered: [LibraryItem] {
        library.items.filter { item in
            searchText.isEmpty || item.fileName.localizedCaseInsensitiveContains(searchText)
        }
    }

    var activeVM: ViewerViewModel? {
        activeItemID.flatMap { viewModels[$0] }
    }

    /// File › Open Recent: reopen a recent document; a moved or deleted file
    /// asks to be located again, as on the home page.
    private func openRecent(_ id: UUID) {
        guard let item = library.items.first(where: { $0.id == id }) else { return }
        var available = false
        if let url = library.resolveURL(for: item) {
            let accessing = url.startAccessingSecurityScopedResource()
            available = FileManager.default.fileExists(atPath: url.path)
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
        if available { activeItemID = id } else { relinkID = id; showRelinker = true }
    }

    private func persistSession() {
        guard canPersist, WorkspaceOpeningPlan.owns(workspace.instanceID) else { return }
        WorkspaceResumeStore.scheduleCapture(workspace)
    }

    private func revealSearch() {
        guard let model = activeVM, model.canRead else { return }
        showDocSidebar = true
        model.revealSearch()
    }


    /// Preview-style window: one toolbar, flat tabs across the full width
    /// (from two documents), then the sidebar beside the page area; the
    /// inspector opens on the right with the ⓘ button.
    private var detailContent: some View {
        VStack(spacing: 0) {
            if openTabs.count > 1 {
                GeometryReader { geometry in
                    DocumentTabBar(workspace: workspace, availableWidth: geometry.size.width,
                                   open: { showImporter = true }, close: closeTab)
                }
                .frame(height: 28)
                .background(Color.primary.opacity(0.06))
                .overlay(alignment: .bottom) { Divider() }
            }
            if let vm = activeVM {
                HSplitView {
                    if showDocSidebar {
                        PageListView(model: vm)
                            .frame(minWidth: 196, idealWidth: 196, maxWidth: 300)
                            .background(Color(nsColor: .windowBackgroundColor))
                    }
                    ViewerView(model: vm, libraryItemID: activeItemID)
                        .frame(minWidth: 360, maxWidth: .infinity)
                        .layoutPriority(1)
                }
                .id(activeItemID)
            } else {
                welcomeView
            }
        }
        .inspector(isPresented: inspectorVisible) {
            Group {
                if let vm = activeVM {
                    DocumentInspectorView(model: vm)
                        .disabled(!vm.canRead || (!vm.canEdit && ![.read, .ocr, .protect, .forms].contains(vm.task)))
                        .id(activeItemID)
                }
            }
            .inspectorColumnWidth(min: 260, ideal: 290, max: 400)
        }
    }

    private var inspectorVisible: Binding<Bool> {
        Binding(get: { activeVM?.showInspector ?? false }, set: { activeVM?.showInspector = $0 })
    }

    /// Trang chủ: bốn thao tác bắt đầu và thẻ “Tiếp tục đọc”.
    private var welcomeView: some View {
        HomeView(items: filtered, open: { showImporter = true },
                 openItem: { activeItemID = $0 },
                 relink: { relinkID = $0; showRelinker = true },
                 openURLs: openURLs)
    }

    var body: some View {
        // The system draws the title and subtitle, as in VieFinder.
        detailContent
        .navigationTitle(activeItemID.flatMap { tabTitles[$0] } ?? "ViePDF")
        .navigationSubtitle(activeVM?.documentSubtitle ?? L("Đọc, chú thích và xử lý PDF ngay trên máy"))
        .toolbar { workspaceToolbar }
        .toolbar(.visible, for: .windowToolbar)

        .focusedSceneValue(\.workspaceActions, WorkspaceActions(
            open: { showImporter = true }, search: revealSearch, selectTab: { index in
                if openTabs.indices.contains(index) { activeItemID = openTabs[index] }
            }, recents: Array(library.items.prefix(10)), openRecent: openRecent))
        .confirmationDialog(
            L("Tab này có thay đổi chưa lưu."),
            isPresented: $showCloseConfirm,
            titleVisibility: .visible
        ) {
            Button(L("Lưu rồi đóng")) {
                if let id = pendingCloseID {
                    workspace.saveAndClose(id)
                }
                pendingCloseID = nil
            }
            Button(L("Đóng không lưu"), role: .destructive) {
                if let id = pendingCloseID {
                    forceCloseTab(id)
                }
                pendingCloseID = nil
            }
            Button(L("Hủy"), role: .cancel) {
                pendingCloseID = nil
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: true
        ) { result in
            if case let .success(urls) = result {
                openURLs(urls)
            }
        }
        .fileImporter(
            isPresented: $showRelinker,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: false
        ) { result in
            defer { relinkID = nil }
            guard case let .success(urls) = result,
                  let url = urls.first,
                  let id = relinkID
            else { return }
            library.relink(itemID: id, url: url)
            if openTabs.contains(id) {
                closeTab(id)
            }
            activeItemID = id
        }
        .onAppear {
            // Cấm tab hệ thống cho mọi cửa sổ hiện tại (chống trùng với tab trong app).
            for window in NSApp.windows {
                window.tabbingMode = .disallowed
            }
        }
        .task {
            guard !didRestore else { return }
            didRestore = true
            // The previous tabs come back even when the app is opened with a
            // PDF from Finder: they keep their order, the new PDF goes last
            // and stays selected.
            // When macOS launches the app with a PDF, SwiftUI first builds a
            // hidden window and discards it. Only a window that is on screen
            // takes the saved session; a discarded one ends this task first.
            @MainActor func onScreen() -> Bool {
                guard let window = WorkspaceLifecycleRegistry.window(for: workspace.instanceID) else { return false }
                return window.isVisible || window.isMiniaturized || NSApp.isHidden
            }
            for _ in 0..<200 where !onScreen() {
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return }
            }
            guard onScreen() else { return }
            defer { canPersist = WorkspaceOpeningPlan.owns(workspace.instanceID) }
            if let saved = WorkspaceOpeningPlan.takeRestoration(sceneKey, workspace: workspace.instanceID) {
                let incoming = openTabs, incomingActive = activeItemID
                let external = !incoming.isEmpty || ExternalPDFOpenRouter.shared.pendingCount > 0
                if incoming.isEmpty { applySidebarPreference() }
                var restored: [Int: UUID] = [:]
                for (index, document) in saved.documents.enumerated() {
                    guard let url = WorkspaceResumeStore.resolve(document) else { continue }
                    if let open = workspace.tabID(for: url) { restored[index] = open; continue }
                    let accessing = url.startAccessingSecurityScopedResource()
                    if FileManager.default.fileExists(atPath: url.path) {
                        let item = library.itemForOpening(url: url)
                        restored[index] = workspace.open(url: url, itemID: item?.id,
                            lastPage: rememberPage ? document.page : 0)
                    }
                    if accessing { url.stopAccessingSecurityScopedResource() }
                }
                for id in incoming { workspace.move(id, before: nil) }
                if let incomingActive { workspace.activeItemID = incomingActive }
                else if !external, let id = restored[saved.activeIndex] { workspace.activeItemID = id }
            }
        }
        // Keep the saved session current, so it survives a closed window,
        // a crash or a forced quit, not only a normal Quit.
        .onChange(of: openTabs) { _, _ in persistSession() }
        .onChange(of: activeItemID) { _, _ in persistSession() }
        .onChange(of: activeVM?.currentPageIndex) { _, _ in persistSession() }
        .onChange(of: canPersist) { _, _ in persistSession() }
        .onReceive(NotificationCenter.default.publisher(for: .libraryChanged)) { _ in
            library.load()
        }
        .background(WorkspaceLifecycleView(workspace:workspace, openExternalURLs:openURLs).frame(width:0,height:0))
        .onReceive(NotificationCenter.default.publisher(for: .signaturesChanged)) { _ in
            for vm in viewModels.values {
                vm.signatures.load()
            }
        }
        .onChange(of: autosaveDefault) { _, enabled in
            for model in viewModels.values { model.autosaveEnabled = enabled }
        }
        .onReceive(NotificationCenter.default.publisher(for: .annotationDefaultsDidChange)) { _ in
            for model in viewModels.values {
                model.inkColor = Color(nsColor: AppPreferences.inkColor())
                model.inkLineWidth = AppPreferences.number("defaultInkWidth", range: 1...10, fallback: 3)
            }
        }
        .task { LegacySpotlightIndex.removeOnce() }
        .onChange(of: activeItemID) { _, newID in
            guard let newID,
                  viewModels[newID] == nil,
                  let item = library.items.first(where: { $0.id == newID }),
                  let url = library.resolveURL(for: item)
            else { return }
            openFile(url: url, itemID: newID, lastPage: item.lastPageIndex)
        }
    }

    // MARK: - Toolbar

    /// Document: sidebar · file name and state │ zoom · share, annotate, more,
    /// info · find. Home: title │ find · Open PDF.
    @ToolbarContentBuilder private var workspaceToolbar: some ToolbarContent {
        if let model = activeVM {
            WorkspaceToolbarItems(model: model,
                                  showSidebar: { showDocSidebar = true }, toggleSidebar: { showDocSidebar.toggle() })
        } else {
            HomeToolbarItems(searchText: $searchText, open: { showImporter = true })
        }
    }

    // MARK: - Tabs

    private func closeTab(_ id: UUID) {
        // Tab bẩn (chưa lưu) thì hỏi trước.
        guard !showCloseConfirm, viewModels[id]?.saveInProgress != true else { return }
        guard viewModels[id]?.finishRealtimeEditing() != false else { return }
        if viewModels[id]?.isDirty == true {
            pendingCloseID = id
            showCloseConfirm = true
            return
        }
        forceCloseTab(id)
    }

    private func forceCloseTab(_ id: UUID) {
        workspace.close(id)
    }

    // MARK: - Mở file

    private func openFile(url: URL, itemID: UUID, lastPage: Int) {
        applySidebarPreference()
        let start = UserDefaults.standard.bool(forKey: "rememberLastPage") ? lastPage : 0
        workspace.open(url: url, itemID: itemID, lastPage: start)
    }

    private func openURLs(_ urls: [URL]) {
        if urls.contains(where: { workspace.tabID(for: $0) == nil }) {
            applySidebarPreference()
        }
        for url in urls {
            if let existing = workspace.tabID(for: url) {
                workspace.activeItemID = existing
                continue
            }
            let accessing = url.startAccessingSecurityScopedResource()
            let item = library.itemForOpening(url: url)
            let rememberedPage = item?.lastPageIndex ?? 0
            let start = UserDefaults.standard.bool(forKey: "rememberLastPage") ? rememberedPage : 0
            let id = workspace.open(url: url, itemID: item?.id, lastPage: start)
            if let model = viewModels[id], model.pageCount > 0 {
                library.touch(url: url, pageCount: model.pageCount, lastPage: model.currentPageIndex, preferredID: id)
            } else {
                library.touch(url: url, lastPage: start, preferredID: id)
            }
            if accessing { url.stopAccessingSecurityScopedResource() }
        }
    }
    private var rememberPage: Bool { UserDefaults.standard.object(forKey: "rememberLastPage") as? Bool ?? true }
    private func applySidebarPreference() {
        switch UserDefaults.standard.string(forKey: "sidebarOnOpen") {
        case "show": showDocSidebar = true
        case "hide": showDocSidebar = false
        default: break
        }
    }
}


/// Builds before 56 indexed opened PDFs (names and text) for Spotlight. That
/// feature is gone, so remove what it left in the system index, once.
enum LegacySpotlightIndex {
    static func removeOnce() {
        let key = "spotlightIndexRemoved"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        CSSearchableIndex.default().deleteAllSearchableItems { error in
            if error == nil { UserDefaults.standard.set(true, forKey: key) }
        }
    }
}

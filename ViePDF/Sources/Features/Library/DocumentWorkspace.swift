import AppKit
import SwiftUI

/// Session đang mở độc lập với metadata của thư viện. Mở nhiều file không gộp
/// nội dung hoặc tự loại tab. Chỉ đóng sau khi quy trình lưu trả về thành công.
@MainActor
@Observable
final class DocumentWorkspace {
    let instanceID = UUID()
    var viewModels: [UUID: ViewerViewModel] = [:]
    var openTabs: [UUID] = []
    private var activeID: UUID?
    var activeItemID: UUID? {
        get { activeID }
        set {
            if newValue != activeID, let old = activeModel {
                if let finish = old.finishInlineEditing, !finish() { return }
                if old.objectPointerGesture { old.cancelObjectEdit(); old.objectPointerGesture = false }
                else { old.commitObjectEdit() }
            }
            activeID = newValue
        }
    }
    private var initialTabTitles: [UUID: String] = [:]
    // A failed PDF open has no session URL. Keep the attempted URL so a
    // library activation or a second open cannot append the same tab twice.
    private var initialTabURLs: [UUID: URL] = [:]
    var tabTitles: [UUID: String] {
        Dictionary(uniqueKeysWithValues: openTabs.map { id in
            (id, viewModels[id]?.session.url?.lastPathComponent ?? initialTabTitles[id] ?? "PDF")
        })
    }

    var activeModel: ViewerViewModel? { activeItemID.flatMap { viewModels[$0] } }

    func tabID(for url: URL) -> UUID? {
        openTabs.first {
            guard let opened = viewModels[$0]?.session.url ?? initialTabURLs[$0] else { return false }
            return FileIntegrity.sameFile(opened, url)
        }
    }

    @discardableResult
    func open(url: URL, itemID: UUID? = nil, lastPage: Int = 0) -> UUID {
        let canonical = url.resolvingSymlinksInPath().standardizedFileURL
        if let existing = tabID(for: url) {
            activeItemID = existing
            return existing
        }
        let id = itemID.flatMap { viewModels[$0] == nil ? $0 : nil } ?? UUID()
        let model = ViewerViewModel()
        model.open(url: url)
        if model.passwordNeeded { model.pageAfterUnlock = lastPage }
        if !model.passwordNeeded { model.goToPage(min(lastPage, max(model.pageCount - 1, 0))) }
        viewModels[id] = model
        initialTabTitles[id] = url.lastPathComponent
        initialTabURLs[id] = canonical
        openTabs.append(id)
        activeItemID = id
        return id
    }

    func move(_ id: UUID, before target: UUID?) {
        guard openTabs.contains(id), id != target else { return }
        openTabs.removeAll { $0 == id }
        if let target, let index = openTabs.firstIndex(of: target) {
            openTabs.insert(id, at: index)
        } else { openTabs.append(id) }
    }

    func saveAndClose(_ id: UUID, completion: @escaping @MainActor (Bool) -> Void = { _ in }) {
        guard let model = viewModels[id] else { completion(false); return }
        model.save { [weak self] success in
            if success { self?.close(id) }
            completion(success)
        }
    }

    func close(_ id: UUID) {
        guard let model = viewModels[id] else { return }
        if let finish = model.finishInlineEditing, !finish() { return }
        model.cancelObjectEdit(); model.propertyCommitTask?.cancel()
        model.cancelOCR()
        model.cancelWork()
        model.cancelAutosave()
        viewModels.removeValue(forKey: id)
        initialTabTitles.removeValue(forKey: id)
        initialTabURLs.removeValue(forKey: id)
        let index = openTabs.firstIndex(of: id) ?? 0
        openTabs.removeAll { $0 == id }
        if activeItemID == id { activeItemID = openTabs.isEmpty ? nil : openTabs[min(index, openTabs.count - 1)] }
    }

    /// Finalize all native input before calculating whether a window can close.
    func prepareToClose() -> Bool {
        for model in viewModels.values {
            if model.objectPointerGesture { model.cancelObjectEdit(); model.objectPointerGesture=false }
            guard model.finishRealtimeEditing() else { return false }
        }
        return true
    }

    func cancelAllWork() {
        for model in viewModels.values {
            model.cancelAutosave(); model.cancelOCR(); model.cancelWork()
        }
    }

    var dirtyModels: [ViewerViewModel] {
        openTabs.compactMap { viewModels[$0] }.filter(\.isDirty)
    }
}

/// SwiftUI handles each tab; this bridge also guards the native window close
/// button and application quit, preserving SwiftUI's existing window delegate.
struct WorkspaceLifecycleView: NSViewRepresentable {
    let workspace:DocumentWorkspace
    let openExternalURLs: ([URL]) -> Void
    func makeNSView(context:Context) -> WorkspaceRegistrationView {
        let view=WorkspaceRegistrationView();view.workspace=workspace;view.openExternalURLs=openExternalURLs;return view
    }
    func updateNSView(_ view:WorkspaceRegistrationView,context:Context) {
        view.workspace=workspace;view.openExternalURLs=openExternalURLs;view.register()
    }
}

final class WorkspaceRegistrationView: NSView {
    var workspace:DocumentWorkspace?
    var openExternalURLs: (([URL]) -> Void)?
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow();register() }
    func register() {
        if let window, let workspace, let openExternalURLs {
            window.title = workspace.activeItemID.flatMap { workspace.tabTitles[$0] } ?? "ViePDF"
            // Standard window chrome, as in VieFinder: the system shows the
            // title and subtitle, and the unified toolbar keeps native height.
            window.titleVisibility = .visible
            window.tabbingMode = .disallowed
            if window.toolbarStyle != .unified { window.toolbarStyle = .unified }
            WorkspaceLifecycleRegistry.register(window:window,workspace:workspace,openExternalURLs:openExternalURLs)
        }
    }
}

@MainActor
enum WorkspaceLifecycleRegistry {
    private static var windows:[ObjectIdentifier:WorkspaceWindowDelegate]=[:]
    static func window(for workspaceID: UUID) -> NSWindow? {
        let owned = windows.values.filter { $0.workspace.instanceID == workspaceID }.compactMap(\.window)
        return owned.first(where: \.isKeyWindow) ?? owned.first(where: \.isMainWindow)
            ?? owned.first(where: \.isVisible) ?? owned.first
    }
    @discardableResult
    static func presentExistingWindow() -> Bool {
        let candidates = windows.values.compactMap(\.window).filter {
            $0.isVisible || $0.isMiniaturized || NSApp.isHidden
        }
        guard let window = candidates.first(where: { $0.isMainWindow }) ?? candidates.first else { return false }
        present(window)
        return true
    }
    static func present(_ window: NSWindow) {
        #if DEBUG
        ExternalOpenDiagnostics.record(["event":"present-before","toolbar":window.toolbar != nil,"toolbarVisible":window.toolbar?.isVisible ?? false,"toolbarItems":window.toolbar?.items.count ?? 0,"hidden":NSApp.isHidden])
        #endif
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.unhide(nil)
        window.makeKeyAndOrderFront(nil)
        window.toolbar?.isVisible = true
        NSApp.activate(ignoringOtherApps: true)
        #if DEBUG
        for delay in [0.1, 0.8] {
            DispatchQueue.main.asyncAfter(deadline:.now()+delay) { [weak window] in
                guard let window else { return }
                ExternalOpenDiagnostics.record(["event":"present-after","delay":delay,"toolbar":window.toolbar != nil,"toolbarVisible":window.toolbar?.isVisible ?? false,"toolbarItems":window.toolbar?.items.count ?? 0,"visibleItems":window.toolbar?.visibleItems?.count ?? -1,"itemViews":window.toolbar?.items.map{["view":$0.view != nil,"width":$0.view?.frame.width ?? -1,"inWindow":$0.view?.window === window]} ?? [],"hidden":NSApp.isHidden])
            }
        }
        #endif
    }
    static func register(window:NSWindow,workspace:DocumentWorkspace,openExternalURLs:@escaping ([URL])->Void) {
        let id=ObjectIdentifier(window)
        #if DEBUG
        ExternalOpenDiagnostics.record(["event":"register-native", "window":window.windowNumber,
            "workspace":workspace.instanceID.uuidString,"tabMode":window.tabbingMode.rawValue,
            "tabCount":window.tabbedWindows?.count ?? 0,
            "nativeWindows":NSApp.windows.map { ["number":$0.windowNumber,"visible":$0.isVisible,"miniaturized":$0.isMiniaturized,"tabCount":$0.tabbedWindows?.count ?? 0] }])
        #endif
        if let existing=windows[id], existing.workspace === workspace {
            existing.openExternalURLs=openExternalURLs;return
        }
        // SwiftUI can recycle a native NSWindow with a fresh root workspace.
        // Do not leave the router pointing at the previous view's state.
        let previous = windows[id]
        if let previous { ExternalPDFOpenRouter.shared.unregister(previous.workspace.instanceID) }
        let delegate=WorkspaceWindowDelegate(window:window,workspace:workspace,original:previous?.original ?? window.delegate)
        delegate.openExternalURLs=openExternalURLs
        windows[id]=delegate;window.delegate=delegate
        // Receive cold-start files after SwiftUI has finished attaching the
        // window, so opening a tab does not mutate state during a view update.
        Task { @MainActor [weak delegate] in
            guard let delegate, windows[id] === delegate, let window=delegate.window else { return }
            ExternalPDFOpenRouter.shared.register(id:workspace.instanceID,isActive:window.isMainWindow,
                contains:{ workspace.tabID(for:$0) != nil },
                open:{ [weak delegate] in delegate?.openExternalURLs?($0) },
                focus:{ [weak window] in
                    if let window {
                        present(window)
                        #if DEBUG
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(250))
                            // QA witness is written before an AX inspection can
                            // activate the app and conceal a Finder-open bug.
                            // Record counts/status only, never document names.
                            let record:[String:Any] = ["time":Date().timeIntervalSince1970,
                                "pid":ProcessInfo.processInfo.processIdentifier,
                                "active":NSApp.isActive,"visible":window.isVisible,
                                "miniaturized":window.isMiniaturized,"hidden":NSApp.isHidden,
                                "tabs":workspace.openTabs.count,
                                "pages":workspace.activeModel?.pageCount ?? 0,
                                "pending":ExternalPDFOpenRouter.shared.pendingCount]
                            ExternalOpenDiagnostics.record(record)
                        }
                        #endif
                    }
                }, isAvailable:{ [weak window] in
                    guard let window else { return false }
                    return window.isVisible || window.isMiniaturized || NSApp.isHidden
                })
        }
    }
    static func remove(_ window:NSWindow) {
        if let delegate=windows.removeValue(forKey:ObjectIdentifier(window)) {
            ExternalPDFOpenRouter.shared.unregister(delegate.workspace.instanceID)
        }
    }

    static func alert(for models:[ViewerViewModel]) -> NSAlert {
        let alert=NSAlert();alert.alertStyle = .warning
        alert.messageText=L("Có %@ tài liệu chưa lưu" , String(describing: models.count))
        alert.informativeText=L("Lưu các thay đổi trước khi đóng?\n") + models.map { $0.session.url?.lastPathComponent ?? "PDF" }.joined(separator:"\n")
        alert.addButton(withTitle:L("Lưu tất cả"));alert.addButton(withTitle:L("Đóng không lưu"));alert.addButton(withTitle:L("Hủy"))
        alert.buttons[1].keyEquivalent="";alert.buttons[2].keyEquivalent="\u{1b}"
        return alert
    }
    static func save(_ models:[ViewerViewModel],completion:@escaping @MainActor (Bool)->Void) {
        guard let first=models.first else { completion(true);return }
        first.save { success in
            if success { save(Array(models.dropFirst()),completion:completion) }
            else { completion(false) }
        }
    }
    static func requestTermination(for app:NSApplication) -> NSApplication.TerminateReply {
        // SwiftUI can leave a detached/hidden native host registered after a
        // scene or locale update. Only live document windows take part in Quit.
        let live = windows.values.filter { delegate in
            guard let window = delegate.window, NSApp.windows.contains(where: { $0 === window }) else { return false }
            return window.isVisible || window.isMiniaturized || NSApp.isHidden
        }.sorted { ($0.window?.isMainWindow == true ? 0 : 1) < ($1.window?.isMainWindow == true ? 0 : 1) }
        var seen = Set<UUID>()
        let workspaces = live.compactMap { delegate -> DocumentWorkspace? in
            seen.insert(delegate.workspace.instanceID).inserted ? delegate.workspace : nil
        }
        guard workspaces.allSatisfy({$0.prepareToClose()}) else { return .terminateCancel }
        let dirty=workspaces.flatMap(\.dirtyModels)
        guard !dirty.isEmpty else { WorkspaceResumeStore.capture(workspaces);workspaces.forEach{$0.cancelAllWork()};return .terminateNow }
        switch alert(for:dirty).runModal() {
        case .alertFirstButtonReturn:
            Task { @MainActor in
                save(dirty) { success in
                    if success { WorkspaceResumeStore.capture(workspaces);workspaces.forEach{$0.cancelAllWork()} }
                    app.reply(toApplicationShouldTerminate:success)
                }
            }
            return .terminateLater
        case .alertSecondButtonReturn:
            WorkspaceResumeStore.capture(workspaces);workspaces.forEach{$0.cancelAllWork()};return .terminateNow
        default: return .terminateCancel
        }
    }
}

@MainActor
final class WorkspaceWindowDelegate:NSObject,NSWindowDelegate {
    weak var window:NSWindow?
    let workspace:DocumentWorkspace
    var openExternalURLs: (([URL]) -> Void)?
    // NSObject forwards delegate introspection outside actor isolation. This
    // weak reference is assigned only during initialization and read thereafter.
    nonisolated(unsafe) weak var original:(any NSWindowDelegate)?
    init(window:NSWindow,workspace:DocumentWorkspace,original:(any NSWindowDelegate)?) {
        self.window=window;self.workspace=workspace;self.original=original;super.init()
    }
    override func responds(to selector:Selector!) -> Bool { super.responds(to:selector) || original?.responds(to:selector) == true }
    override func forwardingTarget(for selector:Selector!) -> Any? {
        original?.responds(to:selector) == true ? original : super.forwardingTarget(for:selector)
    }
    func windowDidBecomeMain(_ notification:Notification) {
        ExternalPDFOpenRouter.shared.activate(workspace.instanceID)
        original?.windowDidBecomeMain?(notification)
        refreshDocumentTitle()
    }
    func windowDidResignMain(_ notification:Notification) {
        original?.windowDidResignMain?(notification)
        refreshDocumentTitle()
    }
    private func refreshDocumentTitle() {
        // SwiftUI can restore the scene's default title during focus changes.
        // Apply our document title after that update so the Window menu also
        // identifies background workspaces.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            let title = self.workspace.activeItemID.flatMap { self.workspace.tabTitles[$0] } ?? "ViePDF"
            if window.title != title { window.title = title }
        }
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        guard workspace.prepareToClose() else { return false }
        let dirty=workspace.dirtyModels
        if dirty.isEmpty { return original?.windowShouldClose?(sender) ?? true }
        switch WorkspaceLifecycleRegistry.alert(for:dirty).runModal() {
        case .alertFirstButtonReturn:
            Task { @MainActor [weak self] in
                WorkspaceLifecycleRegistry.save(dirty) { success in
                    if success { self?.window?.performClose(nil) }
                }
            }
            return false
        case .alertSecondButtonReturn:
            workspace.cancelAllWork()
            return original?.windowShouldClose?(sender) ?? true
        default:return false
        }
    }
    func windowWillClose(_ notification:Notification) {
        // SwiftUI may detach/release the window in its own callback. Remove
        // the receiver first using the notification's strong window reference.
        if let closingWindow = notification.object as? NSWindow {
            WorkspaceLifecycleRegistry.remove(closingWindow)
        }
        // Keep this window's tabs for the next window or launch.
        if WorkspaceOpeningPlan.owns(workspace.instanceID) {
            WorkspaceResumeStore.capture([workspace])
            WorkspaceOpeningPlan.release(workspace.instanceID)
        }
        workspace.cancelAllWork()
        original?.windowWillClose?(notification)
    }
}

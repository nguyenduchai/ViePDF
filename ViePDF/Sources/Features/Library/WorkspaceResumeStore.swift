import AppKit
import Foundation

struct ResumedDocument: Codable {
    let bookmark: Data
    let page: Int
}
struct ResumedWindow: Codable {
    let key: String
    let documents: [ResumedDocument]
    let activeIndex: Int
}

/// The session contains bookmarks and reading positions, never document bytes.
/// It is written whenever the tabs, the selected tab or the page change (so a
/// crash or forced quit keeps the latest tabs), when the window closes and
/// when Quit is accepted, including save/discard.
@MainActor
enum WorkspaceResumeStore {
    private static var file: URL { LibraryStore.supportDirectory.appendingPathComponent("reading-session.json") }
    private static var pending: Task<Void, Never>?
    static func clear() { pending?.cancel(); try? FileManager.default.removeItem(at: file) }
    /// Coalesce bursts (opening several files, scrolling) into one write.
    static func scheduleCapture(_ workspace: DocumentWorkspace) {
        pending?.cancel()
        pending = Task { @MainActor [weak workspace] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let workspace else { return }
            capture([workspace])
        }
    }
    static func read() -> [ResumedWindow] {
        guard UserDefaults.standard.object(forKey: "restoreTabs") as? Bool ?? true,
              let data = try? Data(contentsOf: file),
              let windows = try? JSONDecoder().decode([ResumedWindow].self, from: data) else { return [] }
        return windows
    }
    static func capture(_ workspaces: [DocumentWorkspace]) {
        pending?.cancel()
        guard UserDefaults.standard.object(forKey: "restoreTabs") as? Bool ?? true else { clear(); return }
        // Quit after the window was closed: keep the tabs it had.
        guard !workspaces.isEmpty else { return }
        var seen = Set<UUID>()
        let windows = workspaces.compactMap { workspace -> ResumedWindow? in
            guard seen.insert(workspace.instanceID).inserted else { return nil }
            var documents: [ResumedDocument] = []
            var activeIndex = 0
            for id in workspace.openTabs {
                guard let model = workspace.viewModels[id], model.session.document != nil, let url = model.session.url,
                      let bookmark = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) else { continue }
                if id == workspace.activeItemID { activeIndex = documents.count }
                documents.append(ResumedDocument(bookmark: bookmark, page: model.pageAfterUnlock ?? model.currentPageIndex))
            }
            guard !documents.isEmpty else { return nil }
            return ResumedWindow(key: workspace.instanceID.uuidString, documents: documents, activeIndex: activeIndex)
        }
        do { try JSONEncoder().encode(windows).write(to: file, options: .atomic) }
        catch { MoLog.library.error("Session persistence failed: \(error.localizedDescription)") }
    }
    static func resolve(_ document: ResumedDocument) -> URL? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: document.bookmark, options: [.withSecurityScope],
                                 relativeTo: nil, bookmarkDataIsStale: &stale), url.isFileURL,
              url.pathExtension.lowercased() == "pdf" else { return nil }
        return url
    }
}

@MainActor
/// One window: the window that shows first takes the saved session and keeps
/// it up to date. Every saved workspace becomes a tab of it (builds before 56
/// could save several windows). When that window closes, its tabs stay saved
/// and the next window (Dock, File › Open) restores them.
enum WorkspaceOpeningPlan {
    private static var owner: UUID?
    static func takeRestoration(_ key: String, workspace: UUID) -> ResumedWindow? {
        guard owner == nil, key == "main" else { return nil }
        owner = workspace
        let saved = WorkspaceResumeStore.read()
        guard let first = saved.first else { return nil }
        return ResumedWindow(key: first.key, documents: saved.flatMap(\.documents), activeIndex: first.activeIndex)
    }
    static func owns(_ workspace: UUID) -> Bool { owner == workspace }
    static func release(_ workspace: UUID) { if owner == workspace { owner = nil } }
}

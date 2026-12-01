import AppKit
import Foundation

/// Lưu thư viện cục bộ bằng JSON trong Application Support (đơn giản, không cần SwiftData cho use cá nhân).
/// File PDF giữ nguyên chỗ cũ, chỉ lưu bookmark security-scoped.
@MainActor
@Observable
final class LibraryStore {
    private(set) var items: [LibraryItem] = []
    private let useCase = OpenDocumentUseCase()
    /// Bookmark resolution touches the file system. Lists and duplicate checks
    /// reuse a recent answer for the same bookmark bytes for a few seconds.
    private struct Resolution { let path: String?; let time: TimeInterval }
    @ObservationIgnored private var resolutions: [Data: Resolution] = [:]
    @ObservationIgnored private let resolutionLifetime: TimeInterval = 10
    @ObservationIgnored private var persistTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) private var terminationObserver: NSObjectProtocol?

    /// Thư mục gốc MoPDF trong Application Support — dùng chung cho library,
    /// signatures, backup (1 nguồn duy nhất). nonisolated để dùng trong
    /// default argument và mọi nơi (FileManager thread-safe).
    nonisolated static var supportDirectory: URL {
        #if DEBUG
        // Chạy kiểm thử với kho riêng, không chạm thư viện đang dùng.
        let reviewRoot = ProcessInfo.processInfo.environment["MOPDF_DATA_DIRECTORY"]
            ?? (Bundle.main.bundleIdentifier?.hasSuffix(".review") == true
                ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                    .appendingPathComponent("VioPDF-QA", isDirectory: true).path : nil)
        if let reviewRoot {
            let dir = URL(fileURLWithPath: reviewRoot, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("MoPDF", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var storeURL: URL {
        Self.supportDirectory.appendingPathComponent("library.json")
    }

    init() {
        load()
        terminationObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushPendingWrites() }
        }
    }
    deinit { if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) } }

    private func resolvedPath(_ item: LibraryItem) -> String? {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = resolutions[item.fileBookmark], now - cached.time < resolutionLifetime { return cached.path }
        let path = (try? useCase.resolveBookmark(item.fileBookmark)).map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
        if resolutions.count > 2000 { resolutions.removeAll() }
        resolutions[item.fileBookmark] = Resolution(path: path, time: now)
        return path
    }

    func load() {
        // A reload (backup restore) replaces the list; drop pending writes of the old one.
        persistTask?.cancel(); persistTask = nil; resolutions.removeAll()
        guard let data = try? Data(contentsOf: storeURL) else { return }
        if let decoded = try? JSONDecoder().decode([LibraryItem].self, from: data) {
            // Sắp xếp mới nhất trước.
            items = decoded.sorted { $0.lastOpenedAt > $1.lastOpenedAt }
        }
    }

    private func persist() {
        persistTask?.cancel(); persistTask = nil
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: storeURL, options: [.atomic])
        }
    }

    /// Thêm hoặc refresh khi mở file.
    @discardableResult
    func touch(url: URL, pageCount: Int = 0, lastPage: Int = 0, preferredID: UUID? = nil) -> LibraryItem? {
        let size = useCase.fileSize(of: url)
        let bookmark: Data
        do {
            bookmark = try useCase.makeBookmark(for: url)
        } catch {
            MoLog.library.error("bookmark failed: \(error.localizedDescription)")
            return nil
        }

        let touchedID: UUID
        let target = url.resolvingSymlinksInPath().standardizedFileURL.path
        if let idx = items.firstIndex(where: { resolvedPath($0) == target }) {
            touchedID = items[idx].id
            items[idx].lastOpenedAt = Date()
            items[idx].lastPageIndex = lastPage
            if pageCount > 0 { items[idx].pageCount = pageCount }
            items[idx].fileSize = size
            items[idx].fileBookmark = bookmark // refresh stale
        } else if let idx = items.firstIndex(where: { item in
            // Bookmark chết (file đổi chỗ/signature đổi) nhưng cùng tên file:
            // gắn lại bookmark thay vì tạo mục trùng.
            item.fileName == url.lastPathComponent && resolvedPath(item) == nil
        }) {
            touchedID = items[idx].id
            items[idx].lastOpenedAt = Date()
            items[idx].lastPageIndex = lastPage
            if pageCount > 0 { items[idx].pageCount = pageCount }
            items[idx].fileSize = size
            items[idx].fileBookmark = bookmark
            MoLog.library.info("relink bookmark cho \(url.lastPathComponent, privacy: .public)")
        } else {
            let item = LibraryItem(
                id: preferredID ?? UUID(),
                fileBookmark: bookmark,
                fileName: url.lastPathComponent,
                lastPageIndex: lastPage,
                pageCount: pageCount,
                fileSize: size
            )
            items.insert(item, at: 0)
            touchedID = item.id
        }
        items.sort { $0.lastOpenedAt > $1.lastOpenedAt }
        persist()
        return items.first { $0.id == touchedID }
    }

    func itemForOpening(url: URL) -> LibraryItem? {
        useCase.findItem(items, url: url) ?? items.first {
            $0.fileName == url.lastPathComponent && (try? useCase.resolveBookmark($0.fileBookmark)) == nil
        }
    }

    /// Reading position changes on every scroll step. Keep it in memory and
    /// write once after reading pauses, or when the app quits.
    func updateProgress(itemID: UUID, page: Int) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        guard items[idx].lastPageIndex != page else { return }
        items[idx].lastPageIndex = page
        items[idx].lastOpenedAt = Date()
        schedulePersist()
    }
    private func schedulePersist() {
        persistTask?.cancel()
        persistTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.persist()
        }
    }
    func flushPendingWrites() { if persistTask != nil { persist() } }

    func remove(itemID: UUID) {
        items.removeAll { $0.id == itemID }
        persist()
    }

    /// Gắn lại file cho mục chết (chọn file mới qua panel). Giữ lịch sử trang.
    func relink(itemID: UUID, url: URL) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        guard let bookmark = try? useCase.makeBookmark(for: url) else { return }
        items[idx].fileBookmark = bookmark
        items[idx].fileName = url.lastPathComponent
        items[idx].fileSize = useCase.fileSize(of: url)
        items[idx].lastOpenedAt = Date()
        persist()
    }

    func resolveURL(for item: LibraryItem) -> URL? {
        try? useCase.resolveBookmark(item.fileBookmark)
    }
}

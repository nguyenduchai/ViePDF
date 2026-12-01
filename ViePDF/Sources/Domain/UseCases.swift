import Foundation

/// Use-case đọc file: tách IO khỏi ViewModel để dễ test.
struct OpenDocumentUseCase: Sendable {
    /// Tạo bookmark security-scoped để mở lại sau khi restart (sandbox).
    func makeBookmark(for url: URL) throws -> Data {
        // Bắt đầu truy cập file user-selected.
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        return try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    func resolveBookmark(_ data: Data) throws -> URL {
        var stale = false
        let url = try URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        )
        if stale {
            // Caller nên refresh bookmark mới.
        }
        return url
    }

    func fileSize(of url: URL) -> Int64 {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
    }

    /// So sánh 2 URL cùng file không (chuẩn hóa symlink /tmp → /private/tmp...).
    func isSameFile(_ a: URL, _ b: URL) -> Bool {
        a.resolvingSymlinksInPath().standardizedFileURL.path
            == b.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Tìm item theo URL file (resolve bookmark rồi so sánh chuẩn hóa).
    func findItem(_ items: [LibraryItem], url: URL) -> LibraryItem? {
        items.first { item in
            guard let resolved = try? resolveBookmark(item.fileBookmark) else { return false }
            return isSameFile(resolved, url)
        }
    }
}

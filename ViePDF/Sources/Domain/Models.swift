import Foundation

/// Model thuần Sendable, không dính PDFKit để dễ test. Keys written by older
/// builds (favorite flag, tags) are ignored when decoding.
struct LibraryItem: Identifiable, Hashable, Sendable, Codable {
    var id: UUID
    var fileBookmark: Data
    var fileName: String
    var lastPageIndex: Int
    var pageCount: Int
    var fileSize: Int64
    var lastOpenedAt: Date

    init(
        id: UUID = UUID(),
        fileBookmark: Data,
        fileName: String,
        lastPageIndex: Int = 0,
        pageCount: Int = 0,
        fileSize: Int64 = 0,
        lastOpenedAt: Date = Date()
    ) {
        self.id = id
        self.fileBookmark = fileBookmark
        self.fileName = fileName
        self.lastPageIndex = lastPageIndex
        self.pageCount = pageCount
        self.fileSize = fileSize
        self.lastOpenedAt = lastOpenedAt
    }
}

/// Kết quả tìm kiếm trong tài liệu.
struct PDFSearchHit: Identifiable, Hashable, Sendable {
    /// Match indices are unique across the document.
    var id: Int { matchIndex }
    let pageIndex: Int
    let matchIndex: Int
    var excerpt: String = ""
}

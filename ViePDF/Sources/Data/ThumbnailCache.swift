import AppKit
import PDFKit

/// Cache thumbnail trang. Khóa gồm định danh trang + dấu thế hệ của chính trang
/// đó (PDFDocumentSession.thumbnailStamp), nên chú thích trên một trang không
/// làm vẽ lại thumbnail các trang khác. Giới hạn RAM cho máy cá nhân.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()

    private init() {
        cache.countLimit = 200
        // ~50MB cho thumbnail (mỗi ảnh tính cost theo điểm ảnh).
        cache.totalCostLimit = 50 * 1024 * 1024
    }

    static func key(page: PDFPage, stamp: Int, maxDimension: CGFloat = 340) -> String {
        "\(ObjectIdentifier(page).hashValue)#\(stamp)#\(maxDimension)"
    }

    func cached(_ key: String) -> NSImage? { cache.object(forKey: key as NSString) }

    /// Thumbnail vừa khung `maxDimension` (cạnh dài nhất, px), giữ tỉ lệ trang.
    func thumbnail(page: PDFPage, stamp: Int, maxDimension: CGFloat = 340) -> NSImage? {
        let key = Self.key(page: page, stamp: stamp, maxDimension: maxDimension)
        if let hit = cached(key) { return hit }
        let bounds = page.bounds(for: .cropBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let longest = max(bounds.width, bounds.height)
        let scale = min(1, maxDimension / longest)
        let size = NSSize(width: bounds.width * scale, height: bounds.height * scale)
        let image = DocumentProcessor.thumbnail(page, maxDimension: maxDimension, box: .cropBox)
        cache.setObject(image, forKey: key as NSString, cost: Int(size.width * size.height * 4))
        return image
    }

    func clear() {
        cache.removeAllObjects()
    }
}

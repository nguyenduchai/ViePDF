import Foundation

/// Lỗi có kiểu, hiển thị trực tiếp cho user cá nhân.
enum PDFError: LocalizedError, Sendable {
    case fileNotFound
    case cannotOpen(String)
    case cannotSave(String)
    case pageOutOfRange
    case emptyDocument
    case cancelled

    var errorDescription: String? {
        switch self {
        case .fileNotFound: return L("Không tìm thấy file PDF.")
        case .cannotOpen(let s): return L("Không mở được PDF: %@" , String(describing: s))
        case .cannotSave(let s): return L("Không lưu được PDF: %@" , String(describing: s))
        case .pageOutOfRange: return L("Trang vượt quá phạm vi.")
        case .emptyDocument: return L("Tài liệu rỗng.")
        case .cancelled: return L("Đã hủy.")
        }
    }
}

import PDFKit

/// Chế độ hiển thị trang đọc.
enum ReadingDisplayMode: String, CaseIterable, Identifiable, Sendable {
    case single
    case twoUp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .single: return L("Một trang")
        case .twoUp: return L("Hai trang")
        }
    }

    var pdfMode: PDFDisplayMode {
        switch self {
        case .single: return .singlePageContinuous
        case .twoUp: return .twoUpContinuous
        }
    }
}

/// Tab sidebar: danh sách trang hoặc mục lục.
enum SidebarTab: String, CaseIterable, Identifiable, Sendable {
    case pages
    case outline
    case search
    case annotations

    /// Tabs offered in the sidebar picker; search opens from the toolbar (⌘F).
    static let browsing: [SidebarTab] = [.pages, .outline, .annotations]
    var id: String { rawValue }
    var title: String {
        switch self {
        case .pages: L("Trang")
        case .outline: L("Mục lục")
        case .search: L("Kết quả tìm")
        case .annotations: L("Chú thích")
        }
    }
    var icon: String {
        switch self {
        case .pages: "rectangle.stack"
        case .outline: "list.bullet"
        case .search: "magnifyingglass"
        case .annotations: "text.bubble"
        }
    }
}

enum WorkspaceTask: String, CaseIterable, Identifiable, Sendable {
    case read, annotate, pages, forms, ocr, protect
    static let primaryTasks: [WorkspaceTask] = [.read, .annotate, .pages, .ocr, .protect]
    var id: String { rawValue }
    var title: String {
        switch self {
        case .read: L("Đọc")
        case .annotate: L("Chú thích")
        case .pages: L("Trang")
        case .forms: L("Điền & ký")
        case .ocr: "OCR"
        case .protect: L("Xuất")
        }
    }
    var icon: String {
        switch self {
        case .read: "book"
        case .annotate: "highlighter"
        case .pages: "square.grid.2x2"
        case .forms: "signature"
        case .ocr: "text.viewfinder"
        case .protect: "square.and.arrow.up"
        }
    }
}

/// Một công cụ tương tác tại một thời điểm, tránh đồng thời vẽ/chọn/cắt/đặt.
enum DocumentInteraction {
    case text, select, draw, place(AnnotationTool), crop, lasso, erase(whole: Bool)
}

/// Một dòng mục lục (phẳng, có depth để thụt lề).
struct OutlineNode: Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    /// -1 nếu mục không trỏ tới trang nào.
    let pageIndex: Int
    let depth: Int
}

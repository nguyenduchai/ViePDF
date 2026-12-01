import SwiftUI

/// Công cụ chú thích. Dùng cá nhân: thao tác trực tiếp lên PDFAnnotation của PDFKit.
enum AnnotationTool: String, CaseIterable, Identifiable, Sendable {
    case highlight
    case note
    case text
    case ink
    case rectangle
    case ellipse
    case signature
    case redact
    case image

    var id: String { rawValue }

    var title: String {
        switch self {
        case .highlight: return L("Đánh dấu")
        case .note: return L("Ghi chú")
        case .text: return L("Chữ")
        case .ink: return L("Vẽ tay")
        case .rectangle: return L("Chữ nhật")
        case .ellipse: return L("Hình tròn")
        case .signature: return L("Chữ ký")
        case .image: return L("Ảnh")
        case .redact: return L("Che đen")
        }
    }

    var icon: String {
        switch self {
        case .highlight: return "highlighter"
        case .note: return "note.text"
        case .text: return "textbox"
        case .ink: return "scribble"
        case .rectangle: return "rectangle"
        case .ellipse: return "ellipse"
        case .signature: return "signature"
        case .image: return "photo"
        case .redact: return "eye.slash.fill"
        }
    }
}

/// Dòng hiển thị trong danh sách annotation (nhẹ, Sendable — PDFAnnotation thì không).
struct AnnotationInfo: Identifiable, Hashable, Sendable {
    /// Index trong `page.annotations` lúc liệt kê.
    let id: Int
    let pageIndex: Int
    let typeName: String
    let contents: String
    var key: String { "\(pageIndex):\(id)" }
}

/// Điểm chuẩn hóa 0...1 trong khung ký (độc lập kích thước pad lúc vẽ).
struct UnitPoint: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
}

/// Chữ ký điện tử đã lưu: các nét vẽ chuẩn hóa + tên.
struct SavedSignature: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var createdAt: Date
    var strokes: [[UnitPoint]]
    var lineWidth: Double

    init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date = Date(),
        strokes: [[UnitPoint]],
        lineWidth: Double = 3
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.strokes = strokes
        self.lineWidth = lineWidth
    }
}

/// 9 vị trí đóng dấu trên trang.
enum SignaturePosition: String, CaseIterable, Identifiable, Sendable {
    case topLeft, topCenter, topRight
    case midLeft, center, midRight
    case botLeft, botCenter, botRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .topLeft: return L("Trên-trái")
        case .topCenter: return L("Trên-giữa")
        case .topRight: return L("Trên-phải")
        case .midLeft: return L("Giữa-trái")
        case .center: return L("Chính giữa")
        case .midRight: return L("Giữa-phải")
        case .botLeft: return L("Dưới-trái")
        case .botCenter: return L("Dưới-giữa")
        case .botRight: return L("Dưới-phải")
        }
    }

    /// Tính rect đặt chữ ký trong bounds trang (tọa độ PDF, gốc dưới-trái).
    /// - Parameters:
    ///   - pageBounds: bounds trang.
    ///   - size: kích thước khung ký.
    ///   - margin: lề.
    func rect(pageBounds: CGRect, size: CGSize, margin: CGFloat = 40) -> CGRect {
        let x: CGFloat
        switch self {
        case .topLeft, .midLeft, .botLeft: x = pageBounds.minX + margin
        case .topCenter, .center, .botCenter: x = pageBounds.midX - size.width / 2
        case .topRight, .midRight, .botRight: x = pageBounds.maxX - margin - size.width
        }
        let y: CGFloat
        switch self {
        case .topLeft, .topCenter, .topRight: y = pageBounds.maxY - margin - size.height
        case .midLeft, .center, .midRight: y = pageBounds.midY - size.height / 2
        case .botLeft, .botCenter, .botRight: y = pageBounds.minY + margin
        }
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}
/// Mức nén cho PDF scan (render lại trang thành ảnh).
enum CompressQuality: String, CaseIterable, Identifiable, Sendable {
    case high
    case medium
    case low

    var id: String { rawValue }

    var title: String {
        switch self {
        case .high: return L("Cao (rõ, file vừa)")
        case .medium: return L("Vừa")
        case .low: return L("Thấp (file nhỏ nhất)")
        }
    }

    /// Độ phân giải render lại theo DPI của trang thật (không theo số pixel
    /// cố định, vốn cho A4 chỉ ~77 dpi ở mức Thấp và làm hỏng chữ nhỏ).
    var dpi: CGFloat {
        switch self {
        case .high: return 200
        case .medium: return 150
        case .low: return 120
        }
    }
    /// JPEG quality (0–1) of the re-rendered page image.
    var jpegQuality: CGFloat {
        switch self {
        case .high: return 0.7
        case .medium: return 0.6
        case .low: return 0.45
        }
    }
}

/// Ngôn ngữ OCR (Vision).
enum OCRLanguage: String, CaseIterable, Identifiable, Sendable {
    case vietnameseEnglish
    case english
    case vietnamese

    var id: String { rawValue }

    var title: String {
        switch self {
        case .vietnameseEnglish: return L("Việt + Anh")
        case .english: return L("Tiếng Anh")
        case .vietnamese: return L("Tiếng Việt")
        }
    }

    var recognitionLanguages: [String] {
        switch self {
        case .vietnameseEnglish: return ["vi", "en"]
        case .english: return ["en"]
        case .vietnamese: return ["vi"]
        }
    }
}

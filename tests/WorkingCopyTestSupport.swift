import AppKit
import Foundation
import PDFKit

@MainActor
extension ViewerViewModel {
    /// Existing editing suites now enter the same working-copy workflow as users.
    /// Read-only/locked fixtures remain unchanged until the test explicitly unlocks.
    func makeQAWorkingCopy() {
        guard canRead, !session.isWorkingCopy, let source = session.url else { return }
        let destination = source.deletingLastPathComponent().appendingPathComponent(source.deletingPathExtension().lastPathComponent + "-qa-work-" + UUID().uuidString + ".pdf")
        do { try createWorkingCopy(to: destination) }
        catch { fatalError("Working-copy test setup failed: \(error)") }
    }
}

/// Test fixtures: widgets like those authored by builds before 56 (the app no
/// longer creates fields; it still fills and saves them).
extension EditableFieldConfig {
    var size: CGSize { kind == .checkbox || kind == .radio ? CGSize(width: 22, height: 22) : CGSize(width: 180, height: 30) }
}
extension EditableFormService {
    static func make(_ config: EditableFieldConfig, bounds: CGRect) -> PDFAnnotation {
        let a = PDFAnnotation(bounds: bounds, forType: .widget, withProperties: nil)
        apply(config, to: a)
        a.font = NSFont(name: "Helvetica", size: 12); a.fontColor = .black; a.color = .gray
        let appearance = PDFAppearanceCharacteristics()
        appearance.backgroundColor = .white; appearance.borderColor = .gray
        if config.kind == .checkbox || config.kind == .radio { appearance.controlType = a.widgetControlType }
        a.setValue(appearance, forAnnotationKey: .widgetAppearanceDictionary)
        let border = PDFBorder(); border.lineWidth = 1; a.border = border
        return a
    }
}

import AppKit
import PDFKit
import ImageIO
import UniformTypeIdentifiers

struct ProPDFError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

/// Embedded pixels plus a standard Stamp appearance; no external image dependency.
final class LiveImageAnnotation: PDFAnnotation {
    var imageData: Data = Data() { didSet { setValue(imageData.base64EncodedString(), forAnnotationKey: Self.dataKey); cachedImage = nil } }
    var angle: Int = 0 { didSet { setValue(angle, forAnnotationKey: Self.rotationKey) } }
    private var cachedImage: CGImage?
    static let dataKey = PDFAnnotationKey(rawValue: "/MoPDFImageData")
    static let rotationKey = PDFAnnotationKey(rawValue: "/MoPDFImageRotation")
    static func isImage(_ annotation: PDFAnnotation) -> Bool {
        annotation.type == "Stamp" && annotation.value(forAnnotationKey: dataKey) is String
    }
    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        if cachedImage == nil, let source = CGImageSourceCreateWithData(imageData as CFData, nil) {
            cachedImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let image = cachedImage else { return }
        context.saveGState()
        context.setAlpha(CGFloat((value(forAnnotationKey: .init(rawValue: "/MoPDFOpacity")) as? NSNumber)?.doubleValue ?? 1))
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.rotate(by: CGFloat(angle) * .pi / 180)
        let swapped = angle % 180 != 0
        let available = swapped ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        let factor = min(available.width / CGFloat(image.width), available.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * factor, height: CGFloat(image.height) * factor)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: -size.width/2, y: -size.height/2, width: size.width, height: size.height))
        context.restoreGState()
    }
}

@MainActor
enum EditableImageService {
    static func normalized(_ data: Data) throws -> Data {
        guard data.count <= 100_000_000, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 6000
              ] as CFDictionary) else { throw ProPDFError(L("Không đọc được ảnh hoặc ảnh lớn hơn 100 MB.")) }
        // Opaque photos (≥ 2 MP, no alpha) are stored as JPEG at ≤ 3000 px:
        // a phone photo as PNG can reach tens of MB inside the annotation and
        // every later save. Transparent or small images stay lossless PNG.
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let photo = opaque && image.width * image.height >= 2_000_000
        var stored = image
        if photo, max(image.width, image.height) > 3000,
           let smaller = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3000] as CFDictionary) { stored = smaller }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, (photo ? UTType.jpeg : UTType.png).identifier as CFString, 1, nil) else { throw ProPDFError(L("Không thể chuẩn bị ảnh.")) }
        CGImageDestinationAddImage(destination, stored, photo ? [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary : nil)
        guard CGImageDestinationFinalize(destination) else { throw ProPDFError(L("Không thể mã hóa ảnh.")) }
        return output as Data
    }
    static func size(_ data: Data) -> CGSize {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? NSNumber, let h = properties[kCGImagePropertyPixelHeight] as? NSNumber else { return CGSize(width: 220, height: 140) }
        return CGSize(width: w.doubleValue, height: h.doubleValue)
    }
    static func make(data: Data, bounds: CGRect) -> LiveImageAnnotation {
        let annotation = LiveImageAnnotation(bounds: bounds, forType: .stamp, withProperties: nil)
        annotation.imageData = data; annotation.angle = 0; annotation.color = .clear
        ObjectGeometry.setOpacity(1, on: annotation)
        annotation.contents = L("Ảnh ViePDF"); return annotation
    }
    static func restore(on page: PDFPage) {
        let order = page.annotations.map { annotation -> PDFAnnotation in
            guard LiveImageAnnotation.isImage(annotation), !(annotation is LiveImageAnnotation),
                  let encoded = annotation.value(forAnnotationKey: LiveImageAnnotation.dataKey) as? String,
                  let data = Data(base64Encoded: encoded), data.count <= 100_000_000,
                  CGImageSourceCreateWithData(data as CFData, nil) != nil else { return annotation }
            let replacement = make(data: data, bounds: annotation.bounds)
            replacement.angle = (annotation.value(forAnnotationKey: LiveImageAnnotation.rotationKey) as? NSNumber)?.intValue ?? 0
            replacement.contents = annotation.contents; replacement.shouldPrint = annotation.shouldPrint
            replacement.shouldDisplay = annotation.shouldDisplay
            ObjectGeometry.setOpacity(ObjectGeometry.opacity(annotation), on: replacement)
            return replacement
        }
        guard zip(order, page.annotations).contains(where: { $0 !== $1 }) else { return }
        for annotation in page.annotations { page.removeAnnotation(annotation) }
        for annotation in order { page.addAnnotation(annotation) }
    }
}

/// Fields authored by older builds (kept so saving preserves them).
enum EditableFieldKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case text, checkbox, radio, dropdown
    var id: String { rawValue }
}
struct EditableFieldConfig: Codable, Equatable, Sendable {
    var kind: EditableFieldKind = .text
    var name = "Field1"
    var options = ""
    var exportValue = "Yes"
    var multiline = false
    var tabOrder = 1
    var choices: [String] { options.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
}

@MainActor
enum EditableFormService {
    static let marker = PDFAnnotationKey(rawValue: "/MoPDFFieldKind")
    static let orderKey = PDFAnnotationKey(rawValue: "/MoPDFTabOrder")
    static func isField(_ annotation: PDFAnnotation) -> Bool { annotation.type == "Widget" && annotation.value(forAnnotationKey: marker) != nil }
    static func config(_ annotation: PDFAnnotation) -> EditableFieldConfig {
        var c = EditableFieldConfig()
        c.kind = EditableFieldKind(rawValue: annotation.value(forAnnotationKey: marker) as? String ?? "text") ?? .text
        c.name = annotation.fieldName ?? "Field"; c.options = (annotation.choices ?? []).joined(separator: "\n")
        c.multiline = annotation.isMultiline; c.exportValue = annotation.value(forAnnotationKey: .init(rawValue: "/MoPDFRadioValue")) as? String ?? annotation.buttonWidgetStateString
        if c.exportValue == "Off" { c.exportValue = annotation.value(forAnnotationKey: .init(rawValue: "/MoPDFRadioValue")) as? String ?? "Yes" }
        c.tabOrder = (annotation.value(forAnnotationKey: orderKey) as? NSNumber)?.intValue ?? 1
        return c
    }
    static func apply(_ c: EditableFieldConfig, to a: PDFAnnotation) {
        a.setValue(c.kind.rawValue, forAnnotationKey: marker)
        a.setValue(c.tabOrder, forAnnotationKey: orderKey)
        switch c.kind {
        case .text: if a.widgetFieldType != .text { a.widgetFieldType = .text }; a.isMultiline = c.multiline
        case .checkbox, .radio:
            if a.widgetFieldType != .button { a.widgetFieldType = .button }; a.widgetControlType = c.kind == .radio ? .radioButtonControl : .checkBoxControl
            a.allowsToggleToOff = c.kind != .radio
            a.setValue(c.exportValue, forAnnotationKey: .init(rawValue: "/MoPDFRadioValue"))
            a.buttonWidgetStateString = c.exportValue; a.buttonWidgetState = .offState
        case .dropdown: if a.widgetFieldType != .choice { a.widgetFieldType = .choice }; a.isListChoice = false; a.choices = c.choices
        }
        a.fieldName = c.name
        // Required/read-only flags and any /VioPDFFormRule written by older
        // builds stay on the annotation untouched.
    }
    /// Keep authored widgets in the requested traversal order; custom order persists in the PDF.
    static func restore(on page: PDFPage) {
        for a in page.annotations where isField(a) && a.widgetFieldType == .button {
            if let value = a.value(forAnnotationKey: .init(rawValue: "/MoPDFRadioValue")) as? String { a.buttonWidgetStateString = value }
        }
    }

}

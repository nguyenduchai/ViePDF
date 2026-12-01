import PDFKit

@MainActor
struct FormValueSnapshot {
    let annotation: PDFAnnotation
    let text: String?
    let state: PDFWidgetCellState
    init(_ annotation:PDFAnnotation) {
        self.annotation=annotation; text=annotation.widgetStringValue; state=annotation.buttonWidgetState
    }
    func apply() {
        if annotation.widgetFieldType == .button { annotation.buttonWidgetState=state }
        else { annotation.widgetStringValue=text }
    }
    func same(as other:FormValueSnapshot) -> Bool {
        annotation === other.annotation && text == other.text && state == other.state
    }
}

/// Field trong form PDF (AcroForm widget). Nhẹ, Sendable — tra lại widget khi ghi.
struct FormFieldInfo: Identifiable, Hashable, Sendable {
    /// Index trong `page.annotations` lúc liệt kê.
    let id: Int
    let pageIndex: Int
    let name: String
    let kind: String
    let textValue: String
    let boolValue: Bool
    var key: String { "\(pageIndex):\(id)" }
}

/// Đọc/ghi form có sẵn trong PDF. PDFView đã cho bấm/gõ trực tiếp;
/// service này để liệt kê + điền hàng loạt + xóa trắng.
@MainActor
enum FormService {
    static func restoreValues(_ values: [FormValueSnapshot]) {
        for value in values { value.apply() }
        for value in values where value.annotation.widgetControlType == .radioButtonControl && value.state == .onState { value.annotation.buttonWidgetState = .onState }
    }
    static func snapshots(in session:PDFDocumentSession) -> [FormValueSnapshot] {
        (0..<session.pageCount).flatMap { session.page(at:$0)?.annotations ?? [] }
            .filter { $0.type == "Widget" }.map(FormValueSnapshot.init)
    }
    static func hasForms(in session: PDFDocumentSession) -> Bool {
        !fields(in: session).isEmpty
    }

    static func fields(in session: PDFDocumentSession) -> [FormFieldInfo] {
        guard let doc = session.document else { return [] }
        var out: [FormFieldInfo] = []
        for p in 0..<doc.pageCount {
            guard let page = doc.page(at: p) else { continue }
            for (i, ann) in page.annotations.enumerated() {
                // Widget AcroForm là PDFAnnotation thường với type "Widget".
                guard ann.type == "Widget" else { continue }
                let name = ann.fieldName ?? L("(không tên)")
                if ann.widgetFieldType == .text {
                    out.append(FormFieldInfo(
                        id: i, pageIndex: p, name: name, kind: L("Chữ"),
                        textValue: ann.widgetStringValue ?? "", boolValue: false
                    ))
                } else if ann.widgetFieldType == .button {
                    out.append(FormFieldInfo(
                        id: i, pageIndex: p, name: name, kind: "Tick",
                        textValue: "", boolValue: ann.buttonWidgetState == .onState
                    ))
                } else if ann.widgetFieldType == .choice {
                    out.append(FormFieldInfo(
                        id: i, pageIndex: p, name: name, kind: L("Chọn"),
                        textValue: ann.widgetStringValue ?? "", boolValue: false
                    ))
                } else {
                    out.append(FormFieldInfo(
                        id: i, pageIndex: p, name: name, kind: L("Khác"),
                        textValue: ann.widgetStringValue ?? "", boolValue: false
                    ))
                }
            }
        }
        return out
    }

    static func setText(_ value: String, fieldID: Int, pageIndex: Int, in session: PDFDocumentSession) {
        guard let ann = widgetAt(fieldID, pageIndex: pageIndex, in: session),
              !FormFieldFlags.isReadOnly(ann),
              ann.widgetFieldType == .text || ann.widgetFieldType == .choice
        else { return }
        ann.widgetStringValue = value
    }

    static func setBool(_ on: Bool, fieldID: Int, pageIndex: Int, in session: PDFDocumentSession) {
        guard let ann = widgetAt(fieldID, pageIndex: pageIndex, in: session),
              ann.widgetFieldType == .button
        else { return }
        ann.buttonWidgetState = on ? .onState : .offState
    }

    /// Xóa trắng toàn bộ form. Trả về số field đã reset.
    static func clearAll(in session: PDFDocumentSession) -> Int {
        let all = fields(in: session)
        for f in all {
            if f.kind == "Tick" {
                setBool(false, fieldID: f.id, pageIndex: f.pageIndex, in: session)
            } else if f.kind == L("Chữ") || f.kind == L("Chọn") {
                setText("", fieldID: f.id, pageIndex: f.pageIndex, in: session)
            }
        }
        return all.count
    }

    private static func widgetAt(
        _ id: Int,
        pageIndex: Int,
        in session: PDFDocumentSession
    ) -> PDFAnnotation? {
        guard let page = session.page(at: pageIndex),
              page.annotations.indices.contains(id)
        else { return nil }
        let ann = page.annotations[id]
        return ann.type == "Widget" ? ann : nil
    }
}

/// Field flags kept from older ViePDF form rules: bit 1 read-only (calculated
/// fields), bit 2 required.
@MainActor
enum FormFieldFlags {
    private static let key = PDFAnnotationKey(rawValue: "/Ff")
    private static func flags(_ annotation: PDFAnnotation) -> Int { (annotation.value(forAnnotationKey: key) as? NSNumber)?.intValue ?? 0 }
    static func isReadOnly(_ annotation: PDFAnnotation) -> Bool { flags(annotation) & 1 != 0 }
    static func isRequired(_ annotation: PDFAnnotation) -> Bool { flags(annotation) & 2 != 0 }
}

import SwiftUI

/// Sheet điền form: liệt kê field AcroForm, sửa giá trị, nhảy tới trang, xóa trắng.
struct FormPanelView: View {
    @Bindable var model: ViewerViewModel

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: L("Điền form"), icon: "doc.text", subtitle: L("%@ field • bấm/gõ trực tiếp lên trang cũng được" , String(describing: model.formFields.count)))

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button(L("Tải lại danh sách")) { model.refreshFormFields() }
                    Button(L("Xóa trắng form"), role: .destructive) { model.clearForm() }
                        .disabled(model.formFields.isEmpty)
                    Spacer()
                }

                if model.formFields.isEmpty {
                    ContentUnavailableView(
                        L("Không có form"),
                        systemImage: "doc.text",
                        description: Text(L("PDF này không chứa AcroForm."))
                    )
                } else {
                    List {
                        ForEach(model.formFields, id: \.key) { f in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(f.name).lineLimit(1)
                                    Text(L("Trang %@ • %@" , String(describing: f.pageIndex + 1), String(describing: f.kind)))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(width: 200, alignment: .leading)
                                if f.kind == "Tick" {
                                    Toggle("", isOn: Binding(
                                        get: { f.boolValue },
                                        set: { v in model.setFormBool(field: f, on: v) }
                                    ))
                                } else if f.kind == L("Chữ") || f.kind == L("Chọn") {
                                    TextField(L("Giá trị"), text: Binding(
                                        get: { f.textValue },
                                        set: { v in model.setFormText(field: f, value: v) }
                                    ))
                                    .textFieldStyle(.roundedBorder)
                                } else {
                                    Text(f.textValue)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button(L("Tới trang")) { model.goToPage(f.pageIndex) }
                                    .buttonStyle(.link)
                            }
                        }
                    }
                }

                if let notice = model.annotateNotice {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .frame(minWidth: 600)
        .onAppear { model.refreshFormFields() }
    }
}

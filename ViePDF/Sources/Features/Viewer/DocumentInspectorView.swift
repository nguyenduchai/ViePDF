import AppKit
import SwiftUI

struct DocumentInspectorView: View {
    @Bindable var model: ViewerViewModel
    @State private var draftText = ""
    @State private var replaceImage = false
    var body: some View {
        VStack(spacing: 0) {
            if showsDocument {
                documentCard
            } else {
                HStack {
                    Label(title, systemImage: model.task.icon).font(.headline)
                    Spacer()
                }.padding(.horizontal, Space.m).padding(.vertical, Space.s)
                Divider()
            }
            // Grouped form: labels on the left, values on the right, one section per concern.
            Form {
                if model.selectedAnnotation != nil { selectedObject.disabled(!model.canEdit) } else {
                    switch model.task {
                    case .read: documentDetails
                    case .ocr: Section { ocr }
                    case .forms: Section { formsAndSignatures }.disabled(!model.canEdit)
                    case .protect: Section { protection }
                    default: Section { annotation }
                    }
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
        }
        .fileImporter(isPresented: $replaceImage, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { model.importObjectImage(url, replacing: true) }
            else if case .failure(let error) = result { model.errorMessage = error.localizedDescription }
        }
        .onAppear { draftText = model.selectedContents }
        .onChange(of: model.selectedAnnotation) { _, _ in draftText = model.selectedContents }
        .onChange(of: model.selectedContents) { _, text in draftText = text }
    }

    private var showsDocument: Bool { model.selectedAnnotation == nil && model.task == .read }

    private var fileValues: URLResourceValues? {
        try? model.session.url?.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
    }

    /// File tile, name and “PDF · pages · size”, like a Finder info header.
    private var documentCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "doc").font(.system(size: 20, weight: .medium)).foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(model.session.isWorkingCopy ? Color.accentColor : Color(nsColor: .systemGray),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(model.session.url?.lastPathComponent ?? "PDF").font(.system(size: 14, weight: .semibold))
                    .lineLimit(2).truncationMode(.middle)
                Text(cardSubtitle).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.l).padding(.top, Space.m).padding(.bottom, Space.xs)
        .accessibilityElement(children: .combine)
    }

    private var cardSubtitle: String {
        var parts = ["PDF", L("%@ trang", String(describing: model.pageCount))]
        if let size = fileValues?.fileSize { parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)) }
        return parts.joined(separator: " · ")
    }

    /// Source state, location, date and protection, with the actions that
    /// used to sit behind the toolbar title.
    @ViewBuilder private var documentDetails: some View {
        Section {
            LabeledContent(L("Trạng thái"), value: model.sourceStatusText)
            if let folder = model.session.url?.deletingLastPathComponent().lastPathComponent, !folder.isEmpty {
                LabeledContent(L("Vị trí"), value: folder)
            }
            if let date = fileValues?.contentModificationDate {
                LabeledContent(L("Ngày sửa"), value: date.formatted(date: .abbreviated, time: .shortened))
            }
            LabeledContent(L("Bảo vệ"), value: model.session.document?.isEncrypted == true ? L("Có mật khẩu") : L("Không mật khẩu"))
        }
        Section {
            if !model.session.isWorkingCopy {
                Button(L("Tạo bản làm việc để chỉnh sửa…")) { model.presentWorkingCopy() }
                    .buttonStyle(.borderedProminent).disabled(!model.canStartReadWork)
            }
            if let url = model.session.url {
                Button(L("Hiện trong Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
    }

    private var title: String {
        if model.selectedAnnotation != nil { return L("Thuộc tính chú thích") }
        return model.task == .ocr ? L("Trích xuất văn bản") : model.task.title
    }

    private func valueText(_ text: String) -> some View {
        Text(text).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
    }

    @ViewBuilder private var selectedObject: some View {
        let refs = model.selectedObjects
        let types = Set(refs.map { $0.annotation.type ?? "" })
        let allFields = refs.allSatisfy { EditableFormService.isField($0.annotation) }
        Section(L("Đối tượng")) {
            LabeledContent(L("Đã chọn"), value: refs.count > 1 ? L("%@ đối tượng đã chọn" , String(describing: refs.count)) : L("Trang %@" , String(describing: (model.selectedAnnotation?.pageIndex ?? 0) + 1)))
            if let image = model.selectedImage {
                LabeledContent(L("Xoay"), value: "\(image.angle)°")
                HStack {
                    Button(L("Xoay 90°"), systemImage: "rotate.right") { model.rotateSelectedImage() }
                    Button(L("Thay ảnh…"), systemImage: "photo") { replaceImage = true }
                }
            }
        }
        if !allFields {
            Section(L("Hình thức")) {
                if model.selectedImage == nil {
                    ColorPicker(L("Màu"), selection: Binding(get: { model.annotationColor }, set: {
                        model.annotationColor = $0
                        model.changeSelectedStyle(color: NSColor($0)); model.deferPropertyCommit()
                    }), supportsOpacity: false)
                }
                if !types.isDisjoint(with: ["Square", "Circle"]) {
                    ColorPicker(L("Màu nền"), selection: Binding(get: { model.objectFill }, set: { model.changeSelectedStyle(fill: NSColor($0)); model.deferPropertyCommit() }), supportsOpacity: false)
                    Button(L("Không tô nền")) { model.changeSelectedStyle(fill: .clear); model.commitObjectEdit() }
                }
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack { Text(L("Độ đậm")); Spacer(); valueText("\(Int((model.objectOpacity * 100).rounded()))%") }
                    Slider(value: Binding(get: { model.objectOpacity }, set: { model.changeSelectedStyle(opacity: $0) }), in: 0.05...1, onEditingChanged: { editing in
                        if editing { model.beginObjectEdit() } else { model.commitObjectEdit() }
                    }).labelsHidden()
                }
                if !types.isDisjoint(with: ["Ink", "Square", "Circle"]) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack { Text(L("Độ dày")); Spacer(); valueText(String(format: "%.1f pt", model.objectLineWidth)) }
                        Slider(value: Binding(get: { model.objectLineWidth }, set: { model.changeSelectedStyle(width: $0) }), in: 0.5...20, onEditingChanged: { editing in
                            if editing { model.beginObjectEdit() } else { model.commitObjectEdit() }
                        }).labelsHidden()
                    }
                }
            }
        }
        if model.selectedTypeName == "FreeText", refs.count == 1 {
            Section(L("Chữ")) {
                Picker(L("Font"), selection: Binding(get: { model.objectFontName }, set: { model.changeSelectedStyle(fontName: $0); model.deferPropertyCommit() })) {
                    ForEach(Array(Set(["Helvetica", "Times", "Courier", "Arial", model.objectFontName])).sorted(), id: \.self) { Text($0.hasPrefix(".") ? L("Hệ thống") : $0).tag($0) }
                }
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack { Text(L("Cỡ chữ")); Spacer(); valueText("\(Int(model.objectFontSize)) pt") }
                    Slider(value: Binding(get: { model.objectFontSize }, set: { model.changeSelectedStyle(fontSize: $0) }), in: 8...72, step: 1, onEditingChanged: { editing in
                        if editing { model.beginObjectEdit() } else { model.commitObjectEdit() }
                    }).labelsHidden()
                }
            }
        }
        if ["FreeText", "Text"].contains(model.selectedTypeName ?? ""), refs.count == 1 {
            Section {
                TextEditor(text: $draftText).frame(minHeight: 100)
                    .onChange(of: draftText) { _, text in model.previewSelectedText(text) }
            } header: { Text(L("Nội dung")) } footer: {
                Text(L("Bấm đúp trên trang để nhập trực tiếp. ⌘↩ kết thúc, Esc hủy lượt sửa.")).font(.caption).foregroundStyle(.secondary)
            }
        }
        Section {
            HStack {
                Button(L("Bỏ chọn")) { model.commitObjectEdit(); model.selectedAnnotation = nil; model.objectSelection = [] }
                Spacer()
                Button(L("Xóa"), systemImage: "trash", role: .destructive) { model.deleteSelected() }.help(L("Xóa đối tượng"))
            }
        } footer: {
            Text(L("Kéo thân để di chuyển; kéo tay nắm để đổi kích thước. ⌘ bấm để chọn nhiều.")).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var annotation: some View {
        if model.selectedAnnotation != nil {
            EmptyView()
        } else {
            if model.placeTool != .image {
            ColorPicker(model.inkDrawingEnabled ? L("Màu nét") : L("Màu chú thích"), selection: model.inkDrawingEnabled ? $model.inkColor : $model.annotationColor)
            }
            if model.placeTool == .image {
                Text(L("Kéo để đặt ảnh theo tỷ lệ gốc. Sau khi đặt, chọn ảnh để đổi cỡ, xoay, thay ảnh hoặc chỉnh độ đậm.")).font(.caption)
            } else if model.erasing {
                Text(L("Cỡ tẩy: %@ pt" , String(describing: Int(model.eraserRadius))))
                Slider(value: $model.eraserRadius, in: 3...40, step: 1)
                Text(model.eraseWholeStroke ? L("Chạm nét để xóa cả nét.") : L("Kéo để tẩy một đoạn nét; phần còn lại vẫn là vector.")).font(.caption)
            } else if model.lassoEnabled {
                Text(L("Khoanh vùng nét hoặc hình để chọn nhiều; sau đó chọn công cụ Chọn để di chuyển/resize.")).font(.caption)
            } else if model.inkDrawingEnabled {
                Text(L("Độ dày: %@ pt" , String(describing: Int(model.inkLineWidth))))
                Slider(value: $model.inkLineWidth, in: 1...10, step: 1)
                Text(L("Vẽ trực tiếp lên trang; cuộn chuột hoặc trackpad để di chuyển.")).font(.caption).foregroundStyle(.secondary)
            } else if model.placeTool == .note || model.placeTool == .text {
                Text(L("Nội dung mới")).fontWeight(.medium)
                TextEditor(text: $model.annotationText).frame(minHeight: 100).border(Color.secondary.opacity(0.2))
                Text(L("Bấm vào vị trí trên trang để đặt. Đặt xong có thể kéo và sửa ngay.")).font(.caption).foregroundStyle(.secondary)
            } else if model.placeTool != nil {
                Text(L("Kéo trên trang để tạo hình; Shift để giữ tỷ lệ.")).font(.caption).foregroundStyle(.secondary)
            } else {
                Text(L("Chọn chữ trên trang rồi bấm Đánh dấu.")).foregroundStyle(.secondary)
                Button(L("Đánh dấu đoạn đã chọn")) { model.highlightSelection() }.disabled(!model.hasTextSelection)
            }
        }
        if model.placeTool != nil { Toggle(L("Giữ công cụ sau khi đặt"), isOn: $model.keepObjectTool) }
    }

    private var ocr: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Picker(L("Ngôn ngữ"), selection: $model.ocrLanguage) {
                ForEach(OCRLanguage.allCases) { language in Text(language.title).tag(language) }
            }
            Text(L("Kết quả trang %@" , String(describing: model.currentPageIndex + 1))).fontWeight(.medium)
            if model.ocrRunning {
                ProgressView(value: model.ocrProgress)
                Button(L("Hủy nhận dạng")) { model.cancelOCR() }
            }
            TextEditor(text: Binding(get: { model.ocrTextByPage[model.currentPageIndex] ?? "" }, set: { model.ocrTextByPage[model.currentPageIndex] = $0 }))
                .frame(minHeight: 230).border(Color.secondary.opacity(0.2))
            Button(L("Sao chép văn bản"), systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(model.ocrTextByPage[model.currentPageIndex] ?? "", forType: .string)
            }.disabled((model.ocrTextByPage[model.currentPageIndex] ?? "").isEmpty)
            Button(L("Tạo PDF tìm kiếm được…")) { model.showSearchableOCRSheet = true }
            Text(L("Dùng PDF tìm kiếm được để nhận dạng theo vị trí và thêm lớp chữ ẩn.")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var formsAndSignatures: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text(L("Chữ ký đã lưu")).fontWeight(.medium)
            if model.signatures.items.isEmpty {
                Text(L("Chưa có mẫu chữ ký.")).foregroundStyle(.secondary)
            } else {
                Picker(L("Cỡ chữ ký"), selection: $model.signatureSizePreset) {
                    Text(L("Nhỏ")).tag(0); Text(L("Vừa")).tag(1); Text(L("Lớn")).tag(2)
                }
                ForEach(model.signatures.items) { signature in
                    Button(signature.name, systemImage: "signature") { model.armSignature(id: signature.id) }
                }
                Text(L("Chọn mẫu rồi bấm vị trí trên trang. Đây là mẫu chữ ký vẽ, không phải ký số bằng chứng thư.")).font(.caption).foregroundStyle(.secondary)
            }
            Button(L("Tạo / quản lý mẫu…")) { model.showSignatureSheet = true }
            Divider()
            Text(L("Biểu mẫu · %@ trường" , String(describing: model.formFields.count))).fontWeight(.medium)
            if model.formFields.isEmpty {
                Text(L("PDF này không có trường biểu mẫu để điền.")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(model.formFields, id: \.key) { field in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(field.name).lineLimit(2)
                        Spacer()
                        Button("\(field.pageIndex + 1)") { model.goToPage(field.pageIndex) }.buttonStyle(.link).help(L("Tới trang"))
                    }
                    if field.kind == "Tick" {
                        Toggle(L("Đánh dấu"), isOn: Binding(get: { field.boolValue }, set: { model.setFormBool(field: field, on: $0) }))
                    } else if field.kind == L("Chữ") || field.kind == L("Chọn") {
                        TextField(L("Giá trị"), text: Binding(get: { field.textValue }, set: { model.setFormText(field: field, value: $0) }), prompt: Text(L("Giá trị"))).textFieldStyle(.roundedBorder).labelsHidden()
                    } else { Text(L("Loại trường này chưa được hỗ trợ chỉnh sửa.")).font(.caption).foregroundStyle(.secondary) }
                }.padding(.vertical, 4)
            }
        }.onAppear { model.refreshFormFields() }
    }

    private var protection: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text(L("Xuất PDF có mật khẩu")).fontWeight(.medium)
            SecureField(L("Mật khẩu mở file"), text: $model.encryptUserPassword, prompt: Text(L("Mật khẩu mở file"))).textFieldStyle(.roundedBorder).labelsHidden()
            SecureField(L("Mật khẩu chủ (tùy chọn)"), text: $model.encryptOwnerPassword, prompt: Text(L("Mật khẩu chủ (tùy chọn)"))).textFieldStyle(.roundedBorder).labelsHidden()
            Button(L("Xuất bản mã hóa…")) { model.exportEncrypted() }.disabled(model.encryptUserPassword.isEmpty)
            Divider()
            Text(L("Che nội dung")).fontWeight(.medium)
            TextField(L("Từ cần che"), text: $model.searchText, prompt: Text(L("Từ cần che"))).textFieldStyle(.roundedBorder).labelsHidden()
            Button(L("Đánh dấu vùng che")) { model.redactSearchResults() }.disabled(!model.canEdit || model.searchText.isEmpty)
            Text(L("%@ trang có vùng che" , String(describing: model.redactedPages.count))).foregroundStyle(.secondary)
            Button(L("Xuất bản sao đã che…")) { model.exportRedactedCopy() }.disabled(model.redactedPages.isEmpty)
            Text(L("Bản chia sẻ chuyển toàn bộ trang thành ảnh, loại lớp chữ, form, mục lục và dữ liệu ẩn. Không còn tìm chữ hay chỉnh đối tượng. Vùng phủ trong bản làm việc vẫn có thể xóa.")).font(.caption).foregroundStyle(.secondary)
        }
    }
}

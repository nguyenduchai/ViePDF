import AppKit
import SwiftUI

/// Sheet chú thích: chọn công cụ, màu, nội dung rồi thêm vào trang hiện tại.
struct AnnotateToolbarView: View {
    @Bindable var model: ViewerViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: L("Chú thích"), icon: "highlighter", subtitle: L("Trang %@/%@" , String(describing: model.currentPageIndex + 1), String(describing: max(model.pageCount, 1))))

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker(L("Công cụ"), selection: $model.annotationTool) {
                                ForEach(AnnotationTool.allCases) { tool in
                                    Label(tool.title, systemImage: tool.icon)
                                        .tag(tool)
                                        .help(tool.title)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelStyle(.iconOnly)
                            HStack {
                                ColorPicker(L("Màu"), selection: $model.annotationColor)
                                if model.annotationTool == .signature {
                                    TextField(L("Tên chữ ký"), text: $model.signatureName)
                                        .textFieldStyle(.roundedBorder)
                                } else if model.annotationTool == .note || model.annotationTool == .text {
                                    TextField(L("Nội dung"), text: $model.annotationText)
                                        .textFieldStyle(.roundedBorder)
                                } else if model.annotationTool == .redact {
                                    TextField(L("Từ cần che đen"), text: $model.searchText)
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit { model.runAnnotateAction() }
                                }
                            }
                            HStack {
                                Button(L("Thêm vào trang")) { model.runAnnotateAction() }
                                    .buttonStyle(.borderedProminent)
                                if let notice = model.annotateNotice {
                                    Text(notice)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                    } label: {
                        Label(L("Công cụ"), systemImage: "wrench.and.screwdriver")
                    }

                    if model.selectedAnnotation != nil {
                        GroupBox {
                            VStack(alignment: .leading, spacing: 8) {
                                if model.selectedTypeName == "FreeText" || model.selectedTypeName == "Text" {
                                    Text(L("Hiện tại: %@" , String(describing: model.selectedContents)))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    HStack {
                                        TextField(L("Nội dung mới"), text: $model.annotationText)
                                            .textFieldStyle(.roundedBorder)
                                            .onSubmit {
                                                model.setSelectedText(model.annotationText)
                                                model.annotationText = ""
                                            }
                                        Button(L("Đổi chữ")) {
                                            model.setSelectedText(model.annotationText)
                                            model.annotationText = ""
                                        }
                                    }
                                }
                                HStack {
                                    ColorPicker(L("Màu"), selection: Binding(
                                        get: { model.annotationColor },
                                        set: { c in
                                            model.annotationColor = c
                                            model.setSelectedColor(NSColor(c))
                                        }
                                    ))
                                    Button(L("Xóa chú thích này"), role: .destructive) {
                                        model.deleteSelected()
                                    }
                                    Spacer()
                                    Button(L("Bỏ chọn")) { model.selectedAnnotation = nil }
                                        .buttonStyle(.link)
                                }
                                Text(L("Đổi màu áp dụng ngay (có undo). Bấm ra ngoài để chọn cái khác."))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } label: {
                            Label(L("Đang chọn để sửa (%@)" , String(describing: model.selectedTypeName ?? "?")), systemImage: "cursorarrow")
                        }
                    }

                    GroupBox {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("Chọn loại rồi bấm trực tiếp lên vị trí muốn đặt trong trang. Đặt xong kéo để di chuyển, bấm để sửa."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack {
                                ForEach(ViewerViewModel.placeableTools) { tool in
                                    Button(tool.title, systemImage: tool.icon) {
                                        model.armPlace(tool)
                                    }
                                }
                            }
                        }
                    } label: {
                        Label(L("Chèn tại điểm bấm"), systemImage: "mappin.circle")
                    }

                    GroupBox {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("Chọn công cụ Che đen, gõ từ rồi Thêm — sau đó Đốt để chữ mất hẳn (ảnh thay trang). Undo được tới khi lưu file."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button(L("Đốt %@ trang đã che" , String(describing: model.redactedPages.count)), role: .destructive) {
                                model.burnRedactedPages()
                            }
                            .disabled(model.redactedPages.isEmpty)
                        }
                    } label: {
                        Label(L("Che đen vĩnh viễn (%@ trang)" , String(describing: model.redactedPages.count)), systemImage: "eye.slash.fill")
                    }

                    GroupBox {
                        if model.pageAnnotations.isEmpty {
                            Text(L("Chưa có chú thích nào trên trang này."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(model.pageAnnotations) { ann in
                                HStack {
                                    Text(ann.typeName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(width: 90, alignment: .leading)
                                    Text(ann.contents.isEmpty ? L("(không chữ)") : ann.contents)
                                        .lineLimit(1)
                                    Spacer()
                                    Button(L("Xóa"), role: .destructive) {
                                        model.removeAnnotation(id: ann.id)
                                    }
                                    .buttonStyle(.link)
                                }
                                Divider()
                            }
                        }
                    } label: {
                        Label(L("Đã có trên trang (%@)" , String(describing: model.pageAnnotations.count)), systemImage: "list.bullet")
                    }
                }
                .padding()
            }
        }
        .frame(minWidth: 540)
        .onAppear { model.refreshAnnotations() }
    }
}

/// Đầu sheet thống nhất: icon + tiêu đề + phụ đề + nút Đóng.
struct SheetHeader: View {
    let title: String
    let icon: String
    var subtitle: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.headline)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(L("Đóng (Esc)"))
                .accessibilityLabel(L("Đóng %@" , String(describing: title)))
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
            Divider()
        }
    }
}

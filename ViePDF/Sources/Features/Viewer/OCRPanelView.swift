import SwiftUI

/// Sheet OCR: nhận dạng trang hiện tại hoặc toàn bộ bằng Vision.
struct OCRPanelView: View {
    @Bindable var model: ViewerViewModel

    var currentText: String {
        model.ocrTextByPage[model.currentPageIndex] ?? ""
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: L("Nhận dạng chữ"), icon: "text.viewfinder", subtitle: L("Trang %@/%@" , String(describing: model.currentPageIndex + 1), String(describing: max(model.pageCount, 1))))

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    GroupBox {
                        Picker(L("Ngôn ngữ"), selection: $model.ocrLanguage) {
                            ForEach(OCRLanguage.allCases) { lang in
                                Text(lang.title).tag(lang)
                            }
                        }
                        .pickerStyle(.segmented)
                    } label: {
                        Label(L("Ngôn ngữ"), systemImage: "globe")
                    }

                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Button(L("Nhận dạng trang này")) { model.recognizeCurrentPage() }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(model.ocrRunning || model.pageCount == 0)
                                Button(L("Nhận dạng toàn bộ")) { model.recognizeAllPages() }
                                    .disabled(model.ocrRunning || model.pageCount == 0)
                                if model.ocrRunning {
                                    Button(L("Hủy"), role: .cancel) { model.cancelOCR() }
                                    ProgressView(value: model.ocrProgress)
                                        .frame(width: 120)
                                }
                                Spacer()
                            }
                            TextEditor(text: Binding(
                                get: { currentText },
                                set: { model.ocrTextByPage[model.currentPageIndex] = $0 }
                            ))
                            .font(.body.monospaced())
                            .border(Color.secondary.opacity(0.3))
                            .frame(minHeight: 200)
                            HStack {
                                Button(L("Sao chép")) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(currentText, forType: .string)
                                }
                                .disabled(currentText.isEmpty)
                                if let notice = model.annotateNotice {
                                    Text(notice)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                    } label: {
                        Label(L("Kết quả"), systemImage: "doc.plaintext")
                    }
                }
                .padding()
            }
        }
        .frame(minWidth: 580)
    }
}

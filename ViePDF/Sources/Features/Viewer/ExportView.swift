import SwiftUI

/// Trung tâm xuất: PDF (thường/mã hóa/tối ưu/nén) + ảnh (phạm vi/định dạng/cỡ).
struct ExportView: View {
    @Bindable var model: ViewerViewModel
    @State private var quality: CompressQuality = CompressQuality(
        rawValue: UserDefaults.standard.string(forKey: "defaultQuality") ?? ""
    ) ?? .medium
    @State private var imageFormat: DocumentProcessor.ImageFormat = DocumentProcessor.ImageFormat(
        rawValue: UserDefaults.standard.string(forKey: "defaultImageFormat") ?? ""
    ) ?? .png
    @State private var scope: ViewerViewModel.ImageScope = .all
    @State private var scale: Double = 1.5
    @State private var splitFrom = 1
    @State private var splitTo = 1

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: L("Xuất"), icon: "square.and.arrow.up", subtitle: L("%@ trang" , String(describing: model.pageCount)))

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {

            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(L("Gộp chú thích vào trang khi xuất"), isOn: $model.flattenAnnotations)
                    HStack {
                        Button(L("Xuất PDF…")) { model.exportFlattened() }
                        Button(L("Xuất tối ưu ảnh…")) { model.exportOptimized() }
                    }
                    HStack {
                        SecureField(L("Mật khẩu người dùng"), text: $model.encryptUserPassword)
                            .textFieldStyle(.roundedBorder)
                        SecureField(L("Mật khẩu chủ (trống = dùng chung)"), text: $model.encryptOwnerPassword)
                            .textFieldStyle(.roundedBorder)
                        Button(L("Xuất mã hóa…")) { model.exportEncrypted() }
                    }
                }
            } label: {
                Label(L("File PDF"), systemImage: "doc.richtext")
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Picker(L("Mức"), selection: $quality) {
                        ForEach(CompressQuality.allCases) { q in
                            Text(q.title).tag(q)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(model.compressRunning)
                    HStack {
                        if model.compressRunning {
                            ProgressView(value: model.compressProgress)
                                .frame(width: 160)
                            Button(L("Hủy"), role: .cancel) { model.cancelWork() }
                        } else {
                            Button(L("Nén & lưu…")) { model.compressAndSave(quality: quality) }
                                .disabled(model.pageCount == 0)
                        }
                        if let info = model.lastCompressInfo {
                            Text(info)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } label: {
                Label(L("Nén render (cho PDF scan)"), systemImage: "arrow.down.doc")
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Picker(L("Phạm vi"), selection: $scope) {
                            ForEach(ViewerViewModel.ImageScope.allCases) { s in
                                Text(s.title).tag(s)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 260)
                        Picker(L("Định dạng"), selection: $imageFormat) {
                            Text("PNG").tag(DocumentProcessor.ImageFormat.png)
                            Text("JPEG").tag(DocumentProcessor.ImageFormat.jpeg)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 160)
                    }
                    .disabled(model.exportRunning)
                    HStack {
                        if scope == .range {
                            Stepper(L("Từ: %@" , String(describing: splitFrom)), value: $splitFrom, in: 1...max(model.pageCount, 1))
                            Stepper(L("Đến: %@" , String(describing: splitTo)), value: $splitTo, in: 1...max(model.pageCount, 1))
                        }
                        HStack {
                            Text(L("Cỡ"))
                            Slider(value: $scale, in: 0.5...3, step: 0.5)
                                .frame(width: 100)
                            Text("\(scale, specifier: "%.1f")x")
                                .monospacedDigit()
                        }
                    }
                    .disabled(model.exportRunning)
                    HStack {
                        if model.exportRunning {
                            ProgressView(value: model.exportProgress)
                                .frame(width: 160)
                            Button(L("Hủy"), role: .cancel) { model.cancelWork() }
                        } else {
                            Button(L("Xuất ảnh…")) {
                                model.exportImagesCustom(
                                    scope: scope, from: splitFrom, to: splitTo,
                                    format: imageFormat, scale: scale
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.pageCount == 0)
                        }
                    }
                    Text(L("Mở thư mục chứa ảnh sau khi xong. Hủy giữa chừng không mất file gốc."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } label: {
                Label(L("Xuất ảnh"), systemImage: "photo")
            }

            if let notice = model.annotateNotice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
                }
                .padding()
            }
        }
        .frame(minWidth: 600)
        .sheet(isPresented: $model.showCompressionPreview) { CompressionPreviewView(model: model) }
        .onAppear {
            splitFrom = 1
            splitTo = max(model.pageCount, 1)
        }
    }
}

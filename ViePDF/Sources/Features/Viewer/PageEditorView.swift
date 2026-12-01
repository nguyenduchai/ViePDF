import SwiftUI
import UniformTypeIdentifiers

/// Sheet xử lý cấu trúc trang: sắp xếp, chèn, tách, gộp + watermark.
/// (Nén/xuất/mã hóa nằm ở sheet Xuất.)
struct PageEditorView: View {
    @Bindable var model: ViewerViewModel
    @State private var showMerger = false
    @State private var splitFrom = 1
    @State private var splitTo = 1

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: L("Xử lý trang"), icon: "doc.on.doc", subtitle: L("%@ trang" , String(describing: model.pageCount)))

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    GroupBox {
                        HStack {
                            Button(L("Lên"), systemImage: "arrow.up") { model.moveCurrentPageUp() }
                                .disabled(model.currentPageIndex <= 0)
                            Button(L("Xuống"), systemImage: "arrow.down") { model.moveCurrentPageDown() }
                                .disabled(model.currentPageIndex + 1 >= model.pageCount)
                            Button(L("Xoay phải"), systemImage: "rotate.right") { model.rotateCurrentPageRight() }
                            Button(L("Xóa trang"), systemImage: "trash", role: .destructive) { model.deleteCurrentPage() }
                            Spacer()
                            Button(L("Chèn trang trắng sau"), systemImage: "plus.rectangle") {
                                model.insertBlankAfterCurrent()
                            }
                        }
                    } label: {
                        Label(L("Sắp xếp trang hiện tại (%@)" , String(describing: model.currentPageIndex + 1)), systemImage: "arrow.up.arrow.down")
                    }

                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Button(L("Gộp thêm PDF…"), systemImage: "doc.on.doc") { showMerger = true }
                                Button(L("Xuất trang này thành ảnh"), systemImage: "photo") {
                                    model.exportCurrentPageAsImage()
                                }
                            }
                            HStack {
                                Stepper(L("Từ trang: %@" , String(describing: splitFrom)), value: $splitFrom, in: 1...max(model.pageCount, 1))
                                Stepper(L("Đến trang: %@" , String(describing: splitTo)), value: $splitTo, in: 1...max(model.pageCount, 1))
                                Button(L("Trích & lưu…")) {
                                    model.extractPages(from: min(splitFrom, splitTo), to: max(splitFrom, splitTo))
                                }
                                .disabled(model.pageCount == 0)
                            }
                        }
                    } label: {
                        Label(L("Gộp / trích khoảng trang"), systemImage: "doc.on.doc.fill")
                    }

                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L("Nắn 4 góc tài liệu chụp nghiêng thành trang thẳng. Trang cắt thành ảnh (undo được)."))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button(L("Bắt đầu cắt phối cảnh…"), systemImage: "crop") {
                                model.startCrop()
                            }
                            .disabled(model.pageCount == 0)
                        }
                    } label: {
                        Label(L("Cắt phối cảnh"), systemImage: "crop")
                    }

                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                TextField(L("Chữ watermark"), text: $model.watermarkText)
                                    .textFieldStyle(.roundedBorder)
                                Picker(L("Vị trí"), selection: $model.watermarkPosition) {
                                    ForEach(SignaturePosition.allCases) { p in
                                        Text(p.title).tag(p)
                                    }
                                }
                                .frame(width: 150)
                            }
                            HStack {
                                HStack {
                                    Text(L("Mờ"))
                                    Slider(value: $model.watermarkOpacity, in: 0.05...0.6)
                                        .frame(width: 100)
                                }
                                HStack {
                                    Text(L("Cỡ"))
                                    Slider(value: $model.watermarkFontSize, in: 24...96, step: 4)
                                        .frame(width: 100)
                                    Text("\(Int(model.watermarkFontSize))")
                                        .monospacedDigit()
                                }
                                Toggle(L("Tất cả trang"), isOn: $model.watermarkAllPages)
                            }
                            Button(L("Đóng watermark")) { model.applyWatermark() }
                                .buttonStyle(.borderedProminent)
                                .disabled(model.pageCount == 0)
                        }
                    } label: {
                        Label(L("Watermark"), systemImage: "textformat")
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
        .frame(minWidth: 580)
        .fileImporter(
            isPresented: $showMerger,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: true
        ) { result in
            if case let .success(urls) = result {
                model.mergePDFs(urls: urls)
            }
        }
        .onAppear {
            splitFrom = 1
            splitTo = max(model.pageCount, 1)
        }
    }
}

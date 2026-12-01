import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SplitPDFView: View {
    @Bindable var model: ViewerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var mode: SplitPDFMode = .eachPage
    @State private var pagesPerFile = 1
    @State private var ranges = ""
    @State private var chooseFolder = false

    private var plan: Result<[[Int]], Error> {
        Result { try PageOperations.splitGroups(mode: mode, count: model.pageCount,
            pagesPerFile: pagesPerFile, ranges: ranges, selected: model.actionPageIndices) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(title: L("Tách PDF"), icon: "scissors", subtitle: L("%@ trang" , String(describing: model.pageCount)))
            Picker(L("Cách tách"), selection: $mode) {
                ForEach(SplitPDFMode.allCases) { Text($0.title).tag($0) }
            }
            if mode == .everyCount {
                TextField(L("Số trang mỗi PDF"), value: $pagesPerFile, format: .number)
                    .textFieldStyle(.roundedBorder)
            }
            if mode == .customRanges {
                TextField(L("Ví dụ: 1-3; 4-6; 7,9"), text: $ranges).textFieldStyle(.roundedBorder)
                Text(L("Dấu ; chia các PDF. Dấu , chọn nhiều trang trong cùng một PDF."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if mode == .selectedPages {
                Text(L("Trang đã chọn: %@" , String(describing: model.actionPageIndices.map { String($0 + 1) }.joined(separator: ", "))))
                    .font(.caption).foregroundStyle(.secondary)
            }
            switch plan {
            case .success(let groups):
                Text(L("Sẽ tạo %@ tệp PDF trong một thư mục kết quả mới." , String(describing: groups.count)))
            case .failure(let error):
                Text(error.localizedDescription).foregroundStyle(.orange).font(.caption)
            }
            Text(L("Các trang và chú thích được sao chép; tài liệu đang mở được giữ nguyên."))
                .font(.caption).foregroundStyle(.secondary)
            if let error = model.pageOperationError { Text(error).font(.caption).foregroundStyle(.red) }
            if model.exportRunning { ProgressView(value: model.exportProgress) }
            HStack {
                Button(model.exportRunning ? L("Hủy tách") : L("Hủy"), role: .cancel) {
                    if model.exportRunning { model.cancelWork() } else { dismiss() }
                }
                Spacer()
                Button(L("Chọn thư mục và tách…")) { chooseFolder = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canStartReadWork || (try? plan.get()) == nil)
                    .accessibilityIdentifier("pages.split.export")
            }
        }.padding(Space.xl).frame(minWidth: SheetSize.small.minWidth, idealWidth: 520)
        .disabled(model.compressRunning)
        .fileImporter(isPresented: $chooseFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result, case .success(let groups) = plan {
                model.splitPDF(groups: groups, into: url)
            } else if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                model.pageOperationError = error.localizedDescription
            }
        }
        .onDisappear { if model.exportRunning { model.cancelWork() } }
        .onAppear { model.pageOperationError = nil }
    }
}

struct InsertPagesView: View {
    @Bindable var model: ViewerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var source: PageInsertionSource
    @State private var position: PageInsertionPosition = .afterCurrent
    @State private var atPage = 1
    @State private var pdfURL: URL?
    @State private var pdfRange = ""
    @State private var sourcePassword = ""
    @State private var images: [URL] = []
    @State private var layout: ImagePDFLayout = .a4Portrait
    @State private var margin = 24.0
    @State private var choosePDF = false
    @State private var chooseImages = false

    init(model: ViewerViewModel) {
        self.model = model
        _source = State(initialValue: model.pageInsertionSource)
    }

    private var insertionIndex: Int {
        position.index(current: model.currentPageIndex, count: model.pageCount, page: atPage)
    }
    private var ready: Bool {
        model.canStartPageOperation && (0...model.pageCount).contains(insertionIndex)
            && (source == .pdf ? pdfURL != nil : !images.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetHeader(title: L("Chèn trang"), icon: "plus.rectangle.on.rectangle",
                        subtitle: L("Tài liệu hiện có %@ trang" , String(describing: model.pageCount)))
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Picker(L("Nguồn"), selection: $source) {
                        ForEach(PageInsertionSource.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                    if source == .pdf {
                        HStack {
                            Text(pdfURL?.lastPathComponent ?? L("Chưa chọn PDF")).lineLimit(1)
                            Spacer()
                            Button(L("Chọn PDF…")) { choosePDF = true }
                        }
                        TextField(L("Trang nguồn: để trống lấy tất cả; ví dụ 1-3,5"), text: $pdfRange)
                            .textFieldStyle(.roundedBorder)
                        SecureField(L("Mật khẩu PDF nguồn (nếu có)"), text: $sourcePassword)
                            .textFieldStyle(.roundedBorder)
                    } else {
                        HStack {
                            Text(L("%@ ảnh · mỗi ảnh thành một trang" , String(describing: images.count)))
                            Spacer()
                            Button(L("Thêm ảnh…")) { chooseImages = true }
                        }
                        ForEach(Array(images.enumerated()), id: \.offset) { index, url in
                            HStack {
                                Label("\(index + 1). \(url.lastPathComponent)", systemImage: "photo").lineLimit(1)
                                Spacer()
                                Button(L("Lên"), systemImage: "arrow.up") { images.swapAt(index, index - 1) }
                                    .labelStyle(.iconOnly).disabled(index == 0)
                                Button(L("Xuống"), systemImage: "arrow.down") { images.swapAt(index, index + 1) }
                                    .labelStyle(.iconOnly).disabled(index + 1 == images.count)
                                Button(L("Bỏ ảnh"), systemImage: "xmark") { images.remove(at: index) }.labelStyle(.iconOnly)
                            }
                        }
                        Picker(L("Khổ trang"), selection: $layout) {
                            ForEach(ImagePDFLayout.allCases) { Text($0.title).tag($0) }
                        }
                        Stepper(L("Lề: %@ pt" , String(describing: Int(margin))), value: $margin, in: 0...72, step: 6)
                        Text(L("Ảnh giữ tỉ lệ, căn giữa trên nền trắng và được xoay đúng chiều. Với TIFF/GIF nhiều khung, dùng khung đầu."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Divider()
                    Picker(L("Chèn vào"), selection: $position) {
                        ForEach(PageInsertionPosition.allCases) { Text($0.title).tag($0) }
                    }
                    if position == .atPage {
                        Stepper(L("Trước trang: %@" , String(describing: atPage)), value: $atPage, in: 1...max(1, model.pageCount))
                    }
                    Text(insertionIndex == model.pageCount ? L("Trang mới sẽ nằm cuối tài liệu.")
                         : L("Trang mới sẽ nằm trước trang %@." , String(describing: insertionIndex + 1)))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .disabled(model.exportRunning)
            }.frame(maxHeight: 360)
            if model.exportRunning { ProgressView(value: model.exportProgress) }
            if let error = model.pageOperationError { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Button(model.exportRunning ? L("Hủy chèn") : L("Hủy"), role: .cancel) {
                    if model.exportRunning { model.cancelWork() } else { dismiss() }
                }
                Spacer()
                Button(L("Chèn trang")) {
                    model.insertPages(source: source, pdfURL: pdfURL, range: pdfRange, password: sourcePassword,
                                      imageURLs: images, layout: layout, margin: margin, at: insertionIndex)
                }.buttonStyle(.borderedProminent).disabled(!ready)
                    .accessibilityIdentifier("pages.insert.apply")
            }
        }.padding(Space.xl).frame(minWidth: SheetSize.medium.minWidth)
        .fileImporter(isPresented: $choosePDF, allowedContentTypes: [.pdf]) { result in
            if case .success(let url) = result { pdfURL = url; sourcePassword = ""; pdfRange = "" }
            else if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                model.pageOperationError = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $chooseImages, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { images.append(contentsOf: urls) }
            else if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                model.pageOperationError = error.localizedDescription
            }
        }
        .onDisappear { if model.exportRunning { model.cancelWork() } }
        .onChange(of: source) { _, _ in model.pageOperationError = nil }
        .onChange(of: pdfRange) { _, _ in model.pageOperationError = nil }
        .onChange(of: sourcePassword) { _, _ in model.pageOperationError = nil }
        .onChange(of: pdfURL) { _, _ in model.pageOperationError = nil }
        .onChange(of: images) { _, _ in model.pageOperationError = nil }
    }
}

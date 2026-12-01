import SwiftUI
import PDFKit
import UniformTypeIdentifiers

struct SearchableOCRView: View {
    @Bindable var model: ViewerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var range = ""
    @State private var page = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("OCR · PDF tìm kiếm được")).font(.title2)
            HStack { Toggle(L("Làm thẳng ảnh OCR (±5°)"), isOn: $model.ocrPreprocessing.deskew); Toggle(L("Giảm nhiễu"), isOn: $model.ocrPreprocessing.denoise) }.disabled(model.exportRunning)
            Text(L("Chỉ cải thiện ảnh nhận dạng; giữ hình ảnh trang gốc.")).font(.caption).foregroundStyle(.secondary)
            HStack {
                TextField(L("Trang: 1-3,5"), text: $range).textFieldStyle(.roundedBorder)
                Picker(L("Ngôn ngữ"), selection: $model.ocrLanguage) { ForEach(OCRLanguage.allCases) { Text($0.title).tag($0) } }.frame(width: 200)
            }.disabled(model.exportRunning)
            Text(L("Giữ nội dung trang gốc và bổ sung lớp chữ ẩn đúng vị trí. Bỏ qua trang đã có chữ; chỉnh từng dòng nhận dạng trước khi áp dụng.")).font(.caption).foregroundStyle(.secondary)
            if !model.searchableLines.isEmpty {
                Picker(L("Trang kết quả"), selection: $page) {
                    ForEach(model.searchableLines.keys.sorted(), id: \.self) { Text(L("Trang %@" , String(describing: $0 + 1))).tag($0) }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(model.searchableLines[page] ?? []) { line in
                            TextField(L("Dòng OCR"), text: Binding(get: { model.searchableLines[page]?.first { $0.id == line.id }?.text ?? "" }, set: { text in
                                if let index = model.searchableLines[page]?.firstIndex(where: { $0.id == line.id }) { model.searchableLines[page]?[index].text = text }
                            })).textFieldStyle(.roundedBorder)
                        }
                    }
                }.frame(maxHeight: .infinity)
            } else { ContentUnavailableView(L("Chưa có kết quả"), systemImage: "text.viewfinder", description: Text(L("Chọn phạm vi rồi bấm Nhận dạng."))) }
            if let notice = model.proNotice { Text(notice).font(.caption) }
            if let error = model.proError { Text(error).font(.caption).foregroundStyle(.red) }
            if model.exportRunning { ProgressView(value: model.exportProgress) }
            HStack {
                Button(model.exportRunning ? L("Hủy nhận dạng") : L("Đóng"), role: .cancel) { if model.exportRunning { model.cancelWork() } else { dismiss() } }
                Spacer()
                Button(L("Nhận dạng")) { model.recognizeSearchable(range: range) }.disabled(!model.canStartReadWork)
                if !model.session.isWorkingCopy { Button(L("Tạo bản làm việc…")) { model.presentWorkingCopy() }.disabled(!model.canStartReadWork) }
                Button(L("Áp dụng lớp chữ")) { do { try model.applySearchableOCR() } catch { model.proError = error.localizedDescription } }.buttonStyle(.borderedProminent)
                    .disabled(!model.canStartProWork || !model.searchableLines.values.contains(where: { !$0.isEmpty }))
            }
        }.padding(Space.xl).sheetFrame(.medium)
        .onAppear { range = model.pageCount == 1 ? "1" : "1-\(model.pageCount)"; model.proError = nil; model.proNotice = nil; model.searchableLines = [:]; model.searchableDocument = nil; model.searchableRevision = nil }
        .onChange(of: model.searchableLines.keys.sorted()) { _, keys in if !keys.contains(page) { page = keys.first ?? 0 } }
        .onDisappear { if model.exportRunning { model.cancelWork() } }
    }
}

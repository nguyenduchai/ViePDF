import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class SafeSavePanelDelegate: NSObject, NSOpenSavePanelDelegate {
    let validation: (URL) throws -> Void
    init(validation: @escaping (URL) throws -> Void) { self.validation = validation }
    func panel(_ sender: Any, validate url: URL) throws { try validation(url) }
}

@MainActor
extension ViewerViewModel {
    func createWorkingCopy(to url: URL) throws {
        guard canStartReadWork, !session.isWorkingCopy, !isDirty, finishRealtimeEditing() else { throw DocumentSafetyError.notWorkingCopy }
        let recognizedSource = searchableDocument === session.document && searchableRevision == session.revision
        try session.createWorkingCopy(to: url)
        if recognizedSource { searchableDocument = session.document; searchableRevision = session.revision }
        for index in 0..<pageCount { if let page = session.page(at: index) { ObjectGeometry.restoreStoredStyle(on: page) } }
        objectSelection = []; selectedAnnotation = nil; interaction = .text
        searchSelections = []; searchHits = []; visibleSearchSelection = nil
        refreshAnnotations(); refreshOutline(); refreshFormFields()
        saveNotice = L("Bản làm việc đã sẵn sàng"); annotateNotice = nil
    }
    func presentWorkingCopy(completion: @escaping @MainActor () -> Void = {}) {
        guard canStartReadWork, !session.isWorkingCopy else { return }
        let source = session.url, revision = session.revision
        let panel = NSSavePanel(); panel.allowedContentTypes = [.pdf]
        ExportDirectoryPreference.configure(panel)
        panel.title = L("Tạo bản làm việc")
        panel.nameFieldStringValue = (source?.deletingPathExtension().lastPathComponent ?? "tai-lieu") + "-lam-viec.pdf"
        let delegate = SafeSavePanelDelegate { url in
            try SourceFileProtection.shared.validate(url)
            if FileManager.default.fileExists(atPath: url.path) { throw DocumentSafetyError.existingCopy }
        }
        panel.delegate = delegate
        panel.begin { [self, delegate] response in
            _ = delegate
            guard response == .OK, let url = panel.url else { return }
            do {
                guard session.url == source, session.revision == revision else { throw PageOperationError.documentChanged }
                try createWorkingCopy(to: url)
                ExportDirectoryPreference.remember(url)
                completion()
            } catch { errorMessage = error.localizedDescription }
        }
    }
    func presentDataExport(_ data: Data, type: UTType, name: String, operation: String,
        completion: @escaping @MainActor (Result<URL, Error>?) -> Void = { _ in }) {
        do {
            let context = try session.outputContext()
            let panel = NSSavePanel(); panel.allowedContentTypes = [type]; panel.nameFieldStringValue = name
            ExportDirectoryPreference.configure(panel)
            let delegate = SafeSavePanelDelegate { try context.validate($0) }; panel.delegate = delegate
            panel.begin { [self, delegate] response in
                _ = delegate
                guard response == .OK, let url = panel.url else { completion(nil); return }
                do {
                    try context.write(data, to: url, operation: operation)
                    ExportDirectoryPreference.remember(url)
                    annotateNotice = L("Đã xuất %@." , String(describing: url.lastPathComponent))
                    completion(.success(url))
                } catch { completion(.failure(error)); errorMessage = error.localizedDescription }
            }
        } catch { completion(.failure(error)); errorMessage = error.localizedDescription }
    }
    func writeExport(_ document: PDFDocument, to url: URL, operation: String,
                     options: [PDFDocumentWriteOption: Any] = [:], context: DocumentOutputContext) throws {
        try context.validate(url)
        try FormPDFWriter.write(document, to: url, options: options)
    }
}

/// SwiftUI's fileExporter writes before its completion callback, which is too late
/// to validate a source alias. Use a validated native panel for document outputs.
struct SafeFileExportModifier: ViewModifier {
    @Binding var isPresented: Bool
    let data: Data
    let model: ViewerViewModel
    let type: UTType
    let name: String
    let operation: String
    let completion: (Result<URL, Error>) -> Void
    func body(content: Content) -> some View {
        content.onChange(of: isPresented) { _, shown in
            guard shown else { return }
            model.presentDataExport(data, type: type, name: name, operation: operation) { result in
                isPresented = false
                if let result { completion(result) }
            }
        }
    }
}
extension View {
    func safeFileExporter(isPresented: Binding<Bool>, data: Data, model: ViewerViewModel,
        contentType: UTType, defaultFilename: String, operation: String,
        completion: @escaping (Result<URL, Error>) -> Void) -> some View {
        modifier(SafeFileExportModifier(isPresented: isPresented, data: data, model: model,
            type: contentType, name: defaultFilename, operation: operation, completion: completion))
    }
}

struct CompressionPreviewView: View {
    @Bindable var model: ViewerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Xem trước bản nén scan")).font(.title2)
                Spacer()
                Stepper(L("Trang %@" , String(describing: page + 1)), value: $page, in: 0...max(0, (model.compressionPreviewDocument?.pageCount ?? 1) - 1))
            }
            PDFPagePreview(document: model.compressionPreviewDocument, page: page)
            Text(model.lastCompressInfo ?? "").font(.caption)
            Text(L("Trang được chuyển thành ảnh, mất lớp chữ tìm kiếm và biểu mẫu. Kiểm tra độ rõ trước khi lưu bản mới.")).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(L("Hủy"), role: .cancel) { dismiss() }
                Spacer()
                Button(L("Chọn nơi lưu…")) {
                    do {
                        guard let doc = model.compressionPreviewDocument else { return }
                        model.presentDataExport(try FormPDFWriter.outputData(doc), type: .pdf, name: "tai-lieu-nen.pdf", operation: L("Nén scan"))
                    } catch { model.errorMessage = error.localizedDescription }
                }.buttonStyle(.borderedProminent)
            }
        }.padding(Space.xl).sheetFrame(.medium)
        .onDisappear { model.compressionPreviewDocument = nil }
    }
}

/// One page of a document in an independent copy, for previews.
struct PDFPagePreview: NSViewRepresentable {
    let document: PDFDocument?
    let page: Int
    func makeNSView(context: Context) -> PDFView { let v = PDFView(); v.autoScales = true; v.displayMode = .singlePage; return v }
    func updateNSView(_ view: PDFView, context: Context) {
        // PDFPage.copy shares annotation storage on some macOS releases; serialize for an independent page.
        guard let bytes = document?.page(at: page)?.dataRepresentation else { view.document = nil; return }
        view.document = PDFDocument(data: bytes); view.autoScales = true
    }
}

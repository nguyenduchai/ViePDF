import AppKit
import PDFKit
import SwiftUI

@MainActor
extension ViewerViewModel {
    var canStartProWork: Bool { canEdit && !exportRunning && !compressRunning && !ocrRunning && !saveInProgress }
    var selectedImage: LiveImageAnnotation? { selectedObjects.count == 1 ? selectedObjects.first?.annotation as? LiveImageAnnotation : nil }
    func placementSize(_ tool: AnnotationTool) -> CGSize {
        if tool == .signature { return signatureSize }
        if tool == .image, let pendingImageData {
            let size = EditableImageService.size(pendingImageData), factor = 220 / max(size.width, size.height)
            return CGSize(width: size.width * factor, height: size.height * factor)
        }
        return tool == .note ? CGSize(width: 20, height: 20) : tool == .text ? CGSize(width: 260, height: 44) : CGSize(width: 220, height: 140)
    }
    func importObjectImage(_ url: URL, replacing: Bool = false) {
        guard canEdit, finishRealtimeEditing() else { return }
        let scope = url.startAccessingSecurityScopedResource(); defer { if scope { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try EditableImageService.normalized(Data(contentsOf: url))
            if replacing {
                guard let image = selectedImage else { throw ProPDFError(L("Chọn một ảnh trước khi thay thế.")) }
                beginObjectEdit(label: L("Thay ảnh")); image.imageData = data; touchObjectPreview(); commitObjectEdit()
            } else {
                pendingImageData = data; activateTask(.annotate); selectObjects([])
                interaction = .place(.image); showInspector = true
            }
        } catch { errorMessage = error.localizedDescription }
    }
    func rotateSelectedImage() {
        guard canEdit else { return }
        guard let image = selectedImage else { return }
        beginObjectEdit(label: L("Xoay ảnh"))
        image.angle = (image.angle + 90) % 360
        if let page = selectedObjects.first?.page {
            image.bounds = clampObjectRect(CGRect(x: image.bounds.midX - image.bounds.height/2, y: image.bounds.midY - image.bounds.width/2, width: image.bounds.height, height: image.bounds.width), page: page)
        }
        touchObjectPreview(); commitObjectEdit()
    }
    func recognizeSearchable(range: String) {
        guard canStartReadWork, finishRealtimeEditing(), let doc = session.document else { return }
        do {
            let indices = try PageOperations.pageNumbers(range, count: pageCount)
            guard indices.count <= 500 else { throw ProPDFError(L("Nhận dạng tối đa 500 trang mỗi lượt.")) }
            cancelWork(); let generation = workGeneration, revision = session.revision, languages = ocrLanguage.recognitionLanguages, preprocessing = ocrPreprocessing
            searchableLines = [:]; searchableRevision = nil; searchableDocument = nil
            proError = nil; proNotice = nil; exportRunning = true; exportProgress = 0
            workTask = Task { @MainActor [weak self] in
                guard let self else { return }
                var lines: [Int: [OCRTextLine]] = [:], skipped = 0
                do {
                    for (offset, index) in indices.enumerated() {
                        try Task.checkCancellation()
                        guard self.session.document === doc, self.session.revision == revision else { throw ProPDFError(L("Tài liệu đã đổi; cần nhận dạng lại.")) }
                        guard let page = doc.page(at: index) else { throw ProPDFError(L("Không tìm thấy trang OCR.")) }
                        if SearchableOCRService.hasStoredText(page) { skipped += 1 }
                        else {
                            var recognized: [OCRTextLine]
                            if preprocessing.enabled {
                                let prepared=try await OCRImagePreparation.prepare(SearchableOCRService.render(page),options:preprocessing)
                                recognized=try await OCRService.shared.recognizeLines(imageData:prepared.data,languages:languages,wordBoxes:true)
                                recognized=recognized.compactMap { line in
                                    let bounds=prepared.originalBounds(line.bounds)
                                    guard !bounds.isNull, !bounds.isEmpty else { return nil }
                                    let words=line.words.compactMap { word -> OCRWord? in let box=prepared.originalBounds(word.bounds); return box.isNull || box.isEmpty ? nil : OCRWord(text:word.text,bounds:box) }
                                    return OCRTextLine(id:line.id,text:line.text,bounds:bounds,words:words.count == line.words.count ? words : [])
                                }
                            } else {
                                recognized=try await OCRService.shared.recognizeLines(image:OCRImage(image:SearchableOCRService.renderImage(page)),languages:languages,wordBoxes:true)
                            }
                            lines[index]=recognized
                        }
                        self.exportProgress = Double(offset + 1) / Double(indices.count)
                        await Task.yield()
                    }
                    try Task.checkCancellation()
                    guard generation == self.workGeneration else { return }
                    guard self.session.document === doc, self.session.revision == revision else { throw ProPDFError(L("Tài liệu đã đổi; cần nhận dạng lại.")) }
                    self.searchableLines = lines; self.searchableRevision = revision; self.searchableDocument = doc
                    let count = lines.values.reduce(0) { $0 + $1.count }
                    self.proNotice = L("Nhận dạng %@ dòng trên %@ trang; bỏ qua %@ trang đã có lớp chữ. Sửa từng dòng trước khi áp dụng." , String(describing: count), String(describing: lines.count), String(describing: skipped))
                } catch {
                    guard generation == self.workGeneration else { return }
                    self.proError = error is CancellationError ? L("Đã hủy nhận dạng.") : error.localizedDescription
                }
                self.exportRunning = false; self.workTask = nil
            }
        } catch { proError = error.localizedDescription }
    }
    func applySearchableOCR() throws {
        guard canStartProWork, finishRealtimeEditing(), session.document === searchableDocument,
              session.revision == searchableRevision else { throw ProPDFError(L("Tài liệu đã đổi hoặc chưa nhận dạng; hãy nhận dạng lại.")) }
        let nonempty = searchableLines.filter { !$0.value.isEmpty }
        guard !nonempty.isEmpty else { throw ProPDFError(L("Không có dòng OCR để tạo lớp chữ.")) }
        // Prepare all pages before changing the live document.
        var replacement: [Int: PDFPage] = [:]
        for (index, lines) in nonempty {
            guard let page = session.page(at: index) else { throw ProPDFError(L("Không tìm thấy trang OCR.")) }
            replacement[index] = try SearchableOCRService.searchablePage(page, lines: lines)
        }
        let old = pagesInOrder(), new = old.enumerated().map { replacement[$0.offset] ?? $0.element }
        selectObjects([]); restorePages(new)
        pushUndo(.replacedPages(label: L("Tạo lớp chữ OCR"), old: old, new: new)); docChanged()
        searchableLines = [:]; searchableRevision = nil; searchableDocument = nil
        showSearchableOCRSheet = false
        annotateNotice = L("Đã thêm lớp chữ tìm kiếm trên %@ trang. Lưu PDF để giữ kết quả." , String(describing: replacement.count))
    }
}

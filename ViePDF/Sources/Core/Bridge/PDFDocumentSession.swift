import PDFKit
import SwiftUI

/// PDFDocument/PDFPage của PDFKit KHÔNG thread-safe và KHÔNG Sendable.
/// Mọi truy cập phải ở @MainActor qua session này.
@MainActor
@Observable
final class PDFDocumentSession {
    private(set) var document: PDFDocument?
    private(set) var url: URL?
    private(set) var sourceURL: URL?
    private(set) var sourceSHA256 = ""
    private(set) var isWorkingCopy = false
    private(set) var workingRecord: DocumentWorkingRecord?
    private(set) var safetyNotice: String?
    private var unlockedPassword: String?
    private var expectedWorkingSHA256 = ""
    @ObservationIgnored private var expectedWorkingFingerprint: FileIntegrity.Fingerprint?
    @ObservationIgnored nonisolated(unsafe) private var accessingURL: URL?
    @ObservationIgnored private let preparedPages = NSHashTable<PDFPage>(options: [.weakMemory, .objectPointerPersonality])
    @ObservationIgnored private(set) var preparedPageCount = 0

    deinit { accessingURL?.stopAccessingSecurityScopedResource() }

    /// Định danh phiên để coordinator in đúng tài liệu (UUID qua notification).
    let instanceID = UUID()

    /// Tăng mỗi lần tài liệu đổi (trang/annotation) để cache thumbnail biết vẽ lại.
    private(set) var revision: Int = 0

    func bumpRevision(changedPages: [PDFPage]? = nil) {
        revision += 1
        if let changedPages { markThumbnails(changedPages) } else { markAllThumbnails() }
    }

    /// Thumbnail freshness per page. Stamps come from one process-wide counter,
    /// so a stamp never repeats across documents, even if a page object
    /// address is reused. Unknown edits refresh every page.
    private static var thumbnailCounter = 0
    private(set) var thumbnailGeneration = 0
    @ObservationIgnored private var allPagesStamp = 0
    @ObservationIgnored private var pageStamps: [ObjectIdentifier: Int] = [:]
    private func nextThumbnailStamp() -> Int { Self.thumbnailCounter += 1; thumbnailGeneration = Self.thumbnailCounter; return Self.thumbnailCounter }
    func markAllThumbnails() { allPagesStamp = nextThumbnailStamp(); pageStamps.removeAll() }
    func markThumbnails(_ pages: [PDFPage]) {
        let stamp = nextThumbnailStamp()
        for page in pages { pageStamps[ObjectIdentifier(page)] = stamp }
    }
    func thumbnailStamp(for page: PDFPage) -> Int {
        _ = thumbnailGeneration
        return max(allPagesStamp, pageStamps[ObjectIdentifier(page)] ?? 0)
    }

    var pageCount: Int {
        // PDFKit mutates a document in place. Observe its revision so SwiftUI
        // refreshes counts even when the PDFDocument reference stays the same.
        _ = revision
        return document?.pageCount ?? 0
    }

    func open(url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        var adopted = false
        defer { if accessing && !adopted { url.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PDFError.fileNotFound
        }
        // Truy cập file sandbox: cần startAccessing nếu là bookmark.
        // One SHA-256 pass; the file fingerprint before PDFKit reads it and
        // after hashing proves both saw the same bytes.
        let initialFingerprint = FileIntegrity.fingerprint(url)
        let initialHash = initialFingerprint == nil ? try FileIntegrity.sha256(url) : nil
        let doc = PDFDocument(url: url)
        guard let doc else {
            throw PDFError.cannotOpen(url.lastPathComponent)
        }
        let hash = try FileIntegrity.sha256(url)
        let finalFingerprint = FileIntegrity.fingerprint(url)
        if let initialHash { guard hash == initialHash else { throw DocumentSafetyError.changedSource } }
        else { guard finalFingerprint == initialFingerprint else { throw DocumentSafetyError.changedSource } }
        var record: DocumentWorkingRecord?
        var warning: String?
        do {
            if let stored = try DocumentRecordStore.load(for: url) {
                SourceFileProtection.shared.protect(URL(fileURLWithPath: stored.sourcePath), savedFileID: stored.sourceFileID)
                if stored.workingSHA256 == hash { record = stored }
                else { warning = L("File đã thay đổi bên ngoài ViePDF. Đang mở chỉ đọc; tạo bản làm việc mới để chỉnh tiếp.") }
            }
        } catch { warning = DocumentSafetyError.invalidRecord.localizedDescription }
        self.document = doc
        preparedPages.removeAllObjects(); preparedPageCount = 0
        accessingURL?.stopAccessingSecurityScopedResource()
        accessingURL = accessing ? url : nil
        adopted = true
        self.url = url
        workingRecord = record
        isWorkingCopy = record != nil
        sourceURL = record.map { URL(fileURLWithPath: $0.sourcePath) } ?? FileIntegrity.canonical(url)
        sourceSHA256 = record?.sourceSHA256 ?? hash
        expectedWorkingSHA256 = hash
        expectedWorkingFingerprint = finalFingerprint
        safetyNotice = warning
        unlockedPassword = nil
        if let sourceURL { SourceFileProtection.shared.protect(sourceURL) }
        self.revision = 0
        markAllThumbnails()
    }

    func createWorkingCopy(to destination: URL) throws {
        guard !isWorkingCopy, let url, let sourceURL, document != nil, !isLocked else { throw DocumentSafetyError.notWorkingCopy }
        try SourceFileProtection.shared.validate(destination)
        guard !FileIntegrity.sameFile(url, destination) else { throw DocumentSafetyError.protectedSource }
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw DocumentSafetyError.existingCopy }
        guard try FileIntegrity.sha256(url) == sourceSHA256 else { throw DocumentSafetyError.changedSource }
        try FileManager.default.copyItem(at: url, to: destination)
        var completed = false
        defer { if !completed { try? FileManager.default.removeItem(at: destination) } }
        guard try FileIntegrity.sha256(destination) == sourceSHA256,
              let copy = PDFDocument(url: destination), !copy.isLocked || copy.unlock(withPassword: unlockedPassword ?? "") else { throw DocumentSafetyError.changedSource }
        let record = DocumentWorkingRecord(sourcePath: sourceURL.path, sourceSHA256: sourceSHA256, sourceFileID: FileIntegrity.fileID(sourceURL),
            workingPath: FileIntegrity.canonical(destination).path, workingSHA256: sourceSHA256, events: [])
        try DocumentRecordStore.save(record)
        adoptSavedURL(destination)
        document = copy; workingRecord = record; isWorkingCopy = true; safetyNotice = nil
        preparedPages.removeAllObjects(); preparedPageCount = 0
        expectedWorkingSHA256 = sourceSHA256
        expectedWorkingFingerprint = FileIntegrity.fingerprint(destination)
        completed = true; bumpRevision()
    }

    func outputContext() throws -> DocumentOutputContext {
        guard let sourceURL, !sourceSHA256.isEmpty else { throw PDFError.emptyDocument }
        return DocumentOutputContext(sourceURL: sourceURL, sourceSHA256: sourceSHA256, workingURL: isWorkingCopy ? url : nil, record: workingRecord)
    }

    func refreshWorkingRecord() {
        guard isWorkingCopy, let url else { return }
        do { if let record = try DocumentRecordStore.load(for: url) { workingRecord = record } }
        catch { safetyNotice = L("Chưa đọc được thông tin xử lý: %@" , String(describing: error.localizedDescription)) }
    }

    private func recordSave(to destination: URL, hash: String) {
        guard var record = workingRecord, let url, FileIntegrity.sameFile(url, destination) else { return }
        do {
            expectedWorkingSHA256 = hash
            expectedWorkingFingerprint = FileIntegrity.fingerprint(destination)
            var recoveryNotice: String?
            do { if let current = try DocumentRecordStore.load(for: url) { record = current } }
            catch { recoveryNotice = L("PDF đã lưu; bản ghi không đọc được đã được tạo lại từ phiên đang mở.") }
            record.workingSHA256 = hash
            workingRecord = record
            try DocumentRecordStore.save(record)
            safetyNotice = recoveryNotice
        } catch { safetyNotice = L("PDF đã lưu nhưng chưa ghi được thông tin xử lý: %@" , String(describing: error.localizedDescription)) }
    }

    func replaceDocument(_ document: PDFDocument) {
        self.document = document
        preparedPages.removeAllObjects(); preparedPageCount = 0
        bumpRevision()
    }

    func adoptSavedURL(_ url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        accessingURL?.stopAccessingSecurityScopedResource()
        accessingURL = accessing ? url : nil
        self.url = url
        if var record = workingRecord {
            record.workingPath = FileIntegrity.canonical(url).path
            if let hash = try? FileIntegrity.sha256(url) { record.workingSHA256 = hash }
            expectedWorkingSHA256 = record.workingSHA256
            expectedWorkingFingerprint = FileIntegrity.fingerprint(url)
            workingRecord = record
            do { try DocumentRecordStore.save(record) }
            catch { safetyNotice = L("Chưa ghi được vị trí bản làm việc: %@" , String(describing: error.localizedDescription)) }
        }
    }

    func page(at index: Int) -> PDFPage? {
        guard let doc = document, index >= 0, index < doc.pageCount else { return nil }
        guard let page = doc.page(at: index) else { return nil }
        prepareForDisplay(page)
        return page
    }

    /// Restore authored live objects only when a page is read/displayed. PDFKit
    /// keeps its saved appearance until then; unopened pages need no decoding.
    func prepareForDisplay(_ page: PDFPage) {
        guard page.document === document, !preparedPages.contains(page) else { return }
        ObjectGeometry.restoreStoredStyle(on: page)
        preparedPages.add(page); preparedPageCount += 1
    }

    func rotate(pageIndex: Int, by angle: Int = 90) throws {
        guard let page = page(at: pageIndex) else { throw PDFError.pageOutOfRange }
        page.rotation += angle
    }

    func remove(pageIndex: Int) throws {
        guard let doc = document, pageIndex >= 0, pageIndex < doc.pageCount else {
            throw PDFError.pageOutOfRange
        }
        doc.removePage(at: pageIndex)
    }

    func save(to url: URL, options: [PDFDocumentWriteOption: Any] = [:]) throws {
        let data = try prepareSave(to: url, options: options)
        let hash = try FileIntegrity.writeAndHash(data, to: url)
        recordSave(to: url, hash: hash)
    }

    /// Main-actor half of a save: destination checks and PDFKit serialization.
    /// The returned bytes can be written and hashed off the main actor, then
    /// `completeSave` records the result.
    func prepareSave(to url: URL, options: [PDFDocumentWriteOption: Any] = [:]) throws -> Data {
        guard let doc = document else { throw PDFError.emptyDocument }
        try validateSaveDestination(url)
        return try FormPDFWriter.outputData(doc, options: options)
    }
    func completeSave(to url: URL, hash: String) { recordSave(to: url, hash: hash) }

    private func validateSaveDestination(_ destination: URL) throws {
        if let sourceURL, FileIntegrity.sameFile(sourceURL, destination) { throw DocumentSafetyError.protectedSource }
        try SourceFileProtection.shared.validate(destination)
        if isWorkingCopy, let url, FileIntegrity.sameFile(url, destination),
           FileManager.default.fileExists(atPath: destination.path) {
            // Unchanged size, time and identity since this session wrote or
            // verified the file: skip re-reading it. Otherwise compare bytes.
            let current = FileIntegrity.fingerprint(destination)
            if current == nil || current != expectedWorkingFingerprint {
                guard try FileIntegrity.sha256(destination) == expectedWorkingSHA256 else { throw DocumentSafetyError.changedWorking }
                expectedWorkingFingerprint = current
            }
        }
    }

    var isLocked: Bool {
        // PDFKit mutates lock state internally. Observe our revision so views
        // that only read canEdit/isLocked also update immediately after unlock.
        _ = revision
        return document?.isLocked ?? false
    }

    func unlock(password: String) -> Bool {
        let unlocked = document?.unlock(withPassword: password) ?? false
        if unlocked { unlockedPassword = password; bumpRevision() }
        return unlocked
    }

    /// Gộp thêm file PDF khác vào cuối tài liệu hiện tại.
    func append(url: URL) throws {
        _ = try DocumentProcessor.merge(urls: [url], into: self)
    }
}

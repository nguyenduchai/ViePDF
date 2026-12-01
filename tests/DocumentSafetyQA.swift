import AppKit
import PDFKit
import Foundation

final class AppDelegate: NSObject { nonisolated(unsafe) static var pendingURLs: [URL] = [] }

@main
struct DocumentSafetyQA {
    struct Result: Codable { let id: String; let passed: Bool; let description: String }
    @MainActor static func main() async throws {
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        ProcessInfo.processInfo.disableAutomaticTermination("VioPDF safety regression")
        ProcessInfo.processInfo.disableSuddenTermination()
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MOPDF_DATA_DIRECTORY"]!).appendingPathComponent("safety-fixtures", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var results: [Result] = []
        func file(_ name: String) -> URL { root.appendingPathComponent(name) }
        func check(_ pass: Bool, _ description: String) {
            let id = String(format: "S%03d", results.count + 1)
            results.append(Result(id: id, passed: pass, description: description)); print("\(pass ? "PASS" : "FAIL") \(id) \(description)"); fflush(nil)
        }
        func rejects(_ description: String, _ operation: () throws -> Void) {
            do { try operation(); check(false, description) } catch { check(true, description) }
        }
        func fixture(_ name: String, pages: Int = 2) throws -> URL {
            let url = file(name), data = NSMutableData(), consumer = CGDataConsumer(data: data)!
            var rect = CGRect(x: 0, y: 0, width: 595, height: 842)
            let context = CGContext(consumer: consumer, mediaBox: &rect, nil)!
            for page in 0..<pages {
                context.beginPDFPage(nil); context.setFillColor(NSColor.white.cgColor); context.fill(rect)
                NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                "HỒ SƠ THỬ NGHIỆM VIỆT NAM · Trang \(page + 1)".draw(at: CGPoint(x: 40, y: 760), withAttributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.black])
                "SECRET-123 · Nội dung dùng kiểm thử, không phải hồ sơ thật.".draw(at: CGPoint(x: 40, y: 690), withAttributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black])
                NSGraphicsContext.restoreGraphicsState(); context.endPDFPage()
            }
            context.closePDF()
            let doc = PDFDocument(data: data as Data)!
            doc.documentAttributes = [PDFDocumentAttribute.titleAttribute: "SECRET-METADATA", PDFDocumentAttribute.authorAttribute: "QA ONLY"]
            var config = EditableFieldConfig(); config.name = "Họ tên"
            let field = EditableFormService.make(config, bounds: CGRect(x: 45, y: 520, width: 220, height: 35)); field.widgetStringValue = "SECRET-FORM"
            doc.page(at: 0)!.addAnnotation(field)
            try FormPDFWriter.write(doc, to: url)
            return url
        }
        check(WorkspaceTask.primaryTasks.map(\.title) == ["Đọc", "Chú thích", "Trang", "OCR", "Xuất"], "Five primary tasks match the frozen scope")
        check(!WorkspaceTask.primaryTasks.contains(.forms), "Form design has no primary task tab")
        let source = try fixture("Nguon.pdf"), sourceBytes = try Data(contentsOf: source), sourceHash = try FileIntegrity.sha256(source)
        let model = ViewerViewModel(); model.open(url: source); model.autosaveEnabled = false
        check(model.canRead && !model.canEdit && !model.session.isWorkingCopy, "Opening a source permits reading but not editing")
        check(model.session.sourceSHA256 == sourceHash && model.session.sourceURL == source, "Intake retains original SHA-256 and path")
        check(model.session.workingRecord == nil && !model.isDirty, "Intake does not create an editing record or dirty state")
        model.searchText = "SECRET-123"; model.search(); check(model.searchHits.count == 2, "Read-only sources remain searchable")
        model.updateTextSelection(model.searchSelections.first); let annotationCount = model.session.page(at: 0)!.annotations.count
        model.highlightSelection(); model.rotateSelectedPages(); model.deleteSelectedPages(); model.insertBlankAfterCurrent()
        check(model.pageCount == 2 && model.session.page(at: 0)!.rotation == 0 && model.session.page(at: 0)!.annotations.count == annotationCount, "Read-only handlers reject highlighting, rotation, deletion and insertion")
        model.armPlace(.text); model.armSignature(id: UUID())
        check(model.placeTool == nil && !model.isDirty && !model.canUndo, "Read-only source cannot arm placement or signature tools")
        let field = model.formFields[0]; model.setFormText(field: field, value: "ALTERED"); model.clearForm()
        check(model.session.page(at: 0)!.annotations.first { $0.fieldName == "Họ tên" }?.widgetStringValue == "SECRET-FORM", "Read-only form setters and clear-all preserve original values")
        let shape = PDFAnnotation(bounds: CGRect(x: 45, y: 500, width: 80, height: 30), forType: .square, withProperties: nil)
        model.session.page(at: 0)!.addAnnotation(shape) // Simulate a reference obtained outside the UI.
        model.selectObjects([PDFObjectRef(page: model.session.page(at: 0)!, annotation: shape)])
        let sourceStyle = ObjectPageSnapshot(model.session.page(at: 0)!)
        model.nudgeObjects(dx: 25, dy: 10); model.changeSelectedStyle(color: .red, width: 9, opacity: 0.3, fill: .blue); model.removeSelectedObjects()
        check(shape.bounds.minX == 45 && model.session.page(at: 0)!.annotations.contains { $0 === shape }, "Direct object editing handlers also enforce source permission")
        check(sourceStyle.same(as: ObjectPageSnapshot(model.session.page(at: 0)!)), "Source object colour, border, fill and opacity cannot be changed through the direct style handler")
        model.session.page(at: 0)!.removeAnnotation(shape)
        let stroke = NSBezierPath(); stroke.move(to: CGPoint(x: 100, y: 400)); stroke.line(to: CGPoint(x: 200, y: 400))
        model.commitStroke(pageIndex: 0, path: stroke); model.ocrTextByPage[0] = "Text"; model.redactSearchResults()
        check(model.session.page(at: 0)!.annotations.count == annotationCount && !model.isDirty, "Source rejects stroke and redaction mutations")
        var saved = true; model.save { saved = $0 }; check(!saved, "Cmd-S model save has no source write path")
        rejects("Session refuses save over original") { try model.session.save(to: source) }
        rejects("PDF writer refuses registered original") { try FormPDFWriter.write(model.session.document!, to: source) }
        let alias = file("Alias.pdf"); try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source)
        let hard = file("Hardlink.pdf"); try FileManager.default.linkItem(at: source, to: hard)
        for destination in [alias, hard, file("./Nguon.pdf")] {
            rejects("Writer rejects original alias \(destination.lastPathComponent)") { try FormPDFWriter.write(model.session.document!, to: destination) }
        }
        let context = try model.session.outputContext()
        for destination in [source, alias, hard] { rejects("All raw-data exports reject \(destination.lastPathComponent)") { try context.write(Data("output".utf8), to: destination, operation: "QA reject") } }
        model.autosaveEnabled = true; model.docChanged(); try await Task.sleep(for: .seconds(2))
        check(try Data(contentsOf: source) == sourceBytes, "Source stays byte-identical with autosave enabled")
        model.autosaveEnabled = false
        let existing = try fixture("Existing.pdf"); let existingBytes = try Data(contentsOf: existing)
        rejects("Working copy refuses an existing destination") { try model.createWorkingCopy(to: existing) }
        check(try Data(contentsOf: existing) == existingBytes, "Rejected copy preserves unrelated destination bytes")
        rejects("Working copy refuses a source symlink") { try model.createWorkingCopy(to: alias) }
        rejects("Working copy refuses a source hardlink") { try model.createWorkingCopy(to: hard) }
        rejects("Working copy refuses missing parent") { try model.createWorkingCopy(to: file("missing/Work.pdf")) }
        let working = file("Nguon-lam-viec.pdf"); try model.createWorkingCopy(to: working)
        check(model.canEdit && model.session.isWorkingCopy && model.session.url == working, "Creating a working copy enables editing on the new path")
        check(try Data(contentsOf: working) == sourceBytes, "Working copy starts byte-identical including form, metadata and encryption flags")
        check(model.session.sourceURL == source && model.session.sourceSHA256 == sourceHash, "Working copy retains the original source reference")
        let initialRecord = try DocumentRecordStore.load(for: working)!
        check(initialRecord.sourceSHA256 == sourceHash && initialRecord.workingSHA256 == sourceHash && initialRecord.createdAt <= Date(), "Copy creation records source and working SHA-256 and creation time")
        check(initialRecord.events.isEmpty, "No processing history is recorded (removed in build 56)")
        let workingContext = try model.session.outputContext()
        rejects("Export cannot overwrite the current working PDF") { try workingContext.write(Data("bad".utf8), to: working, operation: "QA reject") }
        rejects("Working session still refuses original overwrite") { try model.session.save(to: source) }
        model.rotateSelectedPages(); check(model.isDirty && model.session.page(at: 0)!.rotation == 90, "Working copy edits pages immediately")
        model.undo(); check(model.session.page(at: 0)!.rotation == 0, "Working-copy undo restores page geometry")
        model.redo(); check(model.session.page(at: 0)!.rotation == 90, "Working-copy redo restores page geometry")
        model.annotationText = "Ghi chú kiểm thử"; model.armPlace(.text); model.handlePageClick(pageIndex: 0, point: CGPoint(x: 150, y: 300))
        check(model.session.page(at: 0)!.annotations.contains { $0.contents == "Ghi chú kiểm thử" }, "Realtime placement remains available on working copies")
        model.save { saved = $0 }; check(saved && !model.isDirty, "Save persists the working copy only")
        check(try Data(contentsOf: source) == sourceBytes, "Edit/undo/redo/save keeps original bytes intact")
        let record = try DocumentRecordStore.load(for: working)!
        check(record.workingSHA256 == (try FileIntegrity.sha256(working)), "Persisted working hash matches file bytes")
        check(record.events.isEmpty, "Edits and saves add no processing history")
        let reopened = ViewerViewModel(); reopened.open(url: working); reopened.autosaveEnabled = false
        check(reopened.canEdit && reopened.session.sourceURL == source, "Reopening a recognized working copy restores edit permission and provenance")
        check(reopened.session.page(at: 0)!.rotation == 90 && reopened.session.page(at: 0)!.annotations.contains { $0.contents == "Ghi chú kiểm thử" }, "Saved geometry and realtime text reopen correctly")
        let finalOutput = file("Ban-xuat.pdf"), outputContext = try reopened.session.outputContext()
        try outputContext.write(FormPDFWriter.outputData(reopened.session.document!), to: finalOutput, operation: "Xuất PDF QA")
        let exportedRecord = try DocumentRecordStore.load(for: working)!
        check(FileManager.default.fileExists(atPath: finalOutput.path) && exportedRecord.events.isEmpty && exportedRecord.workingSHA256 == record.workingSHA256, "Export writes the file and leaves the working record unchanged")
        let openedExport = ViewerViewModel(); openedExport.open(url: finalOutput); openedExport.autosaveEnabled = false
        check(!openedExport.canEdit, "A sharing export does not silently become an editable working copy")
        let readonlyCopy = file("Read-only-export.pdf"); try context.write(sourceBytes, to: readonlyCopy, operation: "Xuất nguyên trạng")
        check(PDFDocument(url: readonlyCopy)?.pageCount == 2, "Read-only source can export a separate file")
        let changed = try fixture("Changed.pdf"), changedModel = ViewerViewModel(); changedModel.open(url: changed)
        var changedBytes = try Data(contentsOf: changed); changedBytes.append(Data("\n% external change\n".utf8)); try changedBytes.write(to: changed)
        rejects("Externally changed source refuses stale working-copy creation") { try changedModel.createWorkingCopy(to: file("Stale.pdf")) }
        check(!FileManager.default.fileExists(atPath: file("Stale.pdf").path) && !changedModel.canEdit, "Stale-copy rejection leaves no output or edit permission")
        var externallyEdited = try Data(contentsOf: working); externallyEdited.append(Data("\n% external edit\n".utf8)); try externallyEdited.write(to: working)
        let changedWorking = ViewerViewModel(); changedWorking.open(url: working)
        check(changedWorking.canRead && !changedWorking.canEdit && changedWorking.session.safetyNotice != nil, "Working hash mismatch falls back to read-only with an explanation")
        let corruptRecord = DocumentRecordStore.recordURL(for: working); try Data("invalid json".utf8).write(to: corruptRecord)
        let broken = ViewerViewModel(); broken.open(url: working)
        check(broken.canRead && !broken.canEdit && broken.session.safetyNotice != nil, "Corrupt processing record keeps PDF readable but does not grant write permission")
        let protected = try fixture("Encrypted-source.pdf"); let encryptionDoc = PDFDocument(url: protected)!
        try FormPDFWriter.write(encryptionDoc, to: file("Encrypted.pdf"), options: [.userPasswordOption: "secret", .ownerPasswordOption: "owner"])
        let encryptedSource = file("Encrypted.pdf"), encryptedBytes = try Data(contentsOf: encryptedSource), encryptedModel = ViewerViewModel(); encryptedModel.open(url: encryptedSource)
        check(!encryptedModel.canRead && !encryptedModel.canEdit, "Locked source disables read-work and edit-work")
        encryptedModel.passwordInput = "secret"; encryptedModel.unlock()
        check(encryptedModel.canRead && !encryptedModel.canEdit, "Unlocking permits reading without granting source edit permission")
        try encryptedModel.createWorkingCopy(to: file("Encrypted-work.pdf"))
        check(encryptedModel.canEdit && encryptedModel.session.document!.isEncrypted, "Creating an encrypted working copy retains encryption and the unlocked session")
        check(try Data(contentsOf: encryptedModel.session.url!) == encryptedBytes, "Encrypted copy initially preserves original bytes")
        encryptedModel.rotateSelectedPages(); encryptedModel.save { saved = $0 }
        check(try saved && Data(contentsOf: encryptedSource) == encryptedBytes, "Saving encrypted working copy preserves encrypted original")
        let lockedOutput = PDFDocument(url: encryptedModel.session.url!)!
        check(lockedOutput.isLocked && lockedOutput.unlock(withPassword: "secret"), "Working save retains the source user password")
        let shareSource = try fixture("Share-source.pdf"), shareModel = ViewerViewModel(); shareModel.open(url: shareSource); shareModel.makeQAWorkingCopy(); shareModel.autosaveEnabled = false
        shareModel.searchText = "SECRET-123"; shareModel.redactSearchResults()
        let shareBytes = try await RedactionService.shareCopy(shareModel.session.document!, covered: shareModel.redactedPages) { _ in }
        let sharing = file("Share-redacted.pdf"); try (try shareModel.session.outputContext()).write(shareBytes, to: sharing, operation: "Xuất bản chia sẻ đã che")
        let sharePDF = PDFDocument(data: shareBytes)!
        check(sharePDF.pageCount == 2 && (sharePDF.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Redacted sharing PDF has all pages and no selectable text")
        check((0..<sharePDF.pageCount).allSatisfy { sharePDF.page(at: $0)!.annotations.isEmpty }, "Sharing PDF contains no widgets or removable cover annotations")
        check(sharePDF.outlineRoot == nil && sharePDF.documentAttributes?[PDFDocumentAttribute.titleAttribute] == nil, "Sharing PDF removes original outlines and metadata")
        check(shareModel.session.document!.string?.contains("SECRET-123") == true && shareModel.redactedPages.count == 2, "Sharing preparation leaves the working source editable with cover markers")
        check(try FileIntegrity.sha256(shareSource) == shareModel.session.sourceSHA256, "Redaction preparation leaves original source hash intact")
        do { _ = try await RedactionService.shareCopy(shareModel.session.document!, covered: [999]) { _ in }; check(false, "Stale redaction targets reject") } catch { check(true, "Stale redaction targets reject") }
        let cancel = Task { @MainActor in try await RedactionService.shareCopy(shareModel.session.document!, covered: shareModel.redactedPages) { _ in } }; cancel.cancel()
        do { _ = try await cancel.value; check(false, "Cancelled sharing preparation rejects before publishing output") } catch { check(true, "Cancelled sharing preparation rejects before publishing output") }
        let failureContext = try shareModel.session.outputContext()
        rejects("Export to missing folder fails") { try failureContext.write(shareBytes, to: file("no-folder/out.pdf"), operation: "Failed export") }
        let imageFolder = file("Images"); try FileManager.default.createDirectory(at: imageFolder, withIntermediateDirectories: true)
        let oldImage = imageFolder.appendingPathComponent("trang-1.png"), oldImageBytes = Data("existing image".utf8); try oldImageBytes.write(to: oldImage)
        var imageURLs: [URL] = []
        let imageCount = try await DocumentProcessor.exportAllPages(model.session, format: .png, to: imageFolder, range: 0..<1, onWritten: { imageURLs.append($0) })
        check(imageCount == 1 && imageURLs.count == 1 && imageURLs[0].lastPathComponent == "trang-1-2.png", "Image export chooses a new name instead of overwriting existing images")
        check(try Data(contentsOf: oldImage) == oldImageBytes, "Existing output image remains byte-identical")
        check(NSImage(contentsOf: imageURLs[0]) != nil, "Newly named image output decodes correctly")
        let logSaveSource = try fixture("Log-save-source.pdf"), logSaveModel = ViewerViewModel(); logSaveModel.open(url: logSaveSource); logSaveModel.makeQAWorkingCopy(); logSaveModel.autosaveEnabled = false
        let recordDirectory = DocumentRecordStore.directory, savedRecords = file("Saved-records")
        try FileManager.default.moveItem(at: recordDirectory, to: savedRecords)
        try Data("blocked storage".utf8).write(to: recordDirectory)
        let failedModel = ViewerViewModel(); let failedSource = try fixture("Record-failure-source.pdf"); failedModel.open(url: failedSource); failedModel.autosaveEnabled = false
        let failedCopy = file("Record-failure-work.pdf")
        rejects("Working-copy creation rejects unavailable processing storage") { try failedModel.createWorkingCopy(to: failedCopy) }
        check(!failedModel.canEdit && !FileManager.default.fileExists(atPath: failedCopy.path), "Failed record creation removes only its new copy and leaves the source read-only")
        let partialLog = try failedModel.session.outputContext(), logOutput = file("Export-log-failure.pdf")
        try partialLog.write(Data(contentsOf: failedSource), to: logOutput, operation: "QA log failure")
        check(FileManager.default.fileExists(atPath: logOutput.path), "Export still writes the file when record storage is unavailable")
        logSaveModel.rotateSelectedPages(); logSaveModel.save { saved = $0 }
        check(saved && logSaveModel.session.safetyNotice != nil, "Working save explicitly reports processing-record persistence failure")
        try FileManager.default.removeItem(at: recordDirectory)
        try FileManager.default.moveItem(at: savedRecords, to: recordDirectory)
        let unsynchronized = ViewerViewModel(); unsynchronized.open(url: logSaveModel.session.url!)
        check(unsynchronized.canRead && !unsynchronized.canEdit, "Reopening after a failed hash update fails safely to read-only")
        let recoverSource = try fixture("Recovery-source.pdf"), recover = ViewerViewModel(); recover.open(url: recoverSource); recover.makeQAWorkingCopy(); recover.autosaveEnabled = false
        recover.rotateSelectedPages(); recover.save { saved = $0 }
        check(try saved && DocumentRecordStore.load(for: recover.session.url!)!.workingSHA256 == FileIntegrity.sha256(recover.session.url!), "A new working copy after storage recovery records its correct checksum")
        let lockedReopen = ViewerViewModel(); lockedReopen.open(url: encryptedModel.session.url!)
        check(lockedReopen.passwordNeeded && !lockedReopen.canEdit, "Encrypted working copy requires password after reopen")
        lockedReopen.passwordInput = "secret"; lockedReopen.unlock()
        check(lockedReopen.canEdit && lockedReopen.session.isWorkingCopy, "Unlocking a recognized encrypted working copy restores edit permission")
        let autoSource = try fixture("Autosave-source.pdf"), autoSourceHash = try FileIntegrity.sha256(autoSource), auto = ViewerViewModel(); auto.open(url: autoSource); auto.makeQAWorkingCopy()
        auto.autosaveEnabled = true; auto.rotateSelectedPages(); try await Task.sleep(for: .seconds(2))
        check(!auto.isDirty && PDFDocument(url: auto.session.url!)?.page(at: 0)?.rotation == 90, "Autosave persists a working-copy edit")
        check(try FileIntegrity.sha256(autoSource) == autoSourceHash, "Working autosave preserves original source checksum")
        check(try DocumentRecordStore.load(for: auto.session.url!)!.workingSHA256 == FileIntegrity.sha256(auto.session.url!), "Autosave updates the recorded working hash")
        auto.autosaveEnabled = false
        let conflictSource = try fixture("Conflict-source.pdf"), conflict = ViewerViewModel(); conflict.open(url: conflictSource); conflict.makeQAWorkingCopy(); conflict.autosaveEnabled = false
        var conflictBytes = try Data(contentsOf: conflict.session.url!); conflictBytes.append(Data("\n% external concurrent edit\n".utf8)); try conflictBytes.write(to: conflict.session.url!)
        conflict.rotateSelectedPages(); conflict.save { saved = $0 }
        check(!saved && conflict.isDirty && conflict.errorMessage != nil, "Manual save refuses an externally modified working file without opening a fallback save dialog")
        check(try Data(contentsOf: conflict.session.url!) == conflictBytes, "Refused stale save preserves the external working-file bytes")
        let concurrentSource = try fixture("Concurrent-source.pdf"), firstSession = ViewerViewModel(); firstSession.open(url: concurrentSource); firstSession.makeQAWorkingCopy(); firstSession.autosaveEnabled = false
        let secondSession = ViewerViewModel(); secondSession.open(url: firstSession.session.url!); secondSession.autosaveEnabled = false
        firstSession.rotateSelectedPages(); firstSession.save { saved = $0 }
        let firstSavedBytes = try Data(contentsOf: firstSession.session.url!)
        secondSession.annotationText = "Stale session edit"; secondSession.armPlace(.note); secondSession.handlePageClick(pageIndex: 0, point: CGPoint(x: 200, y: 600))
        secondSession.save { saved = $0 }
        check(!saved && secondSession.isDirty, "A stale second session cannot overwrite the first session")
        check(try Data(contentsOf: firstSession.session.url!) == firstSavedBytes, "Concurrent-session conflict preserves the successfully saved first version")
        let signedFixture = ProcessInfo.processInfo.environment["VIOPDF_SIGNED_FIXTURE"]
        if let signedFixture {
            let signedSource = file("Signed-source.pdf"); try FileManager.default.copyItem(at: URL(fileURLWithPath: signedFixture), to: signedSource)
            let signed = ViewerViewModel(); signed.open(url: signedSource); signed.makeQAWorkingCopy()
            check(try Data(contentsOf: signedSource) == Data(contentsOf: signed.session.url!), "Signed working-copy creation preserves exact CMS ByteRange bytes")
            // Identical bytes keep any existing digital signature valid (build 56 no longer verifies signatures itself).
        }

        let previewSource = try fixture("Compression-source.pdf"), previewHash = try FileIntegrity.sha256(previewSource), preview = ViewerViewModel()
        preview.open(url: previewSource); preview.autosaveEnabled = false
        let previewOriginal = preview.session.document
        preview.compressAndSave(quality: .medium)
        for _ in 0..<300 where preview.compressRunning { try await Task.sleep(for: .milliseconds(100)) }
        check(!preview.compressRunning && preview.showCompressionPreview && preview.compressionPreviewDocument?.pageCount == 2, "Read-only compression prepares a full preview before any save panel")
        check(preview.compressionPreviewDocument !== previewOriginal && preview.session.document === previewOriginal, "Compression preview uses an independent document")
        check(!preview.canEdit && !preview.isDirty && preview.lastCompressInfo != nil, "Read-only compression preview reports sizes without granting edit permission")
        check(try FileIntegrity.sha256(previewSource) == previewHash, "Preparing compression preview leaves source bytes unchanged")
        let raster = preview.compressionPreviewDocument, scanSource = file("OCR-source.pdf")
        if let raster { try FormPDFWriter.write(raster, to: scanSource) }
        preview.open(url: source)
        check(preview.compressionPreviewDocument == nil && !preview.showCompressionPreview, "Changing document clears the previous compression preview")
        let cancelledPreview = ViewerViewModel(); cancelledPreview.open(url: previewSource)
        cancelledPreview.compressAndSave(quality: .medium); cancelledPreview.cancelWork()
        try await Task.sleep(for: .milliseconds(200))
        check(!cancelledPreview.compressRunning && !cancelledPreview.showCompressionPreview && cancelledPreview.compressionPreviewDocument == nil, "Cancelled compression cannot publish a preview")
        check(try FileIntegrity.sha256(previewSource) == previewHash, "Cancelled compression leaves source bytes unchanged")
        let ocrSourceModel = ViewerViewModel(); ocrSourceModel.open(url: scanSource); ocrSourceModel.autosaveEnabled = false
        let scanHash = try FileIntegrity.sha256(scanSource)
        let ocrStart = Date()
        ocrSourceModel.recognizeSearchable(range: "1-2")
        // Initial Vision model loading can exceed two minutes on a fresh OS.
        // Keep a bounded deadline and report progress without granting edits.
        for tick in 0..<3000 {
            if !ocrSourceModel.exportRunning { break }
            if tick > 0 && tick % 300 == 0 {
                print("OCR waiting: \(Int(Date().timeIntervalSince(ocrStart)))s, progress=\(ocrSourceModel.exportProgress)"); fflush(nil)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let recognizedText = ocrSourceModel.searchableLines.values.flatMap { $0 }.map(\.text)
        print("OCR safety diagnostics: seconds=\(Date().timeIntervalSince(ocrStart)), reading=\(ocrSourceModel.canRead), busy=\(ocrSourceModel.exportRunning), dirty=\(ocrSourceModel.isDirty), error=\(ocrSourceModel.proError ?? "none"), lines=\(recognizedText.count)")
        check(!recognizedText.isEmpty && !ocrSourceModel.canEdit && ocrSourceModel.proError == nil, "Read-only scan can recognize searchable OCR without modifying intake")
        rejects("Applying recognized OCR to the source is rejected") { try ocrSourceModel.applySearchableOCR() }
        do {
            try ocrSourceModel.createWorkingCopy(to: file("OCR-working.pdf"))
            try ocrSourceModel.applySearchableOCR(); ocrSourceModel.save { saved = $0 }
            let savedOCR = PDFDocument(url: ocrSourceModel.session.url!)
            check(saved && savedOCR?.pageCount == 2 && recognizedText.contains { savedOCR?.string?.contains($0) == true }, "OCR recognized before working-copy creation applies and reopens with searchable text")
        } catch {
            print("OCR workflow diagnostic: \(error)")
            check(false, "OCR recognized before working-copy creation applies and reopens with searchable text")
        }
        check(try FileIntegrity.sha256(scanSource) == scanHash, "Recognize/create-copy/apply/save OCR preserves original scan bytes")
        let cancelledRecognition = Task { try await OCRService.shared.recognizeLines(imageData: Data(), languages: ["en"]) }
        cancelledRecognition.cancel()
        do { _ = try await cancelledRecognition.value; check(false, "Cancelled Vision request rejects without processing or publishing results") }
        catch is CancellationError { check(true, "Cancelled Vision request rejects without processing or publishing results") }
        catch { check(false, "Cancelled Vision request rejects without processing or publishing results") }

        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(results).write(to: file("safety-results.json"), options: .atomic)
        let failed = results.filter { !$0.passed }
        print("SAFETY QA: \(results.count - failed.count) PASS / \(failed.count) FAIL")
        print("Evidence: \(root.path)")
        if !failed.isEmpty { exit(1) }
    }
}

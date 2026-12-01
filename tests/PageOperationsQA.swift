import AppKit
import PDFKit
import ImageIO
import SwiftUI

private final class PageCountObservation: @unchecked Sendable {
    // Changes are delivered synchronously by the main-actor session in this test.
    var changed = false
}

final class AppDelegate: NSObject {
    nonisolated(unsafe) static var pendingURLs: [URL] = []
}

@main
struct PageOperationsQA {
    struct Result: Codable { let id: String; let passed: Bool; let detail: String }
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        UserDefaults.standard.register(defaults: ["autosave": false])
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MOPDF_DATA_DIRECTORY"]!)
        let fm = FileManager.default
        var results: [Result] = []
        func check(_ condition: Bool, _ detail: String) {
            let pass = condition, id = String(format: "PG%02d", results.count + 1)
            results.append(Result(id: id, passed: pass, detail: detail))
            print("\(pass ? "PASS" : "FAIL") [\(id)] \(detail)"); fflush(nil)
        }
        func rejects(_ body: () throws -> Void) -> Bool { do { try body(); return false } catch { return true } }
        func file(_ name: String) -> URL { root.appendingPathComponent(name) }
        func directory(_ name: String) throws -> URL {
            let url = file(name); try fm.createDirectory(at: url, withIntermediateDirectories: true); return url
        }
        func fixture(_ name: String, count: Int = 5) -> URL {
            let output = file(name + ".pdf"); var bounds = CGRect(x: 0, y: 0, width: 300, height: 400)
            let context = CGContext(output as CFURL, mediaBox: &bounds, nil)!
            for index in 0..<count {
                context.beginPDFPage(nil)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                "PAGE \(index + 1) · \(name)".draw(at: CGPoint(x: 20, y: 300),
                    withAttributes: [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.black])
                NSGraphicsContext.restoreGraphicsState(); context.endPDFPage()
            }
            context.closePDF(); return output
        }
        func model(_ url: URL) -> ViewerViewModel {
            let m = ViewerViewModel(); m.open(url: url); m.makeQAWorkingCopy(); m.autosaveEnabled = false; return m
        }
        func waitForWork(_ m: ViewerViewModel) async {
            for _ in 0..<3000 {
                if !m.exportRunning { return }
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
        func sample(_ page: PDFPage, x: Double, y: Double) -> NSColor {
            let image = NSBitmapImageRep(data: page.thumbnail(of: CGSize(width: 300, height: 400), for: .mediaBox).tiffRepresentation!)!
            return image.colorAt(x: Int(Double(image.pixelsWide - 1) * x), y: Int(Double(image.pixelsHigh - 1) * y))!.usingColorSpace(.deviceRGB)!
        }
        func makeImage(_ name: String, type: String, orientation: Int = 1, alpha: CGFloat = 1) -> URL {
            let context = CGContext(data: nil, width: 80, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(NSColor(deviceRed: 1, green: 0, blue: 0, alpha: alpha).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
            context.setFillColor(NSColor.blue.cgColor); context.fill(CGRect(x: 40, y: 0, width: 40, height: 40))
            let output = file(name)
            let dest = CGImageDestinationCreateWithURL(output as CFURL, type as CFString, 1, nil)!
            CGImageDestinationAddImage(dest, context.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
            precondition(CGImageDestinationFinalize(dest)); return output
        }

        check(try PageOperations.pageNumbers("1-3,5", count: 5) == [0,1,2,4], "Range syntax expands to correct zero-based pages")
        check(try PageOperations.pageNumbers(" 3, 1–2 ", count: 5) == [2,0,1], "Explicit source order and Unicode dash are preserved")
        for bad in ["", "0", "6", "3-1", "1,", "a", "1-2-3", "-1"] {
            check(rejects { _ = try PageOperations.pageNumbers(bad, count: 5) }, "Invalid range rejects: \(bad)")
        }
        check(rejects { _ = try PageOperations.pageNumbers("1-3,2", count: 5) }, "Duplicate pages reject within a part")
        let perPage = try PageOperations.splitGroups(mode: .eachPage, count: 5, pagesPerFile: 1, ranges: "", selected: [])
        check(perPage == [[0],[1],[2],[3],[4]], "Split each page creates exactly five single-page groups")
        let chunks = try PageOperations.splitGroups(mode: .everyCount, count: 5, pagesPerFile: 2, ranges: "", selected: [])
        check(chunks == [[0,1],[2,3],[4]], "Chunk split keeps the final short part")
        check(try PageOperations.splitGroups(mode: .everyCount, count: 5, pagesPerFile: Int.max, ranges: "", selected: []) == [[0,1,2,3,4]], "Very large chunk size remains bounded and does not overflow")
        check(rejects { _ = try PageOperations.splitGroups(mode: .everyCount, count: 5, pagesPerFile: 0, ranges: "", selected: []) }, "Zero pages-per-file rejects")
        check(rejects { _ = try PageOperations.splitGroups(mode: .eachPage, count: 1001, pagesPerFile: 1, ranges: "", selected: []) }, "Excessive split file count rejects before allocation")
        check(try PageOperations.splitGroups(mode: .customRanges, count: 5, pagesPerFile: 1, ranges: "1-2; 5,3", selected: []) == [[0,1],[4,2]], "Custom split supports independent noncontiguous parts")
        check(try PageOperations.splitGroups(mode: .selectedPages, count: 5, pagesPerFile: 1, ranges: "", selected: [4,0,2]) == [[0,2,4]], "Selected-page extraction follows document order")
        check(rejects { _ = try PageOperations.splitGroups(mode: .selectedPages, count: 5, pagesPerFile: 1, ranges: "", selected: []) }, "Empty selected-page plan rejects")

        let observedModel = model(fixture("Observed", count: 3))
        let countObservation = PageCountObservation()
        withObservationTracking { _ = observedModel.pageCount } onChange: { countObservation.changed = true }
        observedModel.insertBlankAfterCurrent()
        check(countObservation.changed && observedModel.pageCount == 4, "In-place page insertion invalidates page count observation for the sidebar")
        let undoObservation = PageCountObservation()
        withObservationTracking { _ = observedModel.pageCount } onChange: { undoObservation.changed = true }
        observedModel.undo()
        check(undoObservation.changed && observedModel.pageCount == 3, "Undo invalidates page count observation without replacing the document")
        let redoObservation = PageCountObservation()
        withObservationTracking { _ = observedModel.pageCount } onChange: { redoObservation.changed = true }
        observedModel.redo()
        check(redoObservation.changed && observedModel.pageCount == 4, "Redo invalidates page count observation without replacing the document")

        let source = fixture("Source"), document = PDFDocument(url: source)!
        let sourcePage = document.page(at: 0)!
        sourcePage.rotation = 90
        let text = PDFAnnotation(bounds: CGRect(x: 20, y: 90, width: 150, height: 30), forType: .freeText, withProperties: nil)
        text.contents = "Editable annotation"; text.font = NSFont.systemFont(ofSize: 16)
        ObjectGeometry.setOpacity(0.6, on: text); sourcePage.addAnnotation(text)
        let widget = PDFAnnotation(bounds: CGRect(x: 20, y: 140, width: 150, height: 25), forType: .widget, withProperties: nil)
        widget.widgetFieldType = .text; widget.fieldName = "Sample"; widget.widgetStringValue = "Tiếng Việt"
        sourcePage.addAnnotation(widget)
        let importSource = file("Import.pdf"); precondition(document.write(to: importSource))
        let originalBytes = try Data(contentsOf: importSource)
        let splitOut = try directory("Split")
        let output = try await PageOperations.exportSplit(document: document, groups: chunks, folder: splitOut, basename: "Sample")
        let files = try fm.contentsOfDirectory(at: output, includingPropertiesForKeys: nil).sorted { $0.lastPathComponent < $1.lastPathComponent }
        check(files.count == 3 && files.map { PDFDocument(url: $0)!.pageCount } == [2,2,1], "Split publishes readable PDFs with expected part counts")
        let firstSplit = PDFDocument(url: files[0])!
        check(firstSplit.page(at: 0)?.string?.contains("PAGE 1") == true && firstSplit.page(at: 1)?.string?.contains("PAGE 2") == true, "Split preserves searchable vector text and page order")
        check(firstSplit.page(at: 0)?.rotation == 90, "Split preserves page rotation")
        check(firstSplit.page(at: 0)?.annotations.contains { $0.contents == "Editable annotation" } == true, "Split keeps text annotation editable")
        let splitText = firstSplit.page(at: 0)!.annotations.first { $0.contents == "Editable annotation" }!
        check(abs(ObjectGeometry.opacity(splitText) - 0.6) < 0.01, "Split retains legacy object opacity metadata")
        check(firstSplit.page(at: 0)?.annotations.contains { $0.widgetStringValue == "Tiếng Việt" } == true, "Split preserves form field values")
        check(sourcePage.document === document && document.pageCount == 5, "Split does not reparent or remove source pages")
        let savedPart = try Data(contentsOf: files[0])
        let repeated = try await PageOperations.exportSplit(document: document, groups: perPage, folder: splitOut, basename: "Sample")
        let repeatedOriginalBytes = try Data(contentsOf: files[0])
        check(output != repeated && repeatedOriginalBytes == savedPart, "Repeated split creates a unique folder without overwriting results")
        check((try Data(contentsOf: importSource)) == originalBytes, "Split leaves source PDF bytes unchanged")
        let cancelledFolder = try directory("CancelledSplit")
        var splitProgress = 0.0
        let splitTask = Task { @MainActor in
            try await PageOperations.exportSplit(document: document, groups: perPage, folder: cancelledFolder, basename: "Cancel") { splitProgress = $0 }
        }
        while splitProgress == 0 { await Task.yield() }
        splitTask.cancel(); _ = try? await splitTask.value
        check(try fm.contentsOfDirectory(atPath: cancelledFolder.path).isEmpty, "Cancelling split removes staging and publishes no partial results")
        var invalidSplit = false
        do { _ = try await PageOperations.exportSplit(document: document, groups: [[0],[99]], folder: cancelledFolder, basename: "Bad") }
        catch { invalidSplit = true }
        let invalidSplitLeftovers = try fm.contentsOfDirectory(atPath: cancelledFolder.path)
        check(invalidSplit && invalidSplitLeftovers.isEmpty, "Invalid later split group writes no partial files")
        let readOnlyFolder = file("NotDirectory"); try Data("not a folder".utf8).write(to: readOnlyFolder)
        var failedDestination = false
        do { _ = try await PageOperations.exportSplit(document: document, groups: [[0]], folder: readOnlyFolder, basename: "Bad") }
        catch { failedDestination = true }
        let preservedDestination = try Data(contentsOf: readOnlyFolder)
        check(failedDestination && preservedDestination == Data("not a folder".utf8), "Invalid export destination is reported and preserved")

        let imported = try await PageOperations.pdfPages(url: importSource, range: "3,1")
        check(imported.count == 2 && imported[0].string?.contains("PAGE 3") == true && imported[1].rotation == 90, "PDF insertion prepares requested pages in explicit order")
        check(imported[1].annotations.contains { $0.contents == "Editable annotation" }, "Imported PDF pages retain editable annotations")
        let lockedURL = file("Locked.pdf")
        precondition(SecurityService.writeEncrypted(document, to: lockedURL, userPassword: "secret", ownerPassword: "owner"))
        var lockedRejected = false
        do { _ = try await PageOperations.pdfPages(url: lockedURL, range: "") } catch { lockedRejected = true }
        check(lockedRejected, "Locked source PDF requires a correct password")
        check(try await PageOperations.pdfPages(url: lockedURL, range: "1", password: "secret").count == 1, "Correct source password enables page insertion")
        let targetURL = fixture("Target", count: 3), target = model(targetURL)
        let targetOriginal = target.session.page(at: 0)!
        target.goToPage(1)
        target.insertPages(source: .pdf, pdfURL: importSource, range: "3,1", at: 1)
        await waitForWork(target)
        check(target.pageCount == 5 && target.currentPageIndex == 1 && target.selectedPageIndices == [1,2], "Inserted PDF pages appear immediately at the chosen position")
        check(target.session.page(at: 0) === targetOriginal && target.session.page(at: 3)?.string?.contains("PAGE 2") == true, "Middle insertion preserves original page identity and relative order")
        target.undo()
        check(target.pageCount == 3 && target.session.page(at: 0) === targetOriginal && target.currentPageIndex == 1, "One undo removes the whole insertion and restores focus")
        target.redo()
        check(target.pageCount == 5 && target.session.page(at: 2)?.rotation == 90 && target.selectedPageIndices == [1,2], "Redo restores the imported pages and multi-selection")
        let persisted = file("Inserted-saved.pdf"); try target.session.save(to: persisted)
        check(PDFDocument(url: persisted)?.page(at: 2)?.annotations.contains { $0.contents == "Editable annotation" } == true, "Inserted annotations remain editable after save and reopen")
        for position in [0,3] {
            let m = model(targetURL)
            m.insertPages(source: .pdf, pdfURL: importSource, range: "5", at: position); await waitForWork(m)
            check(m.pageCount == 4 && m.session.page(at: position)?.string?.contains("PAGE 5") == true, "PDF insertion works at boundary index \(position)")
        }
        let badPDF = file("Corrupt.pdf"); try Data("bad".utf8).write(to: badPDF)
        let badModel = model(targetURL); badModel.insertPages(source: .pdf, pdfURL: badPDF, at: 1); await waitForWork(badModel)
        check(badModel.pageCount == 3 && !badModel.isDirty && !badModel.canUndo && badModel.pageOperationError != nil, "Corrupt PDF insertion fails without changing document or undo history")

        let png = makeImage("Pattern.png", type: "public.png")
        let jpeg = makeImage("Rotated.jpg", type: "public.jpeg", orientation: 6)
        let transparent = makeImage("Alpha.png", type: "public.png", alpha: 0.25)
        let imagePage = try PageOperations.imagePage(url: png, layout: .imageRatio, margin: 0)
        check(abs(imagePage.bounds(for: .mediaBox).width / imagePage.bounds(for: .mediaBox).height - 2) < 0.01, "Image-sized PDF preserves image aspect ratio")
        check(sample(imagePage,x:0.25,y:0.5).redComponent > 0.9 && sample(imagePage,x:0.75,y:0.5).blueComponent > 0.9, "Image pixels render in the correct left-to-right order")
        let rotatedImage = try PageOperations.imagePage(url: jpeg, layout: .imageRatio, margin: 0)
        check(abs(rotatedImage.bounds(for:.mediaBox).width / rotatedImage.bounds(for:.mediaBox).height - 0.5) < 0.01, "EXIF rotation is applied before sizing the PDF page")
        check(sample(rotatedImage,x:0.5,y:0.25).redComponent > 0.8 && sample(rotatedImage,x:0.5,y:0.75).blueComponent > 0.8, "EXIF-rotated JPEG renders with the correct top-to-bottom orientation")
        let a4 = try PageOperations.imagePage(url: png, layout: .a4Portrait, margin: 24)
        let white = sample(a4,x:0.03,y:0.03)
        check(abs(a4.bounds(for:.mediaBox).width - 595.276) < 0.01 && white.redComponent > 0.95 && white.greenComponent > 0.95, "A4 portrait fits the image inside a white page with margins")
        let landscape = try PageOperations.imagePage(url: png, layout: .a4Landscape, margin: 0)
        check(landscape.bounds(for:.mediaBox).width > landscape.bounds(for:.mediaBox).height, "A4 landscape produces the expected page orientation")
        let alphaPage = try PageOperations.imagePage(url: transparent, layout: .imageRatio, margin: 0)
        let blended = sample(alphaPage,x:0.25,y:0.5)
        check(blended.redComponent > 0.95 && blended.greenComponent > 0.6 && blended.blueComponent > 0.6, "Transparent PNG is composited onto white instead of black")
        for (name,type) in [("Pattern.tiff","public.tiff"),("Pattern.bmp","com.microsoft.bmp"),("Pattern.heic","public.heic")] {
            let url = makeImage(name,type:type)
            check(try PageOperations.imagePage(url:url,layout:.a4Portrait,margin:0).bounds(for:.mediaBox).height > 800, "Native decoder imports \(name)")
        }
        check(rejects { _ = try PageOperations.imagePage(url: png, layout: .a4Portrait, margin: .nan) }, "Non-finite image margin rejects")
        let imageModel = model(targetURL)
        imageModel.insertPages(source: .images, pdfURL: nil, imageURLs: [png,jpeg], layout: .imageRatio, margin: 0, at: 3)
        await waitForWork(imageModel)
        check(imageModel.pageCount == 5 && imageModel.currentPageIndex == 3 && imageModel.selectedPageIndices == [3,4], "Multiple images become separate pages in the chosen order")
        imageModel.undo(); check(imageModel.pageCount == 3 && imageModel.canRedo, "Image insertion is one undoable action")
        imageModel.redo(); check(imageModel.pageCount == 5 && imageModel.session.page(at:4)!.bounds(for:.mediaBox).height > imageModel.session.page(at:4)!.bounds(for:.mediaBox).width, "Redo restores image page geometry without rereading image files")
        let imageSaved = file("Images-saved.pdf"); try imageModel.session.save(to:imageSaved)
        check(PDFDocument(url:imageSaved)?.pageCount == 5 && sample(PDFDocument(url:imageSaved)!.page(at:3)!,x:0.25,y:0.5).redComponent > 0.9, "Image pages retain their content after save and reopen")
        let badImage = file("Broken.png"); try Data("broken".utf8).write(to:badImage)
        let failedImages = model(targetURL)
        failedImages.insertPages(source:.images,pdfURL:nil,imageURLs:[png,badImage],at:1);await waitForWork(failedImages)
        check(failedImages.pageCount == 3 && !failedImages.isDirty && !failedImages.canUndo && failedImages.pageOperationError != nil, "A bad later image prevents the entire insertion")
        let cancelModel = model(targetURL)
        cancelModel.insertPages(source:.images,pdfURL:nil,imageURLs:Array(repeating:png,count:30),at:1)
        while cancelModel.exportProgress == 0 && cancelModel.exportRunning { await Task.yield() }
        cancelModel.cancelWork()
        for _ in 0..<10 { await Task.yield() }
        check(cancelModel.pageCount == 3 && !cancelModel.isDirty && !cancelModel.canUndo, "Cancel during image preparation inserts no partial pages")
        let changedModel = model(targetURL)
        changedModel.insertPages(source:.images,pdfURL:nil,imageURLs:Array(repeating:png,count:10),at:1)
        while changedModel.exportProgress == 0 && changedModel.exportRunning { await Task.yield() }
        changedModel.rotateCurrentPageRight();await waitForWork(changedModel)
        check(changedModel.pageCount == 3 && changedModel.session.page(at:0)?.rotation == 90 && changedModel.pageOperationError != nil, "Concurrent document edits reject stale page insertion while keeping the edit")
        let newSession = model(targetURL)
        newSession.insertPages(source:.pdf,pdfURL:importSource,at:1)
        newSession.open(url:source)
        for _ in 0..<10 {await Task.yield()}
        check(newSession.pageCount == 5 && !newSession.isDirty, "Opening another document cancels insertion into the previous session")
        let splitModel = model(targetURL)
        let modelOutput = try directory("ModelSplit")
        splitModel.splitPDF(groups:[[0],[1,2]],into:modelOutput,revealInFinder:false);await waitForWork(splitModel)
        check(splitModel.pageCount == 3 && !splitModel.isDirty && !splitModel.canUndo && splitModel.annotateNotice?.contains("2 PDF") == true, "ViewModel split leaves the source and undo history unchanged")
        check((try Data(contentsOf:importSource)) == originalBytes, "Insertion and password handling leave the source PDF bytes unchanged")

        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        try encoder.encode(results).write(to:file("results.json"),options:.atomic)
        let failed=results.filter { !$0.passed }
        print("TOTAL \(results.count); PASS \(results.count-failed.count); FAIL \(failed.count)")
        print("Fixtures: \(root.path)")
        if !failed.isEmpty { exit(1) }
    }
}

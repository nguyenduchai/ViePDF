import AppKit
import PDFKit
import ImageIO
import Vision

final class AppDelegate: NSObject {
    nonisolated(unsafe) static var pendingURLs: [URL] = []
}
@main struct ProPDFQA {
    struct Result: Codable { let id: String; let passed: Bool; let detail: String }
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        UserDefaults.standard.register(defaults: ["autosave": false])
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MOPDF_DATA_DIRECTORY"]!)
        let fm = FileManager.default
        var results: [Result] = []
        func check(_ condition: Bool, _ description: String) {
            let id = String(format: "PRO%03d", results.count + 1)
            results.append(Result(id: id, passed: condition, detail: description))
            print("\(condition ? "PASS" : "FAIL") [\(id)] \(description)"); fflush(nil)
        }
        func rejects(_ operation: () throws -> Void) -> Bool { do { try operation(); return false } catch { return true } }
        func file(_ name: String) -> URL { root.appendingPathComponent(name) }
        func pdf(_ name: String, texts: [String]) -> URL {
            let url = file(name + ".pdf"); var rect = CGRect(x: 0, y: 0, width: 400, height: 500)
            let context = CGContext(url as CFURL, mediaBox: &rect, nil)!
            for text in texts {
                context.beginPDFPage(nil); NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                text.draw(at: CGPoint(x: 30, y: 350), withAttributes: [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: NSColor.black])
                NSGraphicsContext.restoreGraphicsState(); context.endPDFPage()
            }
            context.closePDF(); return url
        }
        func model(_ url: URL) -> ViewerViewModel { let m = ViewerViewModel(); m.open(url: url); m.makeQAWorkingCopy(); m.autosaveEnabled = false; return m }
        func image(_ name: String, color: NSColor, orientation: Int = 1) -> URL {
            let c = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.setFillColor(color.cgColor); c.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            c.setFillColor(NSColor.blue.cgColor); c.fill(CGRect(x: 100, y: 0, width: 100, height: 100))
            let url = file(name + ".png"), destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, c.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
            precondition(CGImageDestinationFinalize(destination)); return url
        }
        func pixel(_ page: PDFPage, at point: CGPoint) -> NSColor {
            let box = page.bounds(for: .mediaBox)
            let rep = NSBitmapImageRep(data: page.thumbnail(of: box.size, for: .mediaBox).tiffRepresentation!)!
            let x = Int(point.x / box.width * CGFloat(rep.pixelsWide - 1))
            let y = Int((1 - point.y / box.height) * CGFloat(rep.pixelsHigh - 1))
            return rep.colorAt(x: max(0, min(rep.pixelsWide - 1, x)), y: max(0, min(rep.pixelsHigh - 1, y)))!.usingColorSpace(.deviceRGB)!
        }
        func wait(_ m: ViewerViewModel) async {
            for _ in 0..<10000 { if !m.exportRunning { return }; try? await Task.sleep(for: .milliseconds(1)) }
        }
        let source = pdf("Source", texts: ["Alpha beta gamma", "Second page"])
        func storedTextFixture(_ text: String, nested: Bool) -> PDFPage {
            let commands = "BT /F1 12 Tf 30 350 Td (\(text)) Tj ET"
            let drawing = nested ? "/Fm Do" : commands
            let resources = nested ? "/XObject << /Fm 6 0 R >>" : "/Font << /F1 5 0 R >>"
            var objects = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>", "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 500] /Resources << \(resources) >> /Contents 4 0 R >>", "<< /Length \(drawing.utf8.count) >>\nstream\n\(drawing)\nendstream", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
            if nested { objects.append("<< /Type /XObject /Subtype /Form /BBox [0 0 400 500] /Resources << /Font << /F1 5 0 R >> >> /Length \(commands.utf8.count) >>\nstream\n\(commands)\nendstream") }
            var data = Data("%PDF-1.7\n".utf8), offsets = [Int]()
            for (i, object) in objects.enumerated() { offsets.append(data.count); data.append(Data("\(i+1) 0 obj\n\(object)\nendobj\n".utf8)) }
            let xref = data.count
            data.append(Data("xref\n0 \(objects.count+1)\n0000000000 65535 f \n".utf8))
            for offset in offsets { data.append(Data(String(format: "%010d 00000 n \n", offset).utf8)) }
            data.append(Data("trailer\n<< /Size \(objects.count+1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8))
            return PDFDocument(data: data)!.page(at: 0)!
        }
        check(SearchableOCRService.hasStoredText(storedTextFixture("Stored text", nested: false)), "Stored text detector finds direct PDF text")
        check(SearchableOCRService.hasStoredText(storedTextFixture("Nested text", nested: true)), "Stored text detector follows nested Form XObjects")
        check(!SearchableOCRService.hasStoredText(storedTextFixture("", nested: false)), "Empty text operators do not prevent scan OCR")
        let imageURL = image("Object", color: .red), replaceURL = image("Replacement", color: .green)
        let m = model(source), page = m.session.page(at: 0)!
        m.importObjectImage(imageURL)
        check(m.placeTool == .image && m.pendingImageData != nil && !m.isDirty, "Choosing an image arms cursor placement without mutating PDF")
        let imageRect = CGRect(x: 50, y: 100, width: 200, height: 100)
        m.beginObjectEdit(pages: [page], label: "Chèn ảnh")
        let object = m.makePlacedObject(tool: .image, page: page, rect: imageRect) as! LiveImageAnnotation
        page.addAnnotation(object); m.finishPlacedObject(object, page: page)
        check(m.selectedImage === object && m.canResizeObjects && m.isDirty, "Placed image is selected and resizable immediately")
        check(pixel(page, at: CGPoint(x: 80, y: 150)).redComponent > 0.8, "Live image draws expected pixels")
        m.undo(); check(!page.annotations.contains { $0 === object }, "Image insertion undo removes the embedded object")
        m.redo(); check(page.annotations.contains { $0 === object }, "Image insertion redo restores the same object")
        m.selectObjects([PDFObjectRef(page: page, annotation: object)]); m.nudgeObjects(dx: 20, dy: 10)
        check(object.bounds.origin == CGPoint(x: 70, y: 110), "Image moves with the realtime object editor")
        m.undo(); check(object.bounds == imageRect, "Image move undo restores geometry")
        m.selectObjects([PDFObjectRef(page: page, annotation: object)]); m.beginObjectEdit(label: "Resize")
        m.previewTransform(from: imageRect, to: CGRect(x: 50, y: 100, width: 100, height: 50)); m.commitObjectEdit()
        check(object.bounds.size == CGSize(width: 100, height: 50), "Image resize changes editable bounds")
        m.undo(); check(object.bounds == imageRect, "Image resize undo restores dimensions")
        m.selectObjects([PDFObjectRef(page: page, annotation: object)]); m.rotateSelectedImage()
        check(object.angle == 90 && object.bounds.size == CGSize(width: 100, height: 200), "Image quarter-turn changes angle and frame")
        m.undo(); check(object.angle == 0 && object.bounds == imageRect, "Rotation undo restores angle and frame")
        m.redo(); check(object.angle == 90, "Rotation redo restores image orientation")
        m.selectObjects([PDFObjectRef(page: page, annotation: object)]); let oldData = object.imageData
        m.importObjectImage(replaceURL, replacing: true)
        check(object.imageData != oldData, "Replace image updates embedded pixels")
        m.undo(); check(object.imageData == oldData, "Replace undo restores the original pixels")
        m.redo(); check(object.imageData != oldData, "Replace redo restores replacement pixels")
        m.selectObjects([PDFObjectRef(page: page, annotation: object)]); m.changeSelectedStyle(opacity: 0.4); m.commitObjectEdit()
        check(abs(ObjectGeometry.opacity(object) - 0.4) < 0.001, "Image opacity changes in realtime")
        let imagePDF = file("Editable-image.pdf"); try m.session.save(to: imagePDF)
        let standard = PDFDocument(url: imagePDF)!, standardPage = standard.page(at: 0)!
        check(standardPage.annotations.first(where: LiveImageAnnotation.isImage) != nil, "Image marker and embedded pixels survive standard PDF serialization")
        let standardColor = pixel(standardPage, at: CGPoint(x: object.bounds.midX, y: object.bounds.maxY - 30))
        check(min(standardColor.redComponent, standardColor.blueComponent) < 0.95, "Standard PDFKit reader renders image appearance without VioPDF subclass")
        let reopenedImage = model(imagePDF), restoredImage = reopenedImage.session.page(at: 0)!.annotations.compactMap { $0 as? LiveImageAnnotation }.first!
        check(restoredImage.imageData == object.imageData && restoredImage.angle == 90, "VioPDF reopen restores editable image data and angle")
        check(abs(ObjectGeometry.opacity(restoredImage) - 0.4) < 0.001, "Image opacity survives reopen")
        reopenedImage.selectObjects([PDFObjectRef(page: reopenedImage.session.page(at: 0)!, annotation: restoredImage)]); reopenedImage.nudgeObjects(dx: 5, dy: 0)
        check(restoredImage.bounds.minX == object.bounds.minX + 5, "Reopened image remains movable")
        check(rejects { _ = try EditableImageService.normalized(Data("invalid".utf8)) }, "Malformed image rejects before document mutation")
        let rotatedImage = image("Orientation", color: .red, orientation: 6)
        let normalized = try EditableImageService.normalized(Data(contentsOf: rotatedImage))
        check(EditableImageService.size(normalized) == CGSize(width: 100, height: 200), "EXIF orientation is applied once to embedded pixels")

        // Build 56 removed page numbering / Bates.

        // Build 56 no longer authors fields; documents with fields from older
        // builds must still fill, save and reopen exactly.
        let forms = model(source), formPage = forms.session.page(at: 0)!
        var fieldObjects: [PDFAnnotation] = []
        for (index, kind) in EditableFieldKind.allCases.enumerated() {
            var c = EditableFieldConfig(); c.kind = kind; c.name = kind == .text ? "FullName" : "\(kind.rawValue)Field"; c.tabOrder = index + 1
            if kind == .text { c.multiline = true }
            if kind == .dropdown { c.options = "Mục 1\nMục 2" }
            let object = EditableFormService.make(c, bounds: CGRect(x: 30, y: 250-Double(index)*40, width: c.size.width, height: c.size.height))
            formPage.addAnnotation(object); fieldObjects.append(object)
            check(EditableFormService.config(object).kind == kind && ObjectGeometry.resizable(object), "Existing \(kind.rawValue) widget is selectable and resizable")
        }
        var radioConfig = EditableFieldConfig(); radioConfig.kind = .radio; radioConfig.name = "radioField"; radioConfig.exportValue = "B"; radioConfig.tabOrder = 5
        let secondRadio = EditableFormService.make(radioConfig, bounds: CGRect(x: 75, y: 170, width: 22, height: 22)); formPage.addAnnotation(secondRadio)
        let textField = fieldObjects[0]
        textField.widgetStringValue = "Nguyễn Đức Hải"
        fieldObjects[1].buttonWidgetState = .onState; fieldObjects[3].widgetStringValue = "Mục 2"
        forms.selectObjects([PDFObjectRef(page: formPage, annotation: textField)]); forms.nudgeObjects(dx: 10, dy: 5)
        check(textField.bounds.minX == 40, "Form field moves with the common realtime editor")
        check(fieldObjects[2].fieldName == secondRadio.fieldName && fieldObjects[2].buttonWidgetStateString != secondRadio.buttonWidgetStateString, "Radio group uses shared name and distinct export states")
        fieldObjects[2].buttonWidgetState = .onState; secondRadio.buttonWidgetState = .onState
        check(fieldObjects[2].buttonWidgetState == .offState && secondRadio.buttonWidgetState == .onState, "Radio selection is mutually exclusive while editing")
        let formsURL = file("Forms.pdf"); try forms.session.save(to: formsURL)
        let reForm = model(formsURL), reopenedWidgets = reForm.session.page(at: 0)!.annotations.filter(EditableFormService.isField)
        let standardFormDoc = PDFDocument(url: formsURL)!
        let standardForm = standardFormDoc.page(at:0)!.annotations.filter { $0.widgetControlType == .radioButtonControl }
        check(Set(standardForm.map(\.buttonWidgetStateString)) == Set(["Yes","B"]) && standardForm.first { $0.buttonWidgetStateString == "B" }?.buttonWidgetState == .onState, "Standard PDF reader restores distinct radio export names and selected state")
        standardForm[0].buttonWidgetState = .onState
        check(standardForm.filter { $0.buttonWidgetState == .onState }.count == 1, "Standard PDF reader keeps reopened radio group mutually exclusive")
        check(reopenedWidgets.count == 5, "All authored widgets survive PDF save/reopen")
        check(reopenedWidgets.first { $0.fieldName == "FullName" }?.widgetStringValue == "Nguyễn Đức Hải", "Vietnamese field value survives save/reopen")
        check(reopenedWidgets.first { $0.fieldName == "checkboxField" }?.buttonWidgetState == .onState, "Checkbox state survives save/reopen")
        check(reopenedWidgets.first { $0.fieldName == "dropdownField" }?.choices == ["Mục 1", "Mục 2"] && reopenedWidgets.first { $0.fieldName == "dropdownField" }?.widgetStringValue == "Mục 2", "Dropdown choices and selected value survive reopen")
        let widget = reopenedWidgets.first { $0.fieldName == "FullName" }!
        check(pixel(reForm.session.page(at:0)!, at: CGPoint(x: widget.bounds.minX + 0.5,y:widget.bounds.midY)).redComponent < 0.9, "Reopened widget draws a visible border for empty/editable field")
        let once = try FormPDFWriter.data(reForm.session.document!)
        let twice = try FormPDFWriter.data(PDFDocument(data: once)!)
        check(PDFDocument(data: twice)!.page(at:0)!.annotations.count == 5, "Saving reopened authored forms twice keeps five widgets and valid grouping")
        let twiceDoc = PDFDocument(data: twice)!
        let pageRef = twiceDoc.page(at:0)!.pageRef!
        var tabs: UnsafePointer<CChar>?
        check(CGPDFDictionaryGetName(pageRef.dictionary!,"Tabs",&tabs) && String(cString:tabs!) == "A", "Saved PDF declares annotation-array Tab traversal order")
        let encryptedForm = file("Encrypted-forms.pdf")
        try reForm.session.save(to: encryptedForm, options: [.userPasswordOption:"secret",.ownerPasswordOption:"owner"])
        let encryptedRead = PDFDocument(url:encryptedForm)!
        check(encryptedRead.isLocked && encryptedRead.unlock(withPassword:"secret") && Set(encryptedRead.page(at:0)!.annotations.filter { $0.widgetControlType == .radioButtonControl }.map(\.buttonWidgetStateString)) == Set(["Yes","B"]), "Encrypted PDF export retains radio on-state appearances")
        check(reopenedWidgets.first { $0.fieldName == "FullName" }?.isActivatableTextField == true, "Reopened text widget is a native editable AcroForm field")

        let scanImage = NSImage(size: CGSize(width: 400, height: 500)); scanImage.lockFocus()
        NSColor.white.setFill(); CGRect(x: 0, y: 0, width: 400, height: 500).fill()
        "ENGLISH OCR SAMPLE".draw(at: CGPoint(x: 35, y: 350), withAttributes: [.font: NSFont.systemFont(ofSize: 25), .foregroundColor: NSColor.black]); scanImage.unlockFocus()
        let scan = PDFPage(image: scanImage)!, scanDoc = PDFDocument(); scanDoc.insert(scan, at: 0)
        let scanURL = file("Scan.pdf"); precondition(scanDoc.write(to: scanURL))
        let line = OCRTextLine(text: "ENGLISH OCR SAMPLE", bounds: CGRect(x: 0.0875, y: 0.7, width: 0.72, height: 0.065))
        check((scan.string ?? "").isEmpty && !SearchableOCRService.hasStoredText(scan), "Scan fixture has no persisted text operators")
        let searchable = try SearchableOCRService.searchablePage(scan, lines: [line])
        check((searchable.string ?? "").contains("ENGLISH OCR SAMPLE") && SearchableOCRService.hasStoredText(searchable), "Invisible OCR text is searchable and stored in the PDF stream")
        let scanRender = try SearchableOCRService.render(scan, maxDimension: 400), searchableRender = try SearchableOCRService.render(searchable, maxDimension: 400)
        let scanBitmap = NSBitmapImageRep(data: scanRender)!, searchableBitmap = NSBitmapImageRep(data: searchableRender)!
        check(scanBitmap.pixelsWide == searchableBitmap.pixelsWide && scanBitmap.bitmapData!.pointee == searchableBitmap.bitmapData!.pointee, "OCR preserves scan dimensions and background")
        let bytes = scanBitmap.bytesPerRow * scanBitmap.pixelsHigh
        check(Data(bytes: scanBitmap.bitmapData!, count: bytes) == Data(bytes: searchableBitmap.bitmapData!, count: bytes), "Invisible text does not change rendered scan pixels")
        let ocrDoc = PDFDocument(); ocrDoc.insert(searchable, at: 0); let ocrURL = file("Searchable.pdf"); precondition(ocrDoc.write(to: ocrURL))
        let reopenedOCR = PDFDocument(url: ocrURL)!
        check(!reopenedOCR.findString("OCR SAMPLE", withOptions: []).isEmpty, "Saved/reopened OCR PDF supports standard PDF search")
        let selection = reopenedOCR.findString("ENGLISH", withOptions: []).first!
        check(selection.bounds(for: reopenedOCR.page(at: 0)!).minX >= 25 && selection.bounds(for: reopenedOCR.page(at: 0)!).minY > 330, "OCR selection lies over the recognized line")
        for rotation in [90,180,270] {
            let rotated = scan.copy() as! PDFPage; rotated.rotation = rotation; rotated.setBounds(CGRect(x: 10, y: 20, width: 380, height: 460), for: .cropBox)
            let fixed = try SearchableOCRService.searchablePage(rotated, lines: [line])
            check(fixed.rotation == rotation && fixed.bounds(for: .cropBox) == rotated.bounds(for: .cropBox) && (fixed.string ?? "").contains("OCR SAMPLE"), "OCR retains crop, rotation and selectable text for \(rotation)° page")
        }
        let realLines = try await OCRService.shared.recognizeLines(imageData: SearchableOCRService.render(scan), languages: ["en"])
        check(realLines.contains { $0.text.contains("OCR SAMPLE") } && realLines.allSatisfy { $0.bounds.width > 0 && $0.bounds.height > 0 }, "Vision produces real text and per-line bounding boxes")
        let o = model(scanURL); o.ocrLanguage = .english; o.recognizeSearchable(range: "1"); await wait(o)
        check(o.searchableLines[0]?.isEmpty == false && !o.isDirty, "OCR review preparation leaves the original document unchanged")
        if o.searchableLines[0]?.isEmpty == false { o.searchableLines[0]![0].text = "CORRECTED OCR SAMPLE" }
        try o.applySearchableOCR()
        check((o.session.page(at: 0)!.string ?? "").contains("CORRECTED"), "Corrected recognition text is used for invisible layer")
        o.undo(); check((o.session.page(at: 0)!.string ?? "").isEmpty, "OCR undo restores original scan page")
        o.redo(); check((o.session.page(at: 0)!.string ?? "").contains("CORRECTED"), "OCR redo restores searchable page")
        o.recognizeSearchable(range: "1"); await wait(o)
        check(o.searchableLines.isEmpty && (o.proNotice ?? "").contains("bỏ qua 1"), "Existing text layer is skipped to avoid duplicate OCR text")
        let stale = model(scanURL); stale.searchableLines = [0: [line]]; stale.searchableDocument = stale.session.document; stale.searchableRevision = stale.session.revision
        stale.insertBlankAfterCurrent()
        check(rejects { try stale.applySearchableOCR() }, "Stale OCR review cannot alter a changed document")
        let cancelOCR = model(scanURL); cancelOCR.ocrLanguage = .english; cancelOCR.recognizeSearchable(range: "1"); cancelOCR.cancelWork(); await wait(cancelOCR)
        check(!cancelOCR.isDirty && cancelOCR.searchableLines.isEmpty, "Cancel searchable OCR publishes no partial layer")

        // Build 56 removed PDF comparison.
        let json = try JSONEncoder().encode(results); try json.write(to: file("results.json"))
        print("RESULT: \(results.filter(\.passed).count) PASS / \(results.filter { !$0.passed }.count) FAIL")
        if results.contains(where: { !$0.passed }) { exit(1) }
    }
}

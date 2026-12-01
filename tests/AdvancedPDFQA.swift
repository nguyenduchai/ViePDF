import AppKit
import PDFKit

final class AppDelegate: NSObject {
    nonisolated(unsafe) static var pendingURLs: [URL] = []
}

@main struct AdvancedPDFQA {
    struct Result: Codable { let id: String; let passed: Bool; let detail: String }
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        UserDefaults.standard.register(defaults: ["autosave": false])
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MOPDF_DATA_DIRECTORY"]!)
        let fm = FileManager.default
        var results: [Result] = []
        func check(_ condition: Bool, _ detail: String) {
            let id = String(format: "ADV%03d", results.count+1)
            results.append(Result(id: id, passed: condition, detail: detail))
            print("\(condition ? "PASS" : "FAIL") [\(id)] \(detail)"); fflush(nil)
        }
        func file(_ name: String) -> URL { root.appendingPathComponent(name) }
        func scan(_ text: String = "VIOPDF SEARCHABLE SAMPLE", patch: NSColor = .red) -> PDFPage {
            let context = CGContext(data:nil,width:400,height:500,bitsPerComponent:8,bytesPerRow:1600,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(NSColor.white.cgColor);context.fill(CGRect(x:0,y:0,width:400,height:500))
            context.saveGState(); NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:false)
            text.draw(at: CGPoint(x: 28, y: 370), withAttributes: [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.black])
            NSGraphicsContext.restoreGraphicsState()
            context.restoreGState();context.setFillColor(patch.cgColor);context.fill(CGRect(x:50,y:70,width:90,height:60))
            let image = NSImage(cgImage:context.makeImage()!,size:CGSize(width:400,height:500))
            let page = PDFPage(image: image)!; page.setBounds(CGRect(x: 0, y: 0, width: 400, height: 500), for: .mediaBox)
            page.setBounds(CGRect(x: 0, y: 0, width: 400, height: 500), for: .cropBox)
            return page
        }
        func document(_ pages: [PDFPage]) -> PDFDocument {
            let d = PDFDocument(); for page in pages { d.insert(page, at: d.pageCount) }; return d
        }
        func copy(_ d: PDFDocument) throws -> PDFDocument { PDFDocument(data: try FormPDFWriter.data(d))! }
        func textPage(_ text: String = "Identical words", font: CGFloat = 20, y: CGFloat = 350) -> PDFPage {
            let data=NSMutableData(); var box=CGRect(x:0,y:0,width:400,height:500)
            let context=CGContext(consumer: CGDataConsumer(data:data)!, mediaBox:&box, nil)!
            context.beginPDFPage(nil); NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:false)
            text.draw(at:CGPoint(x:30,y:y),withAttributes:[.font:NSFont.systemFont(ofSize:font),.foregroundColor:NSColor.black])
            NSGraphicsContext.restoreGraphicsState(); context.endPDFPage(); context.closePDF()
            return PDFDocument(data:data as Data)!.page(at:0)!
        }
        // Build 56 removed PDF comparison and batch processing.

        let mixed=document([scan(),textPage("ALREADY SEARCHABLE"),scan("")])
        mixed.documentAttributes=[PDFDocumentAttribute.titleAttribute:"OCR metadata",PDFDocumentAttribute.authorAttribute:"VioPDF QA"]
        let outline=PDFOutline(),child=PDFOutline(),nested=PDFOutline()
        child.label="Recognized page";child.destination=PDFDestination(page:mixed.page(at:0)!,at:CGPoint(x:30,y:370));child.destination!.zoom=1.25
        nested.label="Second page";nested.destination=PDFDestination(page:mixed.page(at:1)!,at:CGPoint(x:30,y:350))
        child.insertChild(nested,at:0);outline.insertChild(child,at:0);mixed.outlineRoot=outline
        let link=PDFAnnotation(bounds:CGRect(x:20,y:10,width:70,height:25),forType:.link,withProperties:nil)
        link.action=PDFActionGoTo(destination:PDFDestination(page:mixed.page(at:0)!,at:CGPoint(x:30,y:370)));mixed.page(at:0)!.addAnnotation(link)
        let external=PDFAnnotation(bounds:CGRect(x:100,y:10,width:70,height:25),forType:.link,withProperties:nil)
        external.url=URL(string:"https://example.com");mixed.page(at:0)!.addAnnotation(external)
        var field=EditableFieldConfig();field.name="BatchField";field.kind = .text
        let widget=EditableFormService.make(field,bounds:CGRect(x:180,y:200,width:180,height:30));widget.widgetStringValue="Nguyễn Đức Hải";mixed.page(at:0)!.addAnnotation(widget)
        let mixedURL=file("Mixed.pdf");try FormPDFWriter.write(mixed,to:mixedURL)
        func background(_ page: PDFPage) throws -> String {
            let copy = page.copy() as! PDFPage
            for annotation in copy.annotations { copy.removeAnnotation(annotation) }
            return String(try PageRasterizer.raster(copy).pixels.hashValue)
        }
        let sourceHash=try background(mixed.page(at:0)!)
        var progress:[Double]=[]
        let searchable=try await SearchableOCRService.makeSearchable(mixed,languages:["en"]) { progress.append($0) }
        check(searchable.recognizedPages == 1 && searchable.skippedPages == 1 && searchable.emptyPages == 1 && searchable.lineCount > 0, "Batch OCR recognizes scan, skips persisted text and reports pages without recognized text")
        check(searchable.document !== mixed && !SearchableOCRService.hasStoredText(mixed.page(at:0)!), "Batch OCR operates on an isolated document")
        check(SearchableOCRService.hasStoredText(searchable.document.page(at:0)!) && (searchable.document.page(at:0)!.string ?? "").contains("SEARCHABLE"), "Batch OCR creates persisted searchable text")
        check(try background(searchable.document.page(at:0)!) == sourceHash, "Invisible batch OCR preserves the exact scan background pixels")
        check(searchable.document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "OCR metadata", "Batch OCR preserves document metadata")
        let newChild=searchable.document.outlineRoot!.child(at:0)!
        check(newChild.label == child.label && newChild.destination?.page === searchable.document.page(at:0) && abs(newChild.destination!.zoom-1.25)<0.01 && newChild.child(at:0)?.destination?.page === searchable.document.page(at:1), "Batch OCR remaps nested outline destinations and zoom after replacing pages")
        let newLink=searchable.document.page(at:0)!.annotations.first { $0.type == "Link" && $0.url == nil }!
        check((newLink.action as? PDFActionGoTo)?.destination.page === searchable.document.page(at:0), "Internal links on replaced pages retain their destination")
        check(searchable.document.page(at:0)!.annotations.contains { $0.url?.absoluteString == "https://example.com" }, "External links survive OCR page replacement")
        check(progress.last == 1 && zip(progress,progress.dropFirst()).allSatisfy { $0 <= $1 }, "OCR progress advances per page to completion")
        let output=file("Searchable-mixed.pdf");try FormPDFWriter.write(searchable.document,to:output)
        let reopened=PDFDocument(url:output)!
        check(!reopened.findString("SEARCHABLE",withOptions:[]).isEmpty, "Saved batch OCR remains searchable on reopen")
        check(reopened.page(at:0)!.annotations.first { $0.fieldName == "BatchField" }?.widgetStringValue == "Nguyễn Đức Hải", "Editable AcroForm values survive batch OCR and save")
        check(reopened.outlineRoot?.child(at:0)?.destination?.page === reopened.page(at:0), "Saved outline points to the OCR replacement page")
        let cancelledOCR=Task { @MainActor in _ = try await SearchableOCRService.makeSearchable(mixed,languages:["en"]) { _ in withUnsafeCurrentTask { $0?.cancel() } } }
        do { _=try await cancelledOCR.value;check(false,"Mid-document OCR cancellation aborts without altering source") } catch { check(error is CancellationError && !SearchableOCRService.hasStoredText(mixed.page(at:0)!),"Mid-document OCR cancellation aborts without altering source") }
        let encryptedURL=file("Encrypted.pdf");try FormPDFWriter.write(mixed,to:encryptedURL,options:[.userPasswordOption:"qa-password",.ownerPasswordOption:"qa-password"])
        let locked=PDFDocument(url:encryptedURL)!
        do { _=try await SearchableOCRService.makeSearchable(locked,languages:["en"]) { _ in };check(false,"Locked PDF is rejected by OCR service") } catch { check(true,"Locked PDF is rejected by OCR service") }
        let vietnamese=document([scan("VIỆT NAM 2026")])
        let vietnameseOCR=try await SearchableOCRService.makeSearchable(vietnamese,languages:["vi","en"]) { _ in }
        check(vietnameseOCR.recognizedPages == 1 && (vietnameseOCR.document.page(at:0)!.string ?? "").contains("2026"), "Vietnamese/English batch OCR recognizes the controlled Vietnamese sample")
        try FormPDFWriter.write(vietnameseOCR.document,to:file("Vietnamese-ocr.pdf"))
        let encryptedVM = ViewerViewModel(); encryptedVM.open(url: encryptedURL); encryptedVM.autosaveEnabled = false
        encryptedVM.passwordInput = "qa-password"; encryptedVM.unlock()
        let encryptedWorking = try SearchableOCRService.workingCopy(encryptedVM.session.document!)
        check(!encryptedWorking.isEncrypted && encryptedWorking.page(at:0)!.annotations.first { $0.fieldName == "BatchField" }?.widgetStringValue == "Nguyễn Đức Hải", "Working copy of encrypted PDF retains editable form values without retaining encryption")
        let oversized = PDFDocument(); for _ in 0..<501 { oversized.insert(PDFPage(),at:oversized.pageCount) }
        do { _=try await SearchableOCRService.makeSearchable(oversized,languages:["en"]) { _ in };check(false,"Oversized OCR file rejects before processing pages") } catch { check(true,"Oversized OCR file rejects before processing pages") }
        let radioSource = document([scan()])
        var radioConfig = EditableFieldConfig(); radioConfig.kind = .radio; radioConfig.name = "BatchRadio"; radioConfig.exportValue = "A"
        let radioA = EditableFormService.make(radioConfig,bounds:CGRect(x:200,y:160,width:24,height:24)); radioA.buttonWidgetState = .onState
        radioConfig.exportValue = "B"
        let radioB = EditableFormService.make(radioConfig,bounds:CGRect(x:250,y:160,width:24,height:24))
        radioSource.page(at:0)!.addAnnotation(radioA); radioSource.page(at:0)!.addAnnotation(radioB)
        let radioOCR = try await SearchableOCRService.makeSearchable(radioSource,languages:["en"]) { _ in }
        let radioURL = file("Radio-ocr.pdf");try FormPDFWriter.write(radioOCR.document,to:radioURL)
        let radioRead = PDFDocument(url:radioURL)!.page(at:0)!.annotations.filter { $0.widgetControlType == .radioButtonControl }
        check(radioRead.count == 2 && radioRead.filter { $0.buttonWidgetState == .onState }.count == 1, "OCR replacement retains two radio buttons and one selected value after save")
        try JSONEncoder().encode(results).write(to:file("results.json"))
        print("RESULT: \(results.filter(\.passed).count) PASS / \(results.filter { !$0.passed }.count) FAIL")
        if results.contains(where:{ !$0.passed }) { exit(1) }
    }
}

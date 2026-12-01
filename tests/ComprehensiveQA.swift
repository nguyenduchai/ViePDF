import AppKit
import PDFKit
import SwiftUI

final class AppDelegate: NSObject {
    nonisolated(unsafe) static var pendingURLs: [URL] = []
}

private final class LockObservation: @unchecked Sendable {
    private let lock=NSLock()
    private var value=false
    var changed:Bool {
        get { lock.lock();defer{lock.unlock()};return value }
        set { lock.lock();defer{lock.unlock()};value=newValue }
    }
}

/// Tests production services with disposable PDF/files and isolated preferences.
/// Failures are collected so one defect does not conceal other functional groups.
@main
struct ComprehensiveQA {
    struct Result: Codable { let id: String; let passed: Bool; let detail: String }
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MOPDF_DATA_DIRECTORY"]!)
        UserDefaults.standard.register(defaults: ["autosave": false])
        var results: [Result] = []
        func check(_ id: String, _ condition: @autoclosure () -> Bool, _ detail: String) {
            let pass = condition(); results.append(Result(id:id, passed:pass, detail:detail))
            print("\(pass ? "PASS" : "FAIL") [\(id)] \(detail)"); fflush(nil)
        }
        func rejects(_ body: () throws -> Void) -> Bool { do { try body(); return false } catch { return true } }
        func url(_ name: String) -> URL { root.appendingPathComponent(name) }
        func fixture(_ name: String, pages: Int = 3) -> URL {
            let output = url(name + ".pdf")
            var box = CGRect(x:0, y:0, width:300, height:400)
            let ctx = CGContext(output as CFURL, mediaBox:&box, nil)!
            for p in 0..<pages {
                ctx.beginPDFPage(nil)
                ctx.setFillColor(NSColor.red.cgColor); ctx.fill(CGRect(x:0,y:200,width:150,height:200))
                ctx.setFillColor(NSColor.blue.cgColor); ctx.fill(CGRect(x:150,y:200,width:150,height:200))
                ctx.setFillColor(NSColor.green.cgColor); ctx.fill(CGRect(x:0,y:0,width:150,height:200))
                ctx.setFillColor(NSColor.yellow.cgColor); ctx.fill(CGRect(x:150,y:0,width:150,height:200))
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext:ctx, flipped:false)
                "QA PAGE \(p+1) SECRET \(name)".draw(at:CGPoint(x:20,y:350),withAttributes:[.font:NSFont.systemFont(ofSize:16),.foregroundColor:NSColor.white])
                NSGraphicsContext.restoreGraphicsState(); ctx.endPDFPage()
            }
            ctx.closePDF(); return output
        }
        func model(_ file: URL) -> ViewerViewModel { let m=ViewerViewModel();m.open(url:file);m.makeQAWorkingCopy();m.autosaveEnabled=false;return m }
        func pixels(_ p:PDFPage) -> NSBitmapImageRep { NSBitmapImageRep(data:p.thumbnail(of:CGSize(width:300,height:400),for:.cropBox).tiffRepresentation!)! }
        func color(_ p:PDFPage, x:Double, y:Double) -> NSColor {
            let image=pixels(p)
            return image.colorAt(x:Int(Double(image.pixelsWide)*x),y:Int(Double(image.pixelsHigh)*y))!.usingColorSpace(.deviceRGB)!
        }
        let source=fixture("source")
        let s=PDFDocumentSession();try s.open(url:source)
        check("A01",s.pageCount==3 && !s.isLocked,"Valid PDF opens with expected pages")
        try Data("not a PDF".utf8).write(to:url("corrupt.pdf"))
        check("A02",rejects{try PDFDocumentSession().open(url:url("corrupt.pdf"))},"Invalid PDF rejects without crashing")
        try Data().write(to:url("empty.pdf"))
        check("A03",rejects{try PDFDocumentSession().open(url:url("empty.pdf"))},"Zero-byte PDF rejects")
        check("A04",rejects{try PDFDocumentSession().open(url:url("missing.pdf"))},"Missing PDF rejects")
        check("A05",s.page(at:-1)==nil && s.page(at:3)==nil,"Invalid page indices return no page")
        let oldDoc=s.document
        _=rejects{try s.open(url:url("corrupt.pdf"))}
        check("A06",s.document===oldDoc && s.url==source,"Failed open preserves existing session")
        check("A07",rejects{try PDFDocumentSession().save(to:url("no-document.pdf"))},"Save without document reports failure")
        check("A08",rejects{try s.save(to:url("missing-folder/out.pdf"))},"Unwritable destination reports save failure")
        let opening=model(source);opening.open(url:url("corrupt.pdf"));opening.open(url:source)
        check("A09",opening.errorMessage==nil && opening.pageCount==3,"Successful open clears the previous open error")
        let failedWorkspace=DocumentWorkspace(), failedItemID=UUID()
        let failedTab=failedWorkspace.open(url:url("corrupt.pdf"),itemID:failedItemID)
        let retriedTab=failedWorkspace.open(url:url("corrupt.pdf"),itemID:failedItemID)
        check("A10",failedTab==retriedTab && failedWorkspace.openTabs.count==1 && failedWorkspace.tabTitles.count==1,"Reopening an invalid PDF cannot duplicate a tab ID or crash tab titles")
        let otherTab=failedWorkspace.open(url:source,itemID:failedItemID)
        check("A11",otherTab != failedTab && failedWorkspace.openTabs.count==2 && failedWorkspace.viewModels[otherTab]?.pageCount==3,"Reusing a library ID for a different URL preserves the existing tab")
        failedWorkspace.close(failedTab)
        check("A12",failedWorkspace.open(url:url("corrupt.pdf"),itemID:failedItemID)==failedItemID && Set(failedWorkspace.openTabs).count==failedWorkspace.openTabs.count,"Closing and reopening a failed tab keeps tab identities unique")

        let encrypted=url("encrypted.pdf")
        check("S01",SecurityService.writeEncrypted(s.document!,to:encrypted,userPassword:"qa-user",ownerPassword:""),"Encryption accepts omitted owner password")
        let locked=PDFDocument(url:encrypted)!
        check("S02",locked.isLocked,"Encrypted PDF requires a password even with omitted owner")
        check("S03",!locked.unlock(withPassword:"wrong"),"Wrong password does not unlock")
        check("S04",locked.unlock(withPassword:"qa-user") && locked.pageCount==3,"Correct user password opens all pages")
        check("S05",!SecurityService.writeEncrypted(s.document!,to:url("no-password.pdf"),userPassword:"",ownerPassword:""),"Empty user password rejects encryption")
        check("S06",SecurityService.writeOptimized(s.document!,to:url("optimized.pdf")) && PDFDocument(url:url("optimized.pdf"))?.pageCount==3,"Optimized export remains readable")
        let unlockModel=model(encrypted)
        check("S07",unlockModel.passwordNeeded && !unlockModel.canEdit,"Locked PDF disables edits and requests password")
        unlockModel.passwordInput="wrong";unlockModel.unlock()
        check("S08",unlockModel.passwordNeeded && unlockModel.errorMessage != nil,"Wrong password keeps locked state and reports error")
        unlockModel.passwordInput="qa-user";unlockModel.unlock();unlockModel.makeQAWorkingCopy()
        check("S09",!unlockModel.passwordNeeded && unlockModel.canEdit && unlockModel.errorMessage==nil,"Correct password enables editing and clears password error")
        let observedLock=PDFDocumentSession();try observedLock.open(url:encrypted)
        let lockObservation=LockObservation()
        withObservationTracking { _=observedLock.isLocked } onChange: { lockObservation.changed=true }
        _=observedLock.unlock(password:"qa-user")
        check("S10",lockObservation.changed && !observedLock.isLocked,"Unlock invalidates lock observation so editing controls enable immediately")

        let first=s.page(at:0)!
        let extracted=try DocumentProcessor.extract(s,range:0..<2)
        check("P01",extracted.pageCount==2 && extracted.page(at:0)?.string?.contains("PAGE 1")==true,"Extract preserves selected pages and order")
        check("P02",first.document===s.document && s.document?.index(for:first)==0,"Extract leaves source page ownership intact")
        check("P03",extracted.page(at:0) !== first,"Extracted page is independent of source")
        extracted.page(at:0)?.rotation=90
        check("P04",first.rotation==0,"Editing extracted PDF does not alter original PDF")
        check("P05",rejects{_=try DocumentProcessor.extract(s,range:0..<0)},"Empty extraction rejects")
        check("P06",rejects{_=try DocumentProcessor.extract(s,range:0..<5)},"Out-of-range extraction rejects")
        let swap=model(fixture("swap"));let swapPages=(0..<3).map{swap.session.page(at:$0)!}
        DocumentProcessor.exchange(swap.session,0,2)
        check("P07",swap.session.page(at:0)===swapPages[2] && swap.session.page(at:1)===swapPages[1] && swap.session.page(at:2)===swapPages[0],"Exchange swaps nonadjacent pages without moving the middle")
        let merged=model(fixture("merge"));let mergePage=merged.session.page(at:0)!
        merged.mergePDFs(urls:[fixture("valid-merge",pages:1),url("corrupt.pdf")])
        check("P08",merged.pageCount==3 && merged.session.page(at:0)===mergePage && !merged.isDirty,"Mixed valid/invalid merge is atomic and preserves original")
        merged.open(url:merged.session.url!); merged.autosaveEnabled=false
        _=SecurityService.writeEncrypted(PDFDocument(url:source)!,to:url("merge-locked.pdf"),userPassword:"qa-user",ownerPassword:"qa-owner")
        merged.mergePDFs(urls:[url("merge-locked.pdf")])
        check("P09",merged.pageCount==3 && merged.errorMessage != nil,"Locked PDF cannot silently merge blank pages")
        merged.open(url:merged.session.url!); merged.autosaveEnabled=false
        let restoredMergePage=merged.session.page(at:0)!
        merged.errorMessage=nil;merged.mergePDFs(urls:[fixture("merge-ok",pages:2)])
        check("P10",merged.pageCount==5 && merged.isDirty && merged.canUndo,"Successful merge has undo and dirty state")
        merged.undo();check("P11",merged.pageCount==3 && merged.session.page(at:0)===restoredMergePage,"Merge undo restores exactly the source")
        merged.extractPages(from:3,to:1)
        check("P12",merged.errorMessage != nil && merged.pageCount==3,"Reversed extraction range reports an error without crashing")

        let clean=PDFDocument(url:source)!
        var progress:[Double]=[]
        let compressed=try await DocumentProcessor.compressedDocument(clean,quality:.medium,onProgress:{progress.append($0)})
        check("E01",compressed.pageCount==3 && progress.count==3 && progress.last==1,"Compression processes all pages and progress reaches one")
        check("E02",compressed.page(at:0)!.bounds(for:.mediaBox).size==clean.page(at:0)!.bounds(for:.mediaBox).size,"Compression preserves physical page size")
        check("E03",color(compressed.page(at:0)!,x:0.25,y:0.25).redComponent>0.9,"Compression preserves image orientation")
        check("E04",clean.page(at:0)?.string?.contains("SECRET")==true,"Compression never destroys source text")
        let cancel=Task { @MainActor in _ = try await DocumentProcessor.compressedDocument(clean,quality:.medium) }
        cancel.cancel();var cancelled=false
        do {_=try await cancel.value} catch is CancellationError {cancelled=true} catch {}
        check("E05",cancelled && clean.pageCount==3,"Cancelled compression throws cancellation and preserves original")
        let out=url("images");try FileManager.default.createDirectory(at:out,withIntermediateDirectories:true)
        let exported=try await DocumentProcessor.exportAllPages(s,format:.png,maxDimension:1200,to:out,range:1..<3)
        check("E06",exported==2 && FileManager.default.fileExists(atPath:out.appendingPathComponent("trang-2.png").path) && !FileManager.default.fileExists(atPath:out.appendingPathComponent("trang-1.png").path),"PNG range exports exactly selected page numbers")
        let exportImage=NSBitmapImageRep(data:try Data(contentsOf:out.appendingPathComponent("trang-2.png")))!
        check("E07",max(exportImage.pixelsWide,exportImage.pixelsHigh)>=1190,"Image export honors requested resolution above page point size")
        let jpg=try await DocumentProcessor.exportAllPages(s,format:.jpeg,to:out,range:0..<1)
        check("E08",jpg==1 && NSImage(contentsOf:out.appendingPathComponent("trang-1.jpeg")) != nil,"JPEG export decodes correctly")
        var badExport=false;do{_=try await DocumentProcessor.exportAllPages(s,format:.png,to:out,range:5..<7)}catch{badExport=true}
        check("E09",badExport,"Invalid image range reports error")
        let fullText=DocumentProcessor.fullText(s,maxPages:1,maxChars:12)
        check("E10",fullText.count<=12 && !fullText.contains("PAGE 2"),"Text extraction respects page and character limits")
        check("E11",DocumentProcessor.fullText(s,maxPages:-1,maxChars:-1).isEmpty,"Negative text limits do not crash")
        let rotatedCompress=PDFDocument(url:source)!;rotatedCompress.page(at:0)!.rotation=90
        let rotatedCompressed=try await DocumentProcessor.compressedDocument(rotatedCompress,quality:.low)
        check("E12",rotatedCompressed.page(at:0)!.bounds(for:.mediaBox).size==CGSize(width:400,height:300),"Compression preserves rotated physical page orientation")

        let forms=model(fixture("forms",pages:1));let formPage=forms.session.page(at:0)!
        let inkPath=NSBezierPath();inkPath.move(to:CGPoint(x:20,y:90));inkPath.line(to:CGPoint(x:200,y:90))
        let ink=AnnotationService.addInkPath(in:forms.session,pageIndex:0,path:inkPath,color:.red,width:3)!
        let text=PDFAnnotation(bounds:CGRect(x:20,y:120,width:180,height:25),forType:.widget,withProperties:nil)
        text.widgetFieldType = .text;text.fieldName="Họ tên";text.widgetStringValue=""
        formPage.addAnnotation(text)
        let tick=PDFAnnotation(bounds:CGRect(x:20,y:150,width:20,height:20),forType:.widget,withProperties:nil)
        tick.widgetFieldType = .button;tick.fieldName="Đồng ý";formPage.addAnnotation(tick)
        forms.refreshFormFields();let textField=forms.formFields.first{$0.kind=="Chữ"}!,tickField=forms.formFields.first{$0.kind=="Tick"}!
        forms.setFormText(field:textField,value:"Nguyễn Văn Mẫu");forms.setFormBool(field:tickField,on:true)
        check("F01",text.widgetStringValue=="Nguyễn Văn Mẫu" && tick.buttonWidgetState == .onState,"Form text and checkbox update independently")
        check("F02",forms.canUndo,"Form edits support document undo")
        forms.undo();check("F06",tick.buttonWidgetState == .offState && text.widgetStringValue=="Nguyễn Văn Mẫu","Checkbox undo preserves the text field")
        forms.redo();check("F07",tick.buttonWidgetState == .onState,"Checkbox redo restores checked state")
        forms.selectObjects([PDFObjectRef(page:formPage,annotation:ink)]);forms.removeSelectedObjects()
        let liveField=forms.formFields.first{$0.kind=="Chữ"}!
        forms.setFormText(field:liveField,value:"Sau xóa nét")
        check("F03",text.widgetStringValue=="Sau xóa nét" && tick.fieldName=="Đồng ý","Form identity refreshes after earlier annotation deletion")
        forms.clearForm();check("F04",text.widgetStringValue=="" && tick.buttonWidgetState == .offState,"Clear form resets text and checkbox")
        forms.undo();check("F08",text.widgetStringValue=="Sau xóa nét" && tick.buttonWidgetState == .onState,"One undo restores all cleared form values")
        forms.redo()
        text.widgetStringValue="Native widget edit";forms.observeFormChanges();forms.undo()
        check("F09",text.widgetStringValue=="","Direct widget change joins document undo history")
        forms.redo()
        var formSaved=false;forms.save{formSaved=$0}
        check("F05",formSaved && PDFDocument(url:forms.session.url!)?.page(at:0)?.annotations.contains{$0.fieldName=="Họ tên"}==true,"Forms persist through normal save and reopen")

        let protect=model(fixture("redaction",pages:2));protect.searchText="SECRET";protect.redactSearchResults()
        check("R01",protect.redactedPages==[0,1],"Redaction targets every matching page")
        protect.burnRedactedPages()
        check("R02",protect.session.document?.string?.contains("SECRET") != true && protect.redactedPages.isEmpty,"Burn removes selectable source text and cover annotations")
        protect.undo();check("R03",protect.session.document?.string?.contains("SECRET")==true && protect.redactedPages==[0,1],"Burn undo restores original text and covers")
        protect.redo();check("R04",protect.session.document?.string?.contains("SECRET") != true,"Burn redo removes original text again")
        var redactedSaved=false;protect.save{redactedSaved=$0}
        check("R05",redactedSaved && PDFDocument(url:protect.session.url!)?.string?.contains("SECRET") != true,"Saved burned PDF has no selectable secret")

        let cropDoc=PDFDocument(url:source)!;let cp=cropDoc.page(at:0)!
        let quad=[CGPoint(x:0,y:400),CGPoint(x:150,y:400),CGPoint(x:150,y:200),CGPoint(x:0,y:200)]
        let cropped=CropService.cropPage(cp,quad:quad,scale:1)
        check("C01",cropped != nil && color(cropped!,x:0.5,y:0.5).redComponent>0.9,"Crop selects expected region and orientation")
        cp.setBounds(CGRect(x:50,y:60,width:220,height:300),for:.cropBox)
        let offsetQuad=[CGPoint(x:50,y:350),CGPoint(x:140,y:350),CGPoint(x:140,y:220),CGPoint(x:50,y:220)]
        let offsetCrop=CropService.cropPage(cp,quad:offsetQuad,scale:1)
        check("C02",offsetCrop != nil && color(offsetCrop!,x:0.9,y:0.5).redComponent>0.9 && color(offsetCrop!,x:0.9,y:0.5).blueComponent<0.2,"Crop subtracts cropBox origin before mapping points to pixels")
        cp.rotation=90
        let rotatedCrop=CropService.cropPage(cp,quad:offsetQuad,scale:1)
        check("C03",rotatedCrop != nil && color(rotatedCrop!,x:0.5,y:0.5).redComponent>0.9 && color(rotatedCrop!,x:0.5,y:0.5).blueComponent<0.2,"Crop maps rotated page coordinates to rendered pixels")
        check("C04",CropService.cropPage(cp,quad:[.zero,.zero,.zero,.zero],scale:1)==nil,"Degenerate crop fails safely")
        check("C05",CropService.cropPage(cp,quad:[CGPoint(x:0,y:0),CGPoint(x:200,y:200),CGPoint(x:0,y:200),CGPoint(x:200,y:0)],scale:1)==nil,"Crossed crop quadrilateral rejects")
        check("C06",CropService.cropPage(cp,quad:offsetQuad,scale:0)==nil,"Zero crop scale rejects")
        let cropModel=model(fixture("crop-vm",pages:1));cropModel.cropQuad=quad;let cropOriginal=cropModel.session.page(at:0)!
        cropModel.applyCrop();cropModel.undo()
        check("C07",cropModel.session.page(at:0)===cropOriginal && cropModel.session.document?.string?.contains("SECRET")==true,"Crop undo restores exact original page including selectable text")

        // Build 56 removed batch processing (B01–B06).
        // Build 56 removed settings backup/restore and Spotlight indexing (K01–K05, K08–K10).
        let sig=SavedSignature(name:"Ký tên",strokes:[[UnitPoint(x:0,y:0),UnitPoint(x:1,y:1)]])
        let store=SignatureStore();store.add(name:"  Nguyễn  ",strokes:sig.strokes,lineWidth:2)
        let signatureID=store.items[0].id
        check("K06",SignatureStore().items.first?.name=="Nguyễn","Signature store persists and trims name")
        store.remove(id:signatureID);check("K07",!SignatureStore().items.contains{$0.id==signatureID},"Removing signature persists")

        let outlineRoot=PDFOutline(), parent=PDFOutline(), child=PDFOutline()
        parent.label="Chương";parent.destination=PDFDestination(page:s.page(at:0)!,at:.zero)
        child.label="Mục";child.destination=PDFDestination(page:s.page(at:1)!,at:.zero)
        parent.insertChild(child,at:0);outlineRoot.insertChild(parent,at:0);s.document!.outlineRoot=outlineRoot
        let nodes=OutlineService.outline(s)
        check("O01",nodes.count==2 && nodes[0].pageIndex==0 && nodes[1].depth==1 && nodes[1].pageIndex==1,"Nested outline resolves destinations and depth")
        let ocrImage=NSImage(size:CGSize(width:1000,height:500))
        ocrImage.lockFocus();NSColor.white.setFill();NSBezierPath(rect:CGRect(x:0,y:0,width:1000,height:500)).fill()
        "REALTIME PDF TEST 12345".draw(at:CGPoint(x:40,y:230),withAttributes:[.font:NSFont.systemFont(ofSize:50),.foregroundColor:NSColor.black])
        "Nguyễn Văn Mẫu".draw(at:CGPoint(x:40,y:120),withAttributes:[.font:NSFont.systemFont(ofSize:50),.foregroundColor:NSColor.black]);ocrImage.unlockFocus()
        let recognized=try await OCRService.shared.recognize(imageData:DocumentProcessor.pngData(for:ocrImage)!,languages:["en-US"])
        check("O02",recognized.contains("REALTIME") && recognized.contains("12345"),"Vision OCR recognizes known image text")
        var badOCR=false;do{_=try await OCRService.shared.recognize(imageData:Data([0,1,2]),languages:["en-US"])}catch{badOCR=true}
        check("O03",badOCR,"Invalid image reports OCR error")
        do {
            let vietnamese=try await OCRService.shared.recognize(imageData:DocumentProcessor.pngData(for:ocrImage)!,languages:OCRLanguage.vietnameseEnglish.recognitionLanguages)
            check("O05",vietnamese.contains("Nguyễn Văn Mẫu"),"Default Vietnamese and English OCR recognizes Vietnamese diacritics")
        } catch { check("O05",false,"Default OCR language failed: \(error.localizedDescription)") }
        do {
            let vietnamese=try await OCRService.shared.recognize(imageData:DocumentProcessor.pngData(for:ocrImage)!,languages:OCRLanguage.vietnamese.recognitionLanguages)
            check("O06",vietnamese.contains("Nguyễn Văn Mẫu"),"Vietnamese-only OCR recognizes Vietnamese diacritics")
        } catch { check("O06",false,"Vietnamese OCR failed: \(error.localizedDescription)") }
        let ocrModel=model(fixture("ocr-before",pages:3));ocrModel.ocrLanguage = .english
        ocrModel.recognizeAllPages();await Task.yield()
        ocrModel.open(url:fixture("ocr-after",pages:1));ocrModel.autosaveEnabled=false
        try await Task.sleep(for:.seconds(2))
        check("O04",ocrModel.ocrTextByPage.isEmpty && !ocrModel.ocrRunning,"Cancelled OCR cannot write stale results into a newly opened document")

        let tx=model(fixture("transactions",pages:2)), page=PDFDocument(url:source)!.page(at:0)!
        let txPage=tx.session.page(at:0)!
        let txInk=AnnotationService.addInkPath(in:tx.session,pageIndex:0,path:inkPath,color:.red,width:3)!
        tx.selectObjects([PDFObjectRef(page:txPage,annotation:txInk)])
        tx.changeSelectedStyle(width:9)
        tx.rotateSelectedPages();tx.undo()
        check("T01",txPage.rotation==0 && txInk.border?.lineWidth==9,"Page undo follows a previously committed realtime style change")
        tx.undo();check("T02",txInk.border?.lineWidth==3,"Second undo restores the preceding style transaction")
        tx.redo();tx.redo()
        tx.finishInlineEditing={false};tx.undo()
        check("T03",txPage.rotation==90,"Undo waits for unfinished IME composition")
        tx.finishInlineEditing=nil;tx.undo()
        tx.selectObjects([PDFObjectRef(page:txPage,annotation:txInk)])
        tx.selectedPageIndices=[0];tx.deleteSelectedPages()
        check("T04",tx.selectedObjects.isEmpty && tx.pageCount==1,"Deleted page cannot retain editable object selection")
        tx.undo()
        tx.selectObjects([PDFObjectRef(page:page,annotation:txInk)])
        check("T05",tx.selectedObjects.isEmpty,"Objects belonging to another document cannot be selected")
        tx.selectObjects([]);let txRevision=tx.session.revision
        tx.eraseInk(page:txPage,at:CGPoint(x:290,y:10),radius:4,whole:false);tx.commitObjectEdit()
        check("T06",tx.session.revision==txRevision,"Eraser miss does not dirty or create an undo action")
        tx.selectObjects([PDFObjectRef(page:txPage,annotation:txInk)])
        let savedRect=tx.objectBounds!
        tx.beginObjectEdit();tx.previewTransform(from:savedRect,to:savedRect.offsetBy(dx:5,dy:0));tx.objectPointerGesture=true
        tx.redo();tx.objectPointerGesture=false
        check("T07",tx.objectBounds==savedRect,"Redo cancels an unfinished pointer gesture without committing it")
        let big=fixture("large-500",pages:500), started=Date(), bigSession=PDFDocumentSession();try bigSession.open(url:big)
        check("D01",bigSession.pageCount==500 && Date().timeIntervalSince(started)<10,"500-page fixture opens within ten seconds on this machine")
        print("METRIC open500_seconds=\(Date().timeIntervalSince(started))")
        let workModel=model(big);workModel.compressAndSave(quality:.low);await Task.yield();workModel.cancelWork();workModel.compressAndSave(quality:.low)
        await Task.yield()
        check("D02",workModel.compressRunning,"Cancelled previous compression cannot clear the newer running task")
        workModel.cancelWork();await Task.yield()
        check("D03",!workModel.compressRunning && PDFDocument(url:big)?.pageCount==500,"Cancelling compression stops running state and preserves the source file")
        let autosaveModel=model(fixture("toggle-autosave",pages:1));autosaveModel.autosaveEnabled=true
        autosaveModel.rotateSelectedPages();autosaveModel.autosaveEnabled=false
        try await Task.sleep(for:.seconds(2))
        check("D05",autosaveModel.isDirty && PDFDocument(url:autosaveModel.session.url!)?.page(at:0)?.rotation==0,"Disabling autosave cancels already scheduled writes")
        let lifecycle=DocumentWorkspace();let lifecycleID=lifecycle.open(url:fixture("close-guard",pages:1))
        let lifecycleModel=lifecycle.viewModels[lifecycleID]!;lifecycleModel.makeQAWorkingCopy();lifecycleModel.autosaveEnabled=false
        let lifecyclePage=lifecycleModel.session.page(at:0)!, lifecycleText=lifecycleModel.makePlacedObject(tool:.text,page:lifecyclePage,rect:CGRect(x:20,y:100,width:200,height:40))!
        lifecyclePage.addAnnotation(lifecycleText);lifecycleModel.selectObjects([PDFObjectRef(page:lifecyclePage,annotation:lifecycleText)])
        lifecycleModel.previewSelectedText("Chưa lưu",coalescing:false)
        check("W01",lifecycle.prepareToClose() && lifecycle.dirtyModels.count==1,"Window close detects uncommitted realtime text after finalizing it")
        lifecycleModel.finishInlineEditing={false}
        check("W02",!lifecycle.prepareToClose(),"Window close waits for native composition to finish")
        lifecycleModel.finishInlineEditing=nil;lifecycleModel.autosaveEnabled=true;lifecycleModel.rotateSelectedPages();lifecycle.cancelAllWork()
        try await Task.sleep(for:.seconds(2))
        check("W03",PDFDocument(url:lifecycleModel.session.url!)?.page(at:0)?.rotation==0,"Discarding window cancels pending autosave instead of writing after close")
        var savedAtClose=false;WorkspaceLifecycleRegistry.save(lifecycle.dirtyModels){savedAtClose=$0}
        check("W04",savedAtClose && lifecycle.dirtyModels.isEmpty,"Save-all finishes only after every document is persisted")
        lifecycle.close(lifecycleID)

        // Default-app requests use injected handlers: never change the user's
        // global PDF association while running automated regression.
        let selfApp=url("VioPDF.app"),previewApp=url("Preview.app")
        var handler:URL?=previewApp,defaultRequests=0
        let defaultApp=DefaultPDFApplication(applicationURL:selfApp,bundleIdentifier:nil,
            readHandler:{handler},setHandler:{ requested in defaultRequests += 1;handler=requested })
        check("G01",!defaultApp.isDefault && defaultApp.currentApplicationName=="Preview","Default-app setting reads the system handler instead of a stored toggle")
        await defaultApp.makeDefault()
        check("G02",defaultApp.isDefault && defaultRequests==1 && defaultApp.notice != nil && !defaultApp.isChanging,"Successful request is confirmed by reading the handler again")
        await defaultApp.makeDefault()
        check("G03",defaultRequests==1,"Already-default application does not repeat a system request")
        handler=previewApp;defaultApp.refresh()
        check("G04",!defaultApp.isDefault && defaultApp.currentApplicationName=="Preview","External default-app changes update on refresh")
        let unchanged=DefaultPDFApplication(applicationURL:selfApp,bundleIdentifier:nil,
            readHandler:{previewApp},setHandler:{_ in})
        await unchanged.makeDefault()
        check("G05",!unchanged.isDefault && unchanged.showFinderGuide && !unchanged.isChanging,"A completed request with an unchanged handler cannot report success")
        let denied=DefaultPDFApplication(applicationURL:selfApp,bundleIdentifier:nil,
            readHandler:{previewApp},setHandler:{_ in throw NSError(domain:NSOSStatusErrorDomain,code:-54)})
        await denied.makeDefault()
        check("G06",!denied.isDefault && denied.notice != nil && denied.showFinderGuide && !denied.isChanging,"Permission failure shows Finder instructions and clears busy state")
        let cancelledDefaultApp=DefaultPDFApplication(applicationURL:selfApp,bundleIdentifier:nil,
            readHandler:{previewApp},setHandler:{_ in throw NSError(domain:NSCocoaErrorDomain,code:NSUserCancelledError)})
        await cancelledDefaultApp.makeDefault()
        check("G07",!cancelledDefaultApp.isDefault && cancelledDefaultApp.notice?.contains("hủy")==true && !cancelledDefaultApp.showFinderGuide,"System cancellation is not retried or reported as success")
        let unknown=DefaultPDFApplication(applicationURL:selfApp,bundleIdentifier:nil,
            readHandler:{nil},setHandler:{_ in})
        check("G08",!unknown.isDefault && unknown.currentApplicationName=="Chưa xác định","Missing handler is represented without a false default status")
        var overlappingRequests=0
        let overlapping=DefaultPDFApplication(applicationURL:selfApp,bundleIdentifier:nil,
            readHandler:{previewApp},setHandler:{_ in overlappingRequests += 1;try await Task.sleep(for:.milliseconds(20))})
        let pendingDefault=Task { @MainActor in await overlapping.makeDefault() }
        while overlappingRequests==0 {await Task.yield()}
        await overlapping.makeDefault();await pendingDefault.value
        check("G09",overlappingRequests==1 && !overlapping.isChanging,"Repeated clicks while awaiting macOS issue only one request")

        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        try encoder.encode(results).write(to:url("results.json"),options:.atomic)
        let failed=results.filter{!$0.passed}
        print("TOTAL \(results.count); PASS \(results.count-failed.count); FAIL \(failed.count)")
        print("Fixtures: \(root.path)")
        if !failed.isEmpty {exit(1)}
    }
}

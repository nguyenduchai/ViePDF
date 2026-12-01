import AppKit
import PDFKit
import SwiftUI

// Standalone regression executable compiles the app's real production sources.
final class AppDelegate: NSObject {
    nonisolated(unsafe) static var pendingURLs: [URL] = []
}

@main
struct WorkspaceRegression {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MOPDF_DATA_DIRECTORY"] ?? "/tmp/MoPDF-workspace-tests")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        UserDefaults.standard.register(defaults: ["autosave": false, "showDocSidebar": true])
        var checks = 0
        func check(_ condition: @autoclosure () -> Bool, _ label: String) {
            if !condition() { print("FAIL: \(label)"); exit(1) }
            checks += 1
            print("PASS: \(label)")
        }
        func fixture(_ name: String, pages: Int = 4) -> URL {
            let url = root.appendingPathComponent(name + ".pdf")
            var bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
            let context = CGContext(url as CFURL, mediaBox: &bounds, nil)!
            for index in 0..<pages {
                context.beginPDFPage(nil)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
                let title = "MoPDF · Tài liệu kiểm thử"
                title.draw(at: CGPoint(x: 55, y: 765), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 26), .foregroundColor: NSColor.systemBlue])
                "Trang \(index + 1) · \(name)".draw(at: CGPoint(x: 55, y: 727), withAttributes: [.font: NSFont.systemFont(ofSize: 16)])
                "Nội dung mẫu để kiểm tra tìm kiếm, chú thích và quản lý trang.".draw(at: CGPoint(x: 55, y: 680), withAttributes: [.font: NSFont.systemFont(ofSize: 14)])
                "Alpha keyword \(index + 1) · SECRET-REVIEW".draw(at: CGPoint(x: 55, y: 640), withAttributes: [.font: NSFont.systemFont(ofSize: 15)])
                NSGraphicsContext.restoreGraphicsState()
                context.endPDFPage()
            }
            context.closePDF()
            return url
        }
        let workspace = DocumentWorkspace()
        var ids: [UUID] = []
        for index in 0..<8 { ids.append(workspace.open(url: fixture("Tai-lieu-\(index + 1)"))) }
        check(workspace.openTabs.count == 8, "8 PDFs remain in independent tabs")
        check(workspace.viewModels.values.allSatisfy { $0.pageCount == 4 }, "Opening multiple PDFs never merges page counts")
        let firstID = workspace.open(url: root.appendingPathComponent("Tai-lieu-1.pdf"))
        check(firstID == ids[0] && workspace.openTabs.count == 8, "Opening the same URL reuses its tab")
        let alias = root.appendingPathComponent("Alias.pdf")
        try? FileManager.default.removeItem(at: alias)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: root.appendingPathComponent("Tai-lieu-1.pdf"))
        check(workspace.open(url: alias) == firstID, "Symlink URL reuses the same document")
        workspace.move(ids[7], before: firstID)
        check(workspace.openTabs.first == ids[7], "Tab drag ordering persists")
        let renamed = workspace.viewModels[ids[7]]!
        renamed.session.adoptSavedURL(root.appendingPathComponent("Renamed.pdf"))
        check(workspace.tabTitles[ids[7]] == "Renamed.pdf", "Tab title follows a changed save destination")
        renamed.session.adoptSavedURL(root.appendingPathComponent("Tai-lieu-8.pdf"))
        let model = workspace.viewModels[firstID]!
        model.makeQAWorkingCopy()
        model.autosaveEnabled = false
        let originals = (0..<4).map { model.session.page(at: $0)! }
        model.movePages([0, 2], before: 4)
        check(model.session.page(at: 0) === originals[1] && model.session.page(at: 2) === originals[0], "Moving selected pages preserves original PDFPage objects and ordering")
        model.undo()
        check((0..<4).allSatisfy { model.session.page(at: $0) === originals[$0] }, "Undo page move restores the document")
        model.redo()
        check(model.session.page(at: 3) === originals[2], "Redo page move restores the moved group")
        model.undo()
        model.selectPage(0)
        model.selectPage(2, modifiers: .command)
        check(model.selectedPageIndices == [0, 2], "Command-click toggles a separate page in the selection")
        model.selectPage(3, modifiers: .shift)
        check(model.selectedPageIndices == [0, 2, 3], "Shift-click selects the page interval")
        model.selectedPageIndices = [0, 2]
        model.rotateSelectedPages()
        check(originals[0].rotation == 90 && originals[2].rotation == 90 && originals[1].rotation == 0, "Rotate changes only selected pages")
        model.undo()
        check(originals[0].rotation == 0 && originals[2].rotation == 0, "Batch rotation has one undo step")
        model.deleteSelectedPages()
        check(model.pageCount == 2 && model.session.page(at: 0) === originals[1], "Delete removes exactly the selected pages")
        model.undo()
        check(model.pageCount == 4 && model.session.page(at: 2) === originals[2], "Undo deletion recovers original pages")
        model.selectedPageIndices = Set(0..<model.pageCount)
        model.deleteSelectedPages()
        check(model.pageCount == 4, "Deleting all pages cannot leave an unsavable empty document")
        model.searchText = "keyword"
        model.search()
        check(model.searchHits.count == 4 && model.visibleSearchSelection != nil, "Search returns excerpts and a visible PDF selection")
        model.stepSearchHit(1)
        check(model.currentPageIndex == 1 && model.searchHitIndex == 1, "Search navigation selects the matching page")
        model.updateTextSelection(model.searchSelections[1])
        model.highlightSelection()
        check(originals[1].annotations.contains { $0.type == "Highlight" }, "Highlight applies to native selected text")
        model.undo()
        check(!originals[1].annotations.contains { $0.type == "Highlight" }, "Highlight undo removes the mark")
        check(model.selectedAnnotation == nil, "Document undo clears any obsolete annotation selection")
        model.annotationText = "Ghi chú thử nghiệm"
        model.armPlace(.note)
        model.handlePageClick(pageIndex: 0, point: NSPoint(x: 90, y: 500))
        check(model.selectedAnnotation != nil && model.showInspector && !model.showAnnotateSheet, "New note opens an inline inspector without a modal")
        model.setSelectedText("Nội dung đã sửa")
        check(originals[0].annotations.contains { $0.contents == "Nội dung đã sửa" }, "Inspector updates annotation text")
        model.undo()
        check(originals[0].annotations.contains { $0.contents == "Ghi chú thử nghiệm" }, "Annotation text undo restores its previous contents")
        model.setDrawMode(true)
        check(model.inkDrawingEnabled && !model.selectMode && model.placeTool == nil && !model.cropMode, "Drawing is exclusive of selection, placement and crop")
        model.startCrop()
        check(model.cropMode && !model.inkDrawingEnabled && !model.selectMode, "Crop excludes other interaction modes")
        model.activateTask(.read)
        check(!model.cropMode && !model.showInspector, "Read task clears crop and restores the reading workspace")
        model.searchText = "SECRET-REVIEW"
        model.redactSearchResults()
        check(model.redactedPages.count == 4, "Redaction tracks actual cover annotations")
        model.undo()
        check(model.redactedPages.isEmpty, "Undo redaction clears export targets")
        model.redo()
        check(model.redactedPages.count == 4, "Redo redaction restores export targets")
        let copy = PDFDocument(data: model.session.document!.dataRepresentation()!)!
        let converted = RedactionService.rasterizePages(document: copy, indices: model.redactedPages)
        check(converted.count == 4 && copy.string?.contains("SECRET-REVIEW") != true, "Redacted export copy removes selectable text on covered pages")
        check(model.session.document?.string?.contains("SECRET-REVIEW") == true, "Preparing a redacted copy preserves the editable original")
        model.undo()
        let widget = PDFAnnotation(bounds: CGRect(x: 70, y: 350, width: 230, height: 28), forType: .widget, withProperties: nil)
        widget.widgetFieldType = .text
        widget.fieldName = "Họ tên"
        widget.widgetStringValue = ""
        originals[0].addAnnotation(widget)
        model.refreshFormFields()
        let field = model.formFields[0]
        model.setFormText(field: field, value: "Nguyễn Văn Mẫu")
        check(widget.widgetStringValue == "Nguyễn Văn Mẫu" && model.isDirty, "Form inspector writes the PDF widget and marks the document changed")
        let revision = model.session.revision
        model.observeFormChanges()
        check(model.session.revision == revision, "Unrelated text notifications do not dirty an unchanged form")
        var saved = false
        workspace.saveAndClose(firstID) { saved = $0 }
        check(saved && !workspace.openTabs.contains(firstID), "Save-and-close closes only after successful persistence")
        let reloaded = PDFDocument(url: model.session.url!)!
        check(reloaded.pageCount == 4 && reloaded.page(at: 0)?.annotations.contains { $0.widgetStringValue == "Nguyễn Văn Mẫu" } == true, "Saved PDF reloads with pages and form data intact")
        let lockedURL = fixture("Locked", pages: 1)
        let lockedDoc = PDFDocument(url: lockedURL)!
        check(lockedDoc.write(to: lockedURL, withOptions: [.userPasswordOption: "review-password", .ownerPasswordOption: "review-owner"]), "Generate encrypted test PDF")
        let lockedID = workspace.open(url: lockedURL)
        var closedLocked = true
        workspace.saveAndClose(lockedID) { closedLocked = $0 }
        check(!closedLocked && workspace.openTabs.contains(lockedID), "Rejected save leaves its tab open")
        let cancelledURL = fixture("Autosave-cancel", pages: 1)
        let cancelledID = workspace.open(url: cancelledURL)
        let cancelledModel = workspace.viewModels[cancelledID]!
        cancelledModel.makeQAWorkingCopy()
        cancelledModel.autosaveEnabled = true
        cancelledModel.rotateSelectedPages()
        workspace.close(cancelledID)
        try await Task.sleep(for: .seconds(2))
        check(PDFDocument(url: cancelledURL)?.page(at: 0)?.rotation == 0, "Discarding a tab cancels pending autosave")
        for id in workspace.openTabs { workspace.close(id) }
        _ = fixture("MoPDF-Workspace-Demo", pages: 6)
        _ = fixture("Fallback", pages: 2)
        // Realtime editing: verify geometry and PDF persistence, not just flags.
        let live = ViewerViewModel()
        live.open(url: fixture("Realtime", pages: 1)); live.makeQAWorkingCopy(); live.autosaveEnabled = false
        let lp = live.session.page(at: 0)!
        let path = NSBezierPath(); path.move(to: CGPoint(x: 100, y: 300)); path.line(to: CGPoint(x: 200, y: 300))
        let ink = AnnotationService.addInkPath(in: live.session, pageIndex: 0, path: path, color: .red, width: 4)!
        check(ObjectGeometry.pagePaths(ink)[0].bounds.minX == 100, "Ink uses annotation-local coordinates without doubling page origin")
        check(ObjectGeometry.hit(ink, at: CGPoint(x:150,y:300), tolerance:3), "Ink selection hits the visible stroke")
        let diagonal = NSBezierPath(); diagonal.move(to: CGPoint(x:100,y:400)); diagonal.line(to: CGPoint(x:200,y:500))
        let diagonalInk = AnnotationService.addInkPath(in:live.session,pageIndex:0,path:diagonal,color:.blue,width:2)!
        check(!ObjectGeometry.hit(diagonalInk,at:CGPoint(x:110,y:490),tolerance:3), "Empty space inside an ink bounding box is not a stroke hit")
        live.selectObjects([PDFObjectRef(page:lp,annotation:ink)])
        let initial = live.objectBounds!
        let initialPaths = ObjectGeometry.pagePaths(ink).map(ObjectGeometry.polylines)
        let rev = live.session.revision
        live.beginObjectEdit(label: "Di chuyển")
        live.previewTransform(from:initial,to:initial.offsetBy(dx:30,dy:20))
        check(ObjectGeometry.pagePaths(ink)[0].bounds.minX == 130 && live.session.revision == rev, "Move updates real vector geometry before commit without incrementing document revision")
        live.cancelObjectEdit()
        check(ObjectGeometry.pagePaths(ink).map(ObjectGeometry.polylines) == initialPaths && live.session.revision == rev, "Escape cancellation restores exact stroke geometry and revision")
        live.beginObjectEdit(label: "Resize")
        var resized = initial; resized.size.width *= 2; resized.size.height *= 2
        live.previewTransform(from:initial,to:resized)
        check(abs(ObjectGeometry.pagePaths(ink)[0].bounds.width-200)<0.001, "Resize transforms ink path coordinates, not only the annotation box")
        live.commitObjectEdit()
        check(live.session.revision == rev+1, "A continuous geometry gesture creates one document revision")
        live.undo()
        check(ObjectGeometry.pagePaths(ink).map(ObjectGeometry.polylines) == initialPaths, "Undo restores pre-resize ink paths")
        live.redo()
        check(abs(ObjectGeometry.pagePaths(ink)[0].bounds.width-200)<0.001, "Redo restores resized paths")
        live.undo()
        live.selectObjects([PDFObjectRef(page:lp,annotation:ink)])
        live.beginObjectEdit()
        live.changeSelectedStyle(width:8,opacity:0.35)
        live.changeSelectedStyle(width:10,opacity:0.3)
        check(ink.border?.lineWidth == 10 && abs(live.objectOpacity-0.3)<0.001, "Existing ink width and opacity update live")
        live.commitObjectEdit(); live.undo()
        check(ink.border?.lineWidth == 4 && abs(ObjectGeometry.opacity(ink)-1)<0.001, "One undo restores the whole property gesture")
        live.redo()
        live.selectObjects([PDFObjectRef(page:lp,annotation:ink),PDFObjectRef(page:lp,annotation:diagonalInk)])
        check(live.selectedObjects.count == 2, "Multi-selection retains stable annotation references")
        let group = live.objectBounds!
        let oldFirst = ObjectGeometry.pagePaths(ink)[0].bounds.minX
        let oldSecond = ObjectGeometry.pagePaths(diagonalInk)[0].bounds.minX
        live.beginObjectEdit();live.previewTransform(from:group,to:group.offsetBy(dx:15,dy:0));live.commitObjectEdit()
        check(ObjectGeometry.pagePaths(ink)[0].bounds.minX == oldFirst+15 && ObjectGeometry.pagePaths(diagonalInk)[0].bounds.minX == oldSecond+15, "Moving a selected group transforms every selected stroke")
        live.undo()
        live.lassoSelect(page:lp,polygon:[CGPoint(x:140,y:280),CGPoint(x:160,y:280),CGPoint(x:160,y:320),CGPoint(x:140,y:320)],extending:false)
        check(live.selectedObjects.count == 1 && live.selectedObjects[0].annotation === ink, "Lasso selects a long segment crossing the polygon")
        live.selectObjects([])
        live.eraseInk(page:lp,at:CGPoint(x:150,y:300),radius:10,whole:false)
        let fragments = lp.annotations.filter { $0.type == "Ink" && $0 !== diagonalInk }
        check(fragments.count == 2 && !lp.annotations.contains(where:{$0 === ink}), "Partial eraser splits a stroke into independently editable vector objects")
        check(!fragments.contains { ObjectGeometry.hit($0,at:CGPoint(x:150,y:300),tolerance:0) }, "Erased segment is absent from remaining paths")
        live.commitObjectEdit();live.undo()
        check(lp.annotations.contains(where:{$0 === ink}) && ObjectGeometry.pagePaths(ink).map(ObjectGeometry.polylines) == initialPaths, "Partial erase undo restores the original annotation and exact path")
        live.redo()
        check(lp.annotations.filter{$0.type == "Ink" && $0 !== diagonalInk}.count == 2, "Partial erase redo restores both fragments")
        live.undo()
        live.eraseInk(page:lp,at:CGPoint(x:150,y:300),radius:10,whole:true);live.commitObjectEdit()
        check(!lp.annotations.contains(where:{$0 === ink}), "Whole stroke eraser removes only the touched ink")
        live.undo()
        check(lp.annotations.contains(where:{$0 === ink}) && lp.annotations.contains(where:{$0 === diagonalInk}), "Whole stroke eraser undo retains unrelated objects")
        let text = live.makePlacedObject(tool:.text,page:lp,rect:CGRect(x:70,y:180,width:240,height:60))!
        live.beginObjectEdit(pages:[lp]);lp.addAnnotation(text);live.touchObjectPreview();live.finishPlacedObject(text,page:lp)
        live.previewSelectedText("Chữ trực tiếp: Nguyễn Văn Mẫu",coalescing:false)
        check(text.contents == "Chữ trực tiếp: Nguyễn Văn Mẫu", "Text content updates on the annotation before applying or saving")
        live.changeSelectedStyle(color:.blue,fontSize:22,fontName:"Times");live.commitObjectEdit()
        check(text.font?.pointSize == 22 && (text.fontColor?.usingColorSpace(.deviceRGB)?.blueComponent ?? 0) > 0.95, "Text font size, family and color are editable")
        live.undo()
        check(text.contents == "" && text.font?.pointSize == 14, "Text and style transaction undo restores content and font")
        live.redo()
        live.selectObjects([PDFObjectRef(page:lp,annotation:ink)])
        live.changeSelectedStyle(opacity:0.3);live.commitObjectEdit()
        var liveSaved=false;live.save {liveSaved=$0}
        check(liveSaved, "Realtime objects persist through the normal save pipeline")
        let reopened = ViewerViewModel();reopened.open(url:live.session.url!);reopened.autosaveEnabled=false
        let rp=reopened.session.page(at:0)!
        let persistedInk=rp.annotations.first{$0.type == "Ink" && abs(ObjectGeometry.opacity($0)-0.3)<0.01}!
        check(ObjectGeometry.pagePaths(persistedInk).map(ObjectGeometry.polylines) == ObjectGeometry.pagePaths(ink).map(ObjectGeometry.polylines), "Saved and reopened ink preserves path geometry")
        check(abs(ObjectGeometry.opacity(persistedInk)-0.3)<0.001 && persistedInk.border?.lineWidth == ink.border?.lineWidth, "Saved and reopened ink retains opacity and thickness")
        check(rp.annotations.contains{$0.contents == "Chữ trực tiếp: Nguyễn Văn Mẫu" && $0.font?.pointSize == 22}, "Saved and reopened PDF retains Vietnamese text and font size")
        let reopenedText=rp.annotations.first{$0.type == "FreeText"}!
        check(reopenedText.color.alphaComponent == 0 && (reopenedText.fontColor?.usingColorSpace(.deviceRGB)?.blueComponent ?? 0)>0.95, "Reopened text preserves its transparent background and foreground color")
        reopened.selectObjects([PDFObjectRef(page:rp,annotation:persistedInk)])
        reopened.nudgeObjects(dx:10,dy:0)
        check(ObjectGeometry.pagePaths(persistedInk)[0].bounds.minX == ObjectGeometry.pagePaths(ink)[0].bounds.minX+10, "Reopened ink is still editable")
        reopened.undo()
        let beforeDelete = rp.annotations
        reopened.selectObjects(rp.annotations.filter{$0.type == "Ink"}.map{PDFObjectRef(page:rp,annotation:$0)})
        reopened.removeSelectedObjects();reopened.undo()
        check(zip(rp.annotations,beforeDelete).allSatisfy{$0 === $1} && rp.annotations.count == beforeDelete.count, "Group delete undo restores exact annotation order")
        let rotated = rp
        rotated.rotation=90
        rotated.setBounds(CGRect(x:20,y:30,width:530,height:750),for:.cropBox)
        reopened.selectObjects([PDFObjectRef(page:rotated,annotation:persistedInk)])
        reopened.nudgeObjects(dx:5,dy:5)
        check(ObjectGeometry.hit(persistedInk,at:CGPoint(x:155,y:305),tolerance:8), "Object geometry stays in PDF coordinates on rotated and cropped pages")
        reopened.undo()
        let signature = SavedSignature(name:"Chữ ký thử",strokes:[[UnitPoint(x:0.1,y:0.2),UnitPoint(x:0.9,y:0.8)]])
        let sig = AnnotationService.stampSignature(in:live.session,pageIndex:0,signature:signature,rect:CGRect(x:300,y:250,width:160,height:60),color:.black)!
        check(ObjectGeometry.pagePaths(sig)[0].bounds.minX == 316, "Signature paths are stored in annotation-local coordinates")
        let raster=NSBitmapImageRep(data:lp.thumbnail(of:CGSize(width:595,height:842),for:.mediaBox).tiffRepresentation!)!
        let sample=raster.colorAt(x:150,y:842-300)?.usingColorSpace(.deviceRGB)
        check((sample?.greenComponent ?? 0)>0.45 && (sample?.greenComponent ?? 1)<0.9, "Raster rendering confirms actual transparent ink appearance")
        let persistedDoc=PDFDocument(url:live.session.url!)!
        let persistedRaster=NSBitmapImageRep(data:persistedDoc.page(at:0)!.thumbnail(of:CGSize(width:595,height:842),for:.mediaBox).tiffRepresentation!)!
        let persistedSample=persistedRaster.colorAt(x:150,y:842-300)?.usingColorSpace(.deviceRGB)
        check(abs((sample?.greenComponent ?? 0)-(persistedSample?.greenComponent ?? 1))<0.08, "Standard PDF appearance preserves opacity outside MoPDF after save")
        let opacityDoc=PDFDocument();let opacityPage=PDFPage();opacityPage.setBounds(CGRect(x:0,y:0,width:595,height:842),for:.mediaBox);opacityDoc.insert(opacityPage,at:0)
        let olderText=PDFAnnotation(bounds:CGRect(x:50,y:200,width:250,height:70),forType:.freeText,withProperties:nil)
        olderText.contents="TEST";olderText.font = .systemFont(ofSize:40);olderText.fontColor = .red;olderText.color = .clear;olderText.alignment = .center
        opacityPage.addAnnotation(olderText)
        let liveText=ObjectGeometry.editableText(olderText,on:opacityPage)
        ObjectGeometry.setOpacity(0.3,on:liveText)
        check(liveText is LiveFreeTextAnnotation && liveText.alignment == .center, "Existing text becomes editable with preserved alignment")
        func minimumGreen(_ page:PDFPage) -> CGFloat {
            let image=NSBitmapImageRep(data:page.thumbnail(of:CGSize(width:595,height:842),for:.mediaBox).tiffRepresentation!)!
            return (570..<645).flatMap { y in (50..<300).map { x in image.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB)?.greenComponent ?? 1 } }.min() ?? 1
        }
        let transparentText=minimumGreen(opacityPage)
        check(transparentText > 0.45 && transparentText < 0.95, "Text opacity changes actual rendered glyphs")
        let savedOpacityDocument=PDFDocument(data:opacityDoc.dataRepresentation()!)!
        let savedOpacity=savedOpacityDocument.page(at:0)!
        check(abs(minimumGreen(savedOpacity)-transparentText)<0.03, "FreeText transparency renders identically in a standard PDF reader after save")
        ObjectGeometry.restoreStoredStyle(on:savedOpacity)
        check(savedOpacity.annotations[0] is LiveFreeTextAnnotation && abs(ObjectGeometry.opacity(savedOpacity.annotations[0])-0.3)<0.001, "Reopened transparent text remains editable with its saved opacity")
        check(abs(minimumGreen(savedOpacity)-transparentText)<0.03 && savedOpacity.annotations[0].color.alphaComponent == 0, "Regenerated text appearance matches its saved appearance without introducing a background")
        let shape=live.makePlacedObject(tool:.rectangle,page:lp,rect:CGRect(x:330,y:80,width:120,height:70))!
        live.beginObjectEdit(pages:[lp]);lp.addAnnotation(shape);live.touchObjectPreview();live.finishPlacedObject(shape,page:lp)
        live.changeSelectedStyle(width:6,opacity:0.4,fill:.green);live.commitObjectEdit()
        let shapeBounds=shape.bounds
        live.beginObjectEdit();live.previewTransform(from:shapeBounds,to:shapeBounds.offsetBy(dx:20,dy:15))
        check(shape.bounds.minX == shapeBounds.minX+20 && shape.interiorColor?.alphaComponent == 0.4, "Shape geometry, fill, width and opacity update on the page")
        live.objectPointerGesture=true
        var savedDuringGesture=true;live.save { savedDuringGesture=$0 }
        check(!savedDuringGesture && live.objectEditBefore != nil, "Save does not commit an incomplete pointer gesture")
        live.cancelObjectEdit();live.objectPointerGesture=false
        check(shape.bounds == shapeBounds && shape.border?.lineWidth == 6, "Cancelling a shape move preserves committed style")
        live.selectObjects([PDFObjectRef(page:lp,annotation:text)])
        let originalFont=text.font
        live.nudgeObjects(dx:5,dy:5)
        check(text.font == originalFont && text.border?.lineWidth == 0, "Moving text preserves its font and border-free frame")
        live.undo()
        let imeWorkspace=DocumentWorkspace()
        let imeFirst=imeWorkspace.open(url:fixture("IME-first"))
        let imeSecond=imeWorkspace.open(url:fixture("IME-second"))
        let imeModel=imeWorkspace.viewModels[imeSecond]!
        imeModel.finishInlineEditing={false}
        imeWorkspace.activeItemID=imeFirst
        check(imeWorkspace.activeItemID == imeSecond, "Tab switch waits for native IME composition to finish")
        imeModel.activateTask(.annotate)
        check(imeModel.task == .read, "Task switch preserves an active IME composition")
        imeModel.finishInlineEditing=nil;imeWorkspace.activeItemID=imeFirst
        check(imeWorkspace.activeItemID == imeFirst, "Tab switches normally after composition finishes")
        imeWorkspace.close(imeFirst);imeWorkspace.close(imeSecond)

        // Exercise Finder/Launch Services delivery against the real router and
        // workspace. The old notification path lost early events and opened
        // the same request in every workspace.
        let external = ExternalPDFOpenRouter(windowAttachmentGrace: .zero)
        let externalWorkspace = DocumentWorkspace()
        let directA = fixture("Mở trực tiếp A", pages:2)
        let directB = fixture("Mở trực tiếp B", pages:3)
        let directHash = try FileIntegrity.sha256(directA)
        let directLink = root.appendingPathComponent("Liên kết trực tiếp.pdf")
        try FileManager.default.linkItem(at:directA,to:directLink)
        check(external.submit([directA,directB]) == 2 && external.pendingCount == 2,
              "Cold launch retains external PDFs until the workspace is ready")
        external.submit([directA,directLink])
        check(external.pendingCount == 2, "Duplicate cold-launch events and hardlink aliases are queued once")
        external.submit([root.appendingPathComponent("ignore.txt"),URL(string:"https://example.invalid/file.pdf")!])
        check(external.pendingCount == 2, "External open accepts local PDFs only")
        var windowRequests = 0, applicationActivations = 0
        external.configurePresentation(requestWorkspace:{ windowRequests += 1 },
                                       activateApplication:{ applicationActivations += 1 })
        external.submit([directA,directB])
        try await Task.sleep(for:.milliseconds(20))
        check(windowRequests == 1 && applicationActivations == 1 && external.pendingCount == 2,
              "Queued Finder files actively request one workspace without waiting for a Dock click")
        external.submit([directA])
        try await Task.sleep(for:.milliseconds(20))
        check(windowRequests == 1, "Repeated early file events coalesce while the workspace attaches")
        var firstFocus = 0
        external.register(id:externalWorkspace.instanceID,isActive:true,
            contains:{ externalWorkspace.tabID(for:$0) != nil },
            open:{ for url in $0 { externalWorkspace.open(url:url) } },focus:{ firstFocus += 1 })
        check(external.pendingCount == 0 && externalWorkspace.openTabs.count == 2,
              "Ready workspace drains cold-launch files into separate tabs")
        external.submit([])
        try await Task.sleep(for:.milliseconds(20))
        check(windowRequests == 1 && applicationActivations == 1, "Empty file events do not activate or create a window")
        let directAID=externalWorkspace.tabID(for:directA)!,directBID=externalWorkspace.tabID(for:directB)!
        let directAModel=externalWorkspace.viewModels[directAID]!,directBModel=externalWorkspace.viewModels[directBID]!
        check(directAModel.session.url == directA && directBModel.session.url == directB,
              "Direct open reads the actual requested file without a hidden copy")
        check(directAModel.pageCount == 2 && directBModel.pageCount == 3 && externalWorkspace.activeItemID == directBID,
              "Each external tab retains its own pages and the latest file is displayed")
        check(!directAModel.canEdit && !directAModel.session.isWorkingCopy,
              "Direct-open source keeps the approved read-only protection")
        directAModel.goToPage(1)
        external.submit([directA])
        check(externalWorkspace.activeItemID == directAID && externalWorkspace.viewModels[directAID] === directAModel && directAModel.currentPageIndex == 1,
              "Reopening the same external file selects its tab without reloading its reading position")
        external.submit([directLink])
        check(externalWorkspace.activeItemID == directAID && externalWorkspace.openTabs.count == 2,
              "Hardlink external open reuses the existing document tab")
        check(firstFocus == 4, "External events focus the receiving document window")
        try await Task.sleep(for:.milliseconds(20))
        check(windowRequests == 1 && applicationActivations > 1,
              "Opening into an existing workspace activates the app without creating another window")

        let noWindowRouter = ExternalPDFOpenRouter(windowAttachmentGrace: .zero)
        var recreatedWindows = 0, reopenedURLs:[URL] = []
        let closedID = UUID()
        noWindowRouter.configurePresentation(requestWorkspace:{
            recreatedWindows += 1
            noWindowRouter.register(id:UUID(),isActive:true,contains:{_ in false},
                                    open:{ reopenedURLs += $0 },focus:{})
        },activateApplication:{})
        noWindowRouter.register(id:closedID,isActive:true,contains:{_ in false},open:{_ in},focus:{})
        noWindowRouter.unregister(closedID)
        noWindowRouter.submit([directA,directB])
        try await Task.sleep(for:.milliseconds(20))
        check(recreatedWindows == 1 && reopenedURLs == [directA,directB] && noWindowRouter.pendingCount == 0,
              "Finder recreates a workspace after every document window has closed and drains all files")
        let invalidOnlyRouter = ExternalPDFOpenRouter(windowAttachmentGrace: .zero)
        var invalidWindows = 0
        invalidOnlyRouter.configurePresentation(requestWorkspace:{ invalidWindows += 1 },activateApplication:{ invalidWindows += 1 })
        invalidOnlyRouter.submit([URL(string:"https://example.invalid/test.pdf")!,root.appendingPathComponent("test.txt")])
        try await Task.sleep(for:.milliseconds(20))
        check(invalidWindows == 0 && invalidOnlyRouter.pendingCount == 0,
              "Unsupported external requests do not create an empty document window")
        let detachedRouter=ExternalPDFOpenRouter(windowAttachmentGrace: .zero)
        var oldWindowAvailable=true, detachedDeliveries=0, replacementRequests=0
        detachedRouter.configurePresentation(requestWorkspace:{ replacementRequests += 1 },activateApplication:{})
        detachedRouter.register(id:UUID(),isActive:true,contains:{_ in true},open:{_ in detachedDeliveries += 1},focus:{},isAvailable:{oldWindowAvailable})
        oldWindowAvailable=false
        detachedRouter.submit([directA])
        try await Task.sleep(for:.milliseconds(20))
        check(detachedDeliveries == 0 && detachedRouter.pendingCount == 1 && replacementRequests == 1,
              "A detached native window cannot consume a Finder file; a replacement workspace is requested")

        // A cold Finder event can arrive before SwiftUI attaches its initial
        // scene. Registration during that interval must consume the request
        // without creating a second, empty welcome window.
        let startupRouter = ExternalPDFOpenRouter(windowAttachmentGrace: .milliseconds(80))
        var startupRequests = 0, startupOpens = 0
        let startupID = UUID()
        startupRouter.configurePresentation(requestWorkspace: { startupRequests += 1 }, activateApplication: {})
        startupRouter.submit([directA])
        try await Task.sleep(for: .milliseconds(20))
        check(startupRequests == 0 && startupRouter.pendingCount == 1,
              "Cold Finder presentation allows the automatic initial scene to attach")
        startupRouter.register(id: startupID, isActive: true, contains: { _ in false },
                               open: { startupOpens += $0.count }, focus: {})
        try await Task.sleep(for: .milliseconds(100))
        check(startupOpens == 1 && startupRequests == 0 && startupRouter.pendingCount == 0,
              "The initial SwiftUI scene drains a cold file without an extra empty window")
        startupRouter.unregister(startupID)
        startupRouter.submit([directB])
        try await Task.sleep(for: .milliseconds(20))
        startupRouter.register(id: UUID(), isActive: true, contains: { _ in false },
                               open: { startupOpens += $0.count }, focus: {})
        try await Task.sleep(for: .milliseconds(100))
        check(startupRequests == 0 && startupOpens == 2 && startupRouter.pendingCount == 0,
              "A scene attaching after the last window closes prevents a duplicate fallback window")
        let absentSceneRouter = ExternalPDFOpenRouter(windowAttachmentGrace: .milliseconds(20))
        var absentRequests = 0
        absentSceneRouter.configurePresentation(requestWorkspace: { absentRequests += 1 }, activateApplication: {})
        absentSceneRouter.submit([directA])
        try await Task.sleep(for: .milliseconds(60))
        check(absentRequests == 1 && absentSceneRouter.pendingCount == 1,
              "Cold launch still requests a fallback scene if no automatic scene attaches")

        let secondWorkspace=DocumentWorkspace()
        var secondFocus=0
        external.register(id:secondWorkspace.instanceID,isActive:true,
            contains:{ secondWorkspace.tabID(for:$0) != nil },
            open:{ for url in $0 { secondWorkspace.open(url:url) } },focus:{ secondFocus += 1 })
        let directC=fixture("Mở trực tiếp C",pages:1)
        external.submit([directC])
        check(secondWorkspace.openTabs.count == 1 && externalWorkspace.openTabs.count == 2,
              "A new external PDF opens only in the active workspace")
        external.submit([directA])
        check(externalWorkspace.activeItemID == directAID && secondWorkspace.openTabs.count == 1 && firstFocus == 5,
              "An already-open PDF returns to its original workspace instead of being broadcast")
        external.activate(secondWorkspace.instanceID)
        external.submit([fixture("Mở trực tiếp D",pages:4)])
        check(secondWorkspace.openTabs.count == 2 && secondFocus == 2,
              "Changing the active window changes the receiver for new external files")
        external.unregister(secondWorkspace.instanceID)
        external.submit([fixture("Mở trực tiếp E",pages:1)])
        check(externalWorkspace.openTabs.count == 3 && secondWorkspace.openTabs.count == 2,
              "A closed workspace no longer receives external files")

        for directory in ["Một","Hai"] {
            try FileManager.default.createDirectory(at:root.appendingPathComponent(directory),withIntermediateDirectories:true)
        }
        let sameA=fixture("Một/Cùng tên",pages:1),sameB=fixture("Hai/Cùng tên",pages:2)
        external.submit([sameA,sameB])
        check(externalWorkspace.tabID(for:sameA) != externalWorkspace.tabID(for:sameB) && externalWorkspace.viewModels[externalWorkspace.tabID(for:sameA)!]?.pageCount == 1 && externalWorkspace.viewModels[externalWorkspace.tabID(for:sameB)!]?.pageCount == 2,
              "Same basenames in different directories remain separate documents")
        let uppercase=root.appendingPathComponent("Hồ sơ có dấu và khoảng trắng.PDF")
        try FileManager.default.copyItem(at:directC,to:uppercase)
        external.submit([uppercase])
        check(externalWorkspace.tabID(for:uppercase) != nil,
              "External open accepts uppercase PDF extensions, Unicode and spaces")
        let broken=root.appendingPathComponent("Broken-direct.pdf")
        try Data("not a PDF".utf8).write(to:broken)
        external.submit([broken,broken])
        let brokenID=externalWorkspace.tabID(for:broken)!
        check(externalWorkspace.viewModels[brokenID]?.errorMessage != nil && externalWorkspace.openTabs.filter{$0 == brokenID}.count == 1,
              "Invalid external PDFs show an error without duplicating or losing valid tabs")
        let encryptedDirect=root.appendingPathComponent("Locked-direct.pdf")
        check(SecurityService.writeEncrypted(directBModel.session.document!,to:encryptedDirect,userPassword:"direct-qa",ownerPassword:""),
              "Encrypted direct-open fixture is prepared")
        external.submit([encryptedDirect])
        let lockedDirect=externalWorkspace.viewModels[externalWorkspace.tabID(for:encryptedDirect)!]!
        check(lockedDirect.passwordNeeded && !lockedDirect.canRead,
              "Encrypted external PDF keeps its own password prompt")
        lockedDirect.passwordInput="direct-qa";lockedDirect.unlock()
        check(lockedDirect.canRead && lockedDirect.pageCount == 3,
              "Unlocking an external PDF displays that file in its original tab")

        directAModel.makeQAWorkingCopy();directAModel.autosaveEnabled=false
        let workingURL=directAModel.session.url!
        directAModel.annotationText="Bản làm việc vẫn giữ nội dung"
        directAModel.armPlace(.note);directAModel.handlePageClick(pageIndex:0,point:NSPoint(x:90,y:500))
        let dirtyDocument=directAModel.session.document
        external.submit([workingURL])
        check(externalWorkspace.viewModels[directAID] === directAModel && directAModel.isDirty && directAModel.session.document === dirtyDocument,
              "Reopening a dirty working file preserves its model and unsaved annotations")
        external.submit([directA])
        check(externalWorkspace.tabID(for:directA) != directAID && externalWorkspace.tabID(for:workingURL) == directAID && directAModel.isDirty,
              "Opening the original after creating a working copy keeps both files in separate tabs")
        let finalDirectHash=try FileIntegrity.sha256(directA)
        check(finalDirectHash == directHash,
              "External-open routing and working edits leave original bytes unchanged")

        external.unregister(externalWorkspace.instanceID)
        let afterClose=fixture("Mở khi cửa sổ đã đóng",pages:2)
        external.submit([afterClose])
        check(external.pendingCount == 1, "Opening after all windows close waits for the next workspace")
        let afterCloseWorkspace=DocumentWorkspace()
        external.register(id:afterCloseWorkspace.instanceID,isActive:true,contains:{afterCloseWorkspace.tabID(for:$0) != nil},
            open:{for url in $0 {afterCloseWorkspace.open(url:url)}},focus:{})
        check(external.pendingCount == 0 && afterCloseWorkspace.activeModel?.session.url == afterClose,
              "A new workspace displays the PDF requested while no window existed")
        let reentrant=ExternalPDFOpenRouter(windowAttachmentGrace: .zero),reentrantWorkspace=DocumentWorkspace()
        var reentered=false
        reentrant.register(id:reentrantWorkspace.instanceID,isActive:true,contains:{reentrantWorkspace.tabID(for:$0) != nil},
            open:{ urls in
                for url in urls {reentrantWorkspace.open(url:url)}
                if !reentered { reentered=true;reentrant.submit([directB]) }
            },focus:{})
        reentrant.submit([directA])
        check(reentrant.pendingCount == 0 && reentrantWorkspace.openTabs.count == 2 && reentrantWorkspace.activeModel?.session.url == directB,
              "A nested external event is delivered in order without recursion or event loss")
        // Fast reading must stay lazy without dropping late-page authored objects.
        do {
        let lazyURL = fixture("Lazy-read", pages:80)
        let authored = PDFDocument(url:lazyURL)!
        let latePage = authored.page(at:79)!
        let lateText = LiveFreeTextAnnotation(bounds:CGRect(x:50,y:80,width:180,height:60),forType:.freeText,withProperties:nil)
        lateText.contents="Late editable text";lateText.font=NSFont.systemFont(ofSize:24);lateText.fontColor = .blue
        latePage.addAnnotation(lateText);ObjectGeometry.storeTextStyle(lateText);ObjectGeometry.setOpacity(0.4,on:lateText)
        let imageContext=CGContext(data:nil,width:16,height:12,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        imageContext.setFillColor(CGColor(red:0,green:1,blue:0,alpha:1));imageContext.fill(CGRect(x:0,y:0,width:16,height:12))
        let lateImageData=DocumentProcessor.pngData(for:NSImage(cgImage:imageContext.makeImage()!,size:NSSize(width:16,height:12)))!
        latePage.addAnnotation(EditableImageService.make(data:lateImageData,bounds:CGRect(x:270,y:80,width:120,height:90)))
        let lateField = EditableFormService.make(EditableFieldConfig(kind:.text,name:"Late field"),bounds:CGRect(x:50,y:180,width:180,height:30))
        lateField.widgetStringValue="Late value";latePage.addAnnotation(lateField)
        let covered = PDFAnnotation(bounds:CGRect(x:50,y:120,width:80,height:20),forType:.square,withProperties:nil)
        covered.userName=RedactionService.marker;authored.page(at:60)!.addAnnotation(covered)
        let outlineRoot=PDFOutline(),lastNode=PDFOutline();lastNode.label="Last page";lastNode.destination=PDFDestination(page:latePage,at:.zero);outlineRoot.insertChild(lastNode,at:0);authored.outlineRoot=outlineRoot
        try FormPDFWriter.write(authored,to:lazyURL)
        let lazyHash=try FileIntegrity.sha256(lazyURL),lazyModel=ViewerViewModel();lazyModel.open(url:lazyURL)
        check(lazyModel.pageCount == 80 && lazyModel.canRead && !lazyModel.canEdit,"Fast source open preserves all pages and source read-only permission")
        check(lazyModel.session.preparedPageCount == 1,"Opening a source restores only the first reading page, not the whole PDF")
        let restoredLast=lazyModel.session.page(at:79)!
        check(lazyModel.session.preparedPageCount == 2,"Jumping to a distant page prepares only that additional page")
        let restoredText=restoredLast.annotations.first { $0.contents=="Late editable text" }!
        check(restoredText is LiveFreeTextAnnotation && abs(ObjectGeometry.opacity(restoredText)-0.4)<0.001 && restoredText.font?.pointSize==24,"A late-page text object retains live type, opacity and font after lazy restoration")
        check(restoredLast.annotations.contains { ($0 as? LiveImageAnnotation)?.imageData==lateImageData },"A late-page embedded image restores its editable bytes when the page is first read")
        _=lazyModel.session.page(at:79)
        check(lazyModel.session.preparedPageCount == 2,"Repeated access does not restore or replace the same page objects again")
        let displayPage=lazyModel.session.document!.page(at:40)!
        let displayCoordinator=PDFViewWrapper.Coordinator(onPageChange:nil);displayCoordinator.session=lazyModel.session
        let overlay=displayCoordinator.pdfView(PDFView(),overlayViewFor:displayPage)
        check(overlay == nil && lazyModel.session.preparedPageCount == 3,"PDFView visible-page provider prepares pages without adding an input-blocking overlay")
        check(lazyModel.outlineNodes.contains { $0.title=="Last page" && $0.pageIndex==79 },"On-demand outline includes destinations at the end of the PDF")
        check(lazyModel.formFields.contains { $0.name=="Late field" && $0.pageIndex==79 && $0.textValue=="Late value" },"On-demand form enumeration includes late-page values")
        check(lazyModel.redactedPages == [60],"On-demand redaction enumeration includes saved covered pages")
        let lazyHashAfterRead=try FileIntegrity.sha256(lazyURL)
        check(lazyHashAfterRead==lazyHash,"Lazy object restoration and metadata enumeration leave source bytes unchanged")
        lazyModel.open(url:lazyURL)
        check(lazyModel.session.preparedPageCount == 1,"Reopening a document resets the preparation cache instead of scanning old pages")
        let oldPage=restoredLast
        lazyModel.session.prepareForDisplay(oldPage)
        check(lazyModel.session.preparedPageCount == 1,"A stale visible-page callback cannot prepare a page from the previous document")
        let replacement=PDFDocument(url:directB)!
        lazyModel.session.replaceDocument(replacement)
        check(lazyModel.formFields.isEmpty && lazyModel.redactedPages.isEmpty && lazyModel.outlineNodes.isEmpty,"Read caches invalidate when the document identity changes")
        let newCover=PDFAnnotation(bounds:CGRect(x:10,y:10,width:20,height:20),forType:.square,withProperties:nil)
        newCover.userName=RedactionService.marker;replacement.page(at:1)!.addAnnotation(newCover);lazyModel.session.bumpRevision()
        check(lazyModel.redactedPages == [1],"Read caches invalidate when document revision changes")
        lazyModel.open(url:lazyURL);lazyModel.makeQAWorkingCopy();lazyModel.autosaveEnabled=false
        check(lazyModel.canEdit && lazyModel.formFields.contains { $0.name=="Late field" },"Creating a working copy preserves late-page forms and grants edit permission")
        let savedField=lazyModel.formFields.first { $0.name=="Late field" }!
        lazyModel.setFormText(field:savedField,value:"Changed value");lazyModel.undo()
        check(lazyModel.formFields.first { $0.name=="Late field" }?.textValue=="Late value","Lazy-read to working-copy transition preserves form undo")
        let workingURL=lazyModel.session.url!;lazyModel.save { _ in }
        let workingReopen=ViewerViewModel();workingReopen.open(url:workingURL)
        check(workingReopen.canEdit && workingReopen.formFields.contains { $0.name=="Late field" },"Recognized working copies still initialize full edit snapshots when reopened")
        let fastLibrary=LibraryStore(),preferredID=UUID()
        let newItem=fastLibrary.touch(url:directA,pageCount:2,lastPage:1,preferredID:preferredID)
        check(newItem?.id==preferredID && newItem?.pageCount==2 && newItem?.lastPageIndex==1,"Single metadata write links a new library item to the actual tab identity")
        let beforeTouchCount=fastLibrary.items.count
        let touched=fastLibrary.touch(url:directA,pageCount:2,lastPage:0,preferredID:UUID())
        check(touched?.id==preferredID && fastLibrary.items.count==beforeTouchCount,"Refreshing an existing file preserves its library identity")
        check(fastLibrary.itemForOpening(url:directA)?.id==preferredID,"Open lookup returns the saved item without a pre-open metadata write")
        let closingWorkspace=DocumentWorkspace(),closingID=closingWorkspace.open(url:directA)
        weak var closingModel=closingWorkspace.viewModels[closingID]
        closingWorkspace.close(closingID)
        await Task.yield()
        check(closingModel == nil,"Closing a tab releases its model")
        }
        // Native menu/palette commands use the actual model and retain source protection.
        do {
            let source = fixture("Menu-38", pages: 3)
            let sourceHash = try FileIntegrity.sha256(source)
            let menu = ViewerViewModel(); menu.open(url: source); menu.autosaveEnabled = false
            menu.revealSearch()
            check(menu.showSearch && menu.sidebarTab == .search && menu.searchFocusRequest == 1, "Find command reveals sidebar search")
            menu.sidebarTab = .outline; menu.revealSearch()
            check(menu.sidebarTab == .search && menu.searchFocusRequest == 2, "Repeated Find requests focus even when search is already open")
            menu.searchText = "Alpha"; menu.search()
            check(menu.searchHits.count == 3, "Sidebar search retains document search results")
            try menu.createWorkingCopy(to: root.appendingPathComponent("Menu-38-working.pdf"))
            menu.chooseAnnotationTool(.draw)
            check(menu.inkDrawingEnabled && menu.task == .annotate && menu.toolsExpanded, "Menu draw command enters contextual tools")
            menu.chooseAnnotationTool(.note)
            check(menu.placeTool == .note && !menu.inkDrawingEnabled, "Switching from drawing to note clears the previous interaction")
            menu.chooseAnnotationTool(.text)
            check(menu.placeTool == .text, "Menu text command arms inline placement")
            menu.chooseAnnotationTool(.rectangle)
            check(menu.placeTool == .rectangle, "Menu rectangle command preserves shape placement")
            menu.chooseAnnotationTool(.ellipse)
            check(menu.placeTool == .ellipse, "Menu ellipse command preserves shape placement")
            menu.chooseAnnotationTool(.image)
            check(menu.showImagePicker, "Menu image command opens the existing importer")
            menu.showImagePicker = false; menu.chooseAnnotationTool(.lasso)
            check(menu.lassoEnabled, "Menu lasso command preserves multi selection")
            menu.chooseAnnotationTool(.eraseStroke)
            check(menu.erasing && menu.eraseWholeStroke, "Menu eraser retains whole stroke mode")
            menu.chooseAnnotationTool(.eraseSegment)
            check(menu.erasing && !menu.eraseWholeStroke, "Menu eraser retains segment mode")
            menu.chooseAnnotationTool(.select)
            check(menu.selectMode && !menu.erasing && !menu.inkDrawingEnabled, "Selection switches exclusively from other tools")
            menu.chooseAnnotationTool(.highlight)
            check(!menu.selectMode && menu.annotationTool == .highlight, "Menu highlight keeps text selection interaction")
            menu.finishAnnotationTools()
            check(menu.task == .read && !menu.toolsExpanded && !menu.showInspector && menu.placeTool == nil, "Closing palette returns to an uncluttered reading state")
            menu.chooseAnnotationTool(.draw)
            check(menu.toolsExpanded && menu.inkDrawingEnabled, "Annotation palette can reopen after closing")
            menu.finishAnnotationTools(); menu.activateTask(.pages)
            check(menu.task == .pages && !menu.selectedPageIndices.isEmpty, "Page management remains accessible through commands")
            menu.activateTask(.read)
            check(menu.task == .read && !menu.showInspector, "Read command exits the page grid")
            menu.exportRunning = true; menu.chooseAnnotationTool(.draw)
            check(!menu.inkDrawingEnabled && menu.task == .read, "Busy output blocks new editing interactions")
            menu.exportRunning = false
            let finalSourceHash = try FileIntegrity.sha256(source)
            check(finalSourceHash == sourceHash, "Menu and palette operations preserve original source bytes")
            let empty = ViewerViewModel(); empty.revealSearch(); empty.chooseAnnotationTool(.draw)
            check(!empty.showSearch && !empty.inkDrawingEnabled, "Unavailable document commands remain inert")
        }
        // Stress tab layout without loading or mutating PDF page contents.
        do {
            let empty = DocumentTabLayout(count: 0, availableWidth: 700)
            check(!empty.overflows && empty.tabsWidth == 0 && empty.width >= 27, "Empty tab bar reserves the new document action")
            let single = DocumentTabLayout(count: 1, availableWidth: 700)
            check(single.visibleRange == 0..<1 && single.activeWidth == single.tabsWidth && single.hiddenCount == 0, "A single tab spans the flat tab bar")
            let pair = DocumentTabLayout(count: 2, activeIndex: 1, availableWidth: 900)
            check(!pair.overflows && pair.activeWidth == pair.inactiveWidth && pair.activeWidth >= DocumentTabLayout.minimumTab, "Flat tabs share the width equally, like Finder and Safari")
            let many = DocumentTabLayout(count: 6, activeIndex: 4, availableWidth: 900)
            check(!many.overflows && many.visibleRange.count == 6, "Six documents can fit instead of a fixed three-tab limit")
            check(many.activeWidth >= DocumentTabLayout.minimumTab && many.inactiveWidth == many.activeWidth && many.inactiveWidth < pair.inactiveWidth, "Every tab narrows equally as documents are added")
            let crowded = DocumentTabLayout(count: 12, activeIndex: 8, availableWidth: 700)
            check(crowded.overflows && crowded.visibleRange.contains(8) && crowded.hiddenCount == 12 - crowded.visibleRange.count, "Overflow includes the active document and counts every hidden tab")
            let firstLayout = DocumentTabLayout(count: 12, activeIndex: 0, availableWidth: 700)
            let lastLayout = DocumentTabLayout(count: 12, activeIndex: 11, availableWidth: 700)
            check(firstLayout.visibleRange.lowerBound == 0 && lastLayout.visibleRange.upperBound == 12, "Selecting either end reveals that complete tab")
            let narrow = DocumentTabLayout(count: 12, activeIndex: 8, availableWidth: 180)
            check(narrow.visibleRange == 8..<9 && narrow.activeWidth > 0, "Narrowest budget keeps a whole selected tab and both actions")
            let wide = DocumentTabLayout(count: 12, activeIndex: 8, availableWidth: 1600)
            check(!wide.overflows && wide.visibleRange.count > crowded.visibleRange.count, "Widening the window reveals more whole tabs")
            let invalid = [CGFloat.nan, .infinity, -.infinity, 0, -20]
            check(invalid.allSatisfy { DocumentTabLayout(count: 5, availableWidth: $0).width.isFinite }, "Transient invalid geometry never produces an invalid toolbar size")
            check(DocumentTabLayout(count: -1, activeIndex: -2, availableWidth: 700).visibleRange.isEmpty, "Negative transient counts are sanitized")
            check(DocumentTabLayout(count: 5, activeIndex: 99, availableWidth: 700).activeIndex == 4, "Stale active index is clamped after closing a tab")
            let geometries: [CGFloat] = [180, 280, 400, 600, 700, 900, 1024, 1400, 2200]
            let combinations = (0...100).allSatisfy { count in
                geometries.allSatisfy { width in
                    [0, count / 2, max(0, count - 1)].allSatisfy { index in
                        let layout = DocumentTabLayout(count: count, activeIndex: index, availableWidth: width)
                        let used = layout.visibleRange.reduce(CGFloat(0)) { $0 + layout.tabWidth(at: $1) }
                            + CGFloat(max(0, layout.visibleRange.count - 1)) * layout.spacing
                        let actions: CGFloat = DocumentTabLayout.plusWidth + (layout.overflows ? DocumentTabLayout.menuWidth : 0)
                        return layout.width <= width && layout.tabsWidth >= 0 && used <= layout.tabsWidth + 0.001
                            && layout.tabsWidth + actions <= layout.width + 0.001
                            && (count == 0 || layout.visibleRange.contains(layout.activeIndex))
                            && layout.visibleRange.lowerBound >= 0 && layout.visibleRange.upperBound <= count
                            && (layout.visibleRange.count <= 1 || layout.inactiveWidth >= DocumentTabLayout.minimumTab)
                    }
                }
            }
            check(combinations, "2727 count/width/selection combinations preserve whole tabs, minimum widths, active visibility, and fixed actions")
            // Build C: tabs live in a content strip, not in NSToolbar; the old
            // toolbar-origin geometry (DocumentHeaderLayout) and its 14 checks were removed.
            let name1 = "Adobe Scan 26 tháng 10 năm 2026 (1).pdf"
            let name3 = "Adobe Scan 26 tháng 10 năm 2026 (3).pdf"
            let short1 = DocumentTabTitle.display(name1, width: 50, active: false)
            let short3 = DocumentTabTitle.display(name3, width: 50, active: false)
            check(short1 != short3 && short1.hasSuffix("(1)") && short3.hasSuffix("(3)"), "Small inactive tabs preserve distinguishing numeric suffixes")
            check(DocumentTabTitle.display(name1, width: 900, active: true) == name1, "Wide tabs show the complete original filename")
            let decomposed = "Kết luận Hội Hùng 26 (1).pdf"
            let unicode = DocumentTabTitle.display(decomposed, width: 65, active: true)
            check(unicode.hasSuffix("(1)") && !unicode.contains("�"), "Truncating decomposed Vietnamese preserves graphemes and suffix")
            let measured = (unicode as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .medium)]).width
            check(measured <= 65, "Displayed Unicode title stays inside its measured text budget")
            check(DocumentTabTitle.display("", width: 50, active: false) == "", "Empty titles remain safe")
            check(DocumentTabTitle.display(name1, width: .nan, active: false) == "…", "Invalid text budget has a bounded fallback")
            let tabs = DocumentWorkspace()
            let first = tabs.open(url: fixture("Tên tài liệu tiếng Việt rất dài dùng kiểm tra tab thứ nhất", pages: 2))
            let last = tabs.open(url: fixture("Tên tài liệu tiếng Việt rất dài dùng kiểm tra tab thứ hai", pages: 3))
            let originalTitles = tabs.tabTitles
            _ = DocumentTabLayout(count: tabs.openTabs.count, availableWidth: 700)
            tabs.activeItemID = first; tabs.activeModel?.goToPage(1)
            tabs.move(first, before: nil)
            check(tabs.activeItemID == first && tabs.openTabs == [last, first] && tabs.activeModel?.currentPageIndex == 1,
                  "Dragging the active tab to the end preserves its document and page")
            check(tabs.tabTitles == originalTitles, "Tab layout never truncates the actual Unicode document titles")
        }
        // Native tab gestures share this insertion proposal with the real
        // workspace. Commit only at mouse-up; hover/cancel never reorder.
        do {
            let windowID = UUID()
            let ids = (0..<6).map { _ in UUID() }
            for source in ids.indices {
                for target in ids.indices where target != source {
                    for after in [false, true] {
                        let payload = DocumentTabDragPayload(workspaceID: windowID, tabID: ids[source])
                        let proposal = DocumentTabDropProposal.make(payload: payload, workspaceID: windowID,
                            tabs: ids, targetID: ids[target], after: after)
                        let workspace = DocumentWorkspace()
                        workspace.openTabs = ids
                        workspace.activeItemID = ids[3]
                        var expected = ids
                        expected.remove(at: source)
                        let destination = expected.firstIndex(of: ids[target])! + (after ? 1 : 0)
                        expected.insert(ids[source], at: destination)
                        if let proposal { workspace.move(proposal.sourceID, before: proposal.beforeID) }
                        check(proposal != nil && workspace.openTabs == expected && workspace.activeItemID == ids[3],
                              "Native tab proposal \(source + 1) \(after ? "after" : "before") \(target + 1) preserves selection and exact order")
                    }
                }
            }
            let payload = DocumentTabDragPayload(workspaceID: windowID, tabID: ids[0])
            check(DocumentTabDropProposal.make(payload: payload, workspaceID: UUID(), tabs: ids, targetID: ids[1], after: false) == nil,
                  "Tabs from a different window cannot reorder this workspace")
            check(DocumentTabDropProposal.make(payload: payload, workspaceID: windowID, tabs: [], targetID: nil, after: false) == nil,
                  "A closed source tab cannot be dropped at the end")
            check(DocumentTabDropProposal.make(payload: payload, workspaceID: windowID, tabs: ids, targetID: UUID(), after: false) == nil,
                  "A stale drop target cannot silently move a tab to the end")
            check(DocumentTabDropProposal.make(payload: payload, workspaceID: windowID, tabs: ids, targetID: ids[0], after: true) == nil,
                  "Dropping a tab on itself is inert")
            let end = DocumentTabDropProposal.make(payload: payload, workspaceID: windowID, tabs: ids, targetID: nil, after: true)
            check(end?.sourceID == ids[0] && end?.beforeID == nil, "The new-tab target places the dragged document at the end")
            let workspace = DocumentWorkspace()
            let firstURL = fixture("Kéo tab đang sửa", pages: 5)
            let secondURL = fixture("Kéo tab còn lại", pages: 2)
            let first = workspace.open(url: firstURL)
            let second = workspace.open(url: secondURL)
            workspace.activeItemID = first
            let model = workspace.activeModel!
            model.goToPage(3); model.isDirty = true
            let pdf = model.session.document
            let titles = workspace.tabTitles
            let hash = try FileIntegrity.sha256(firstURL)
            var compositionFinishes = 0
            model.finishInlineEditing = { compositionFinishes += 1; return false }
            let activePayload = DocumentTabDragPayload(workspaceID: workspace.instanceID, tabID: first)
            let hovering = DocumentTabDropProposal.make(payload: activePayload, workspaceID: workspace.instanceID,
                tabs: workspace.openTabs, targetID: second, after: true)
            check(hovering != nil && workspace.openTabs == [first, second], "Hovering and cancelling a native reorder never change the model")
            workspace.move(hovering!.sourceID, before: hovering!.beforeID)
            check(workspace.openTabs == [second, first] && workspace.activeItemID == first && model.currentPageIndex == 3,
                  "Dragging the dirty active tab preserves its document selection and reading page")
            check(model.isDirty && model.session.document === pdf && compositionFinishes == 0,
                  "Reordering keeps unsaved PDF state and does not force an IME composition to finish")
            let finalHash = try FileIntegrity.sha256(firstURL)
            check(workspace.tabTitles == titles && finalHash == hash, "Native reordering keeps Unicode filenames and source PDF bytes unchanged")
            model.finishInlineEditing = nil
            workspace.close(first); workspace.close(second)
        }
        // Build 46: tool shortcuts, stroke smoothing, search-driven highlight, fast undo restore.
        do {
            let url = root.appendingPathComponent("Tìm không dấu.pdf")
            var box = CGRect(x: 0, y: 0, width: 595, height: 842)
            let context = CGContext(url as CFURL, mediaBox: &box, nil)!
            context.beginPDFPage(nil); NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            "Hồ sơ vụ án số 12 — Đội điều tra".draw(at: CGPoint(x: 40, y: 760), withAttributes: [.font: NSFont(name: "Times New Roman", size: 14)!])
            "ho so bo sung".draw(at: CGPoint(x: 40, y: 720), withAttributes: [.font: NSFont(name: "Times New Roman", size: 14)!])
            NSGraphicsContext.restoreGraphicsState(); context.endPDFPage(); context.closePDF()
            let model = ViewerViewModel(); model.autosaveEnabled = false; model.open(url: url)
            try model.createWorkingCopy(to: root.appendingPathComponent("Tìm không dấu - làm việc.pdf")); model.autosaveEnabled = false
            model.searchIgnoresDiacritics = true; model.searchText = "ho so"; model.search()
            let hitTexts = model.searchSelections.compactMap { $0.string?.precomposedStringWithCanonicalMapping }
            check(model.searchHits.count == 2 && hitTexts == ["Hồ sơ", "ho so"], "Diacritic-insensitive search finds both forms, each at its own position")
            model.searchText = "doi dieu tra"; model.search()
            check(model.searchHits.count == 1, "đ matches d in diacritic-insensitive search")
            model.searchText = "ho so"; model.search()
            model.searchIgnoresDiacritics = false
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
            let pdf = SourceProtectedPDFView(frame: window.contentView!.bounds); pdf.document = model.session.document; pdf.sourceReadOnly = false
            pdf.onKey = { model.handleToolShortcut($0) }; window.contentView = pdf
            func key(_ c: String, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
                NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: 0)!
            }
            model.activateTask(.read); pdf.keyDown(with: key("r"))
            check(model.placeTool == nil, "Tool shortcuts are inactive outside the Annotations task")
            model.activateTask(.annotate); pdf.keyDown(with: key("r"))
            check(model.activeAnnotationTool == .rectangle, "R chooses Rectangle while the PDF has focus")
            pdf.keyDown(with: key("E", [.shift]))
            check(model.activeAnnotationTool == .eraseStroke, "Shift-E chooses the whole-stroke eraser")
            pdf.keyDown(with: key("v", [.command]))
            check(model.activeAnnotationTool == .eraseStroke, "Command shortcuts are not taken as tool keys")
            var raw: [CGPoint] = []
            for i in 0..<120 { raw.append(CGPoint(x: 100 + Double(i), y: 300 + sin(Double(i) / 8) * 10 + (i % 2 == 0 ? 0.4 : -0.4))) }
            let smooth = ObjectGeometry.smoothStroke(raw)
            let deviation = raw.map { r in zip(smooth, smooth.dropFirst()).map { ObjectGeometry.distance(r, to: $0, $1) }.min()! }.max()!
            check(smooth.count < raw.count / 2 && deviation < 1 && smooth.first == raw.first && smooth.last == raw.last, "Stroke smoothing removes jitter points, keeps endpoints and stays within 1 pt")
            let page = model.session.page(at: 0)!
            for n in 0..<50 {
                let path = NSBezierPath(); path.move(to: CGPoint(x: 50 + n * 5, y: 100)); path.line(to: CGPoint(x: 60 + n * 5, y: 200))
                _ = AnnotationService.addInkPath(in: model.session, pageIndex: 0, path: path, color: .red, width: 2)
            }
            let ink = page.annotations.last!, order = page.annotations.map(ObjectIdentifier.init)
            let start = ObjectGeometry.bounds(ink)
            model.selectObjects([PDFObjectRef(page: page, annotation: ink)]); model.nudgeObjects(dx: 10, dy: 0)
            model.undo()
            check(ObjectGeometry.bounds(ink) == start && page.annotations.map(ObjectIdentifier.init) == order, "Undo restores a moved stroke in place without reordering the page")
            model.redo()
            check(abs(ObjectGeometry.bounds(ink).minX - start.minX - 10) < 0.01, "Redo re-applies the stroke move")
        }
        // Build 47: concise menu bar — every command once, no clashing shortcuts.
        do {
            let flat = AppCommands.annotationGroups.flatMap { $0 }
            check(flat == WorkspaceAnnotationTool.allCases, "Annotation menu lists every tool exactly once, in palette order")
            let titles = WorkspaceTask.primaryTasks.map(AppCommands.taskMenuTitle)
            check(Set(titles).count == titles.count && !titles.contains(where: \.isEmpty), "Task submenu titles are distinct")
            let source = try String(contentsOf: URL(fileURLWithPath: "ViePDF/Sources/App/AppCommands.swift"), encoding: .utf8)
            let body = String(source[source.range(of: "var body: some Commands")!.lowerBound..<source.range(of: "static func taskMenuTitle")!.lowerBound])
            func matches(_ pattern: String) -> [String] {
                let regex = try! NSRegularExpression(pattern: pattern)
                return regex.matches(in: body, range: NSRange(body.startIndex..., in: body)).map { String(body[Range($0.range(at: 1), in: body)!]) }
            }
            let commands = matches(#"(?:Button|Toggle)\(L\("([^"]+)"\)"#)
            let repeated = Dictionary(grouping: commands, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted()
            check(commands.count >= 30 && repeated.isEmpty, "Each menu command label appears once (\(commands.count) commands)")
            let removed = ["Tab mới", "Về chế độ đọc", "Chọn chữ trên trang", "Quản lý trang", "Bảng nhận dạng văn bản",
                           "Trích chữ sang Word…", "Hiện bảng công cụ", "Thuộc tính chú thích", "Mật khẩu / che nội dung…"]
            check(!removed.contains(where: { body.contains("L(\"" + $0 + "\")") }), "Commands that duplicated a task or another item are gone")
            var shortcuts = matches(#"keyboardShortcut\(("[^"]+"(?:, modifiers: \[[^\]]*\])?)\)"#)
                .map { $0.contains("modifiers") ? $0 : $0 + ", modifiers: [.command]" }
            shortcuts += (1...5).map { "\"\($0)\", modifiers: [.command, .option]" } + (1...9).map { "\"\($0)\", modifiers: [.command]" }
            check(Set(shortcuts).count == shortcuts.count, "Menu keyboard shortcuts do not clash (\(shortcuts.count) shortcuts)")
            let menu = NSMenu()
            for title in ["A", "-", "-", "B", "-", "C", "-"] { menu.addItem(title == "-" ? .separator() : NSMenuItem(title: title, action: nil, keyEquivalent: "")) }
            NativeMenuLocalization.tidySeparators(menu)
            check(menu.items.filter { $0.isSeparatorItem && !$0.isHidden }.count == 2 && menu.items.last!.isHidden && menu.items.count == 7,
                  "Menu tidy hides doubled and trailing separators without removing items")
            let english = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "ViePDF/Resources/Localization/en.json"))) as! [String: String]
            check(AppCommands.shortcutLines.allSatisfy { english[$0] != nil } && commands.allSatisfy { english[$0] != nil },
                  "Every menu label and shortcut help line has an English translation")
        }
        // Build 48: minimal toolbar A — file title + state, floating tools, no status bar.
        do {
            let url = fixture("Thanh công cụ A")
            let model = ViewerViewModel(); model.autosaveEnabled = false; model.open(url: url)
            check(model.documentSubtitle == L("Trang %@ / %@", "1", String(model.pageCount)) + " · " + L("Bản gốc · chỉ đọc"),
                  "Reading subtitle shows the page and the read-only source")
            model.activateTask(.pages); model.selectedPageIndices = [0, 2]
            check(model.documentSubtitle.hasPrefix(L("Sắp xếp trang")) && model.documentSubtitle.contains("2 / \(model.pageCount)"),
                  "Pages subtitle names the task and the selection count")
            try model.createWorkingCopy(to: root.appendingPathComponent("Thanh công cụ A - làm việc.pdf")); model.autosaveEnabled = false
            model.activateTask(.annotate)
            check(model.sourceStatusText.hasPrefix(L("Bản làm việc · ")) && model.documentSubtitle.hasPrefix(AppCommands.taskMenuTitle(.annotate)),
                  "Annotate subtitle names the task and the working-copy state")
            check(SidebarTab.browsing == [.pages, .outline, .annotations], "Sidebar offers three text tabs; search opens from the toolbar")
            func source(_ path: String) throws -> String { try String(contentsOf: URL(fileURLWithPath: "ViePDF/Sources/" + path), encoding: .utf8) }
            let viewer = try source("Features/Viewer/ViewerView.swift"), library = try source("Features/Library/LibraryView.swift")
            let design = try source("Features/Viewer/WorkspaceDesign.swift"), toolbar = try source("Features/Viewer/WorkspaceToolbarA.swift")
            check(viewer.contains("PagePill(") && !viewer.contains("DocumentStatusBar(") && !viewer.contains("ReadingHUD("), "A small page pill replaces the status bar (build 54)")
            check(!library.contains("WorkspaceTaskSwitcher"), "The task switcher is gone")
            check(design.contains("case .read: EmptyView()") && design.contains(".flatToolStripStyle()"), "Reading has no task bar; other tasks use a flat strip")
            check(toolbar.contains("ToolbarSpacer(.flexible)") && toolbar.contains("struct HomeToolbarItems"), "Home actions sit at the trailing edge, title on the left")
        }
        // Build 49: native Liquid Glass with a material fallback before macOS 26.
        do {
            func source(_ path: String) throws -> String { try String(contentsOf: URL(fileURLWithPath: "ViePDF/Sources/" + path), encoding: .utf8) }
            let toolbar = try source("Features/Viewer/WorkspaceToolbarA.swift"), viewer = try source("Features/Viewer/ViewerView.swift")
            let library = try source("Features/Library/LibraryView.swift"), design = try source("Features/Viewer/WorkspaceDesign.swift")
            check(toolbar.contains("if #available(macOS 26.0, *)") && toolbar.contains("glassEffect(") && toolbar.contains(".background(.regularMaterial, in: shape)"),
                  "Glass uses the native effect on macOS 26+ and a material fallback before")
            check(library.contains("HSplitView {") && library.contains(".inspector(isPresented:") && !library.contains("NavigationSplitView"),
                  "Preview-style window: sidebar beside the page area, native inspector (build 54)")
            check(!library.contains(".liquidGlass(in: Capsule())") && toolbar.contains("func flatToolStripStyle()"),
                  "Tabs and task tools are flat strips, not glass capsules")
            check(toolbar.contains("model.revealSearch()") && !toolbar.contains("struct DocumentSearchField"),
                  "Find is a toolbar button that opens search in the sidebar, as in VieFinder")
            check(design.contains("ViewThatFits(in: .horizontal)") && design.contains(".labelStyle(.iconOnly)"),
                  "Floating task tools drop labels instead of overflowing narrow windows")
        }
        // Build 50: the page field follows scrolling (initial-page flag clears; scroll view is found).
        do {
            let url = fixture("Cuộn theo trang", pages: 6)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
            let pdf = SourceProtectedPDFView(frame: window.contentView!.bounds)
            pdf.displayMode = .singlePageContinuous
            pdf.document = PDFDocument(url: url)
            pdf.pendingInitialPageIndex = 3
            window.contentView = pdf
            pdf.applyPendingInitialPage()
            check(pdf.pendingInitialPageIndex == nil && pdf.currentPage.map { pdf.document!.index(for: $0) } == 3,
                  "The restore page is applied once the view is in a window and the flag clears")
            check(PDFViewWrapper.scrollView(in: pdf) != nil, "PDFKit's scroll view is found for page tracking and overlay scrolling")
            let bridge = try String(contentsOf: URL(fileURLWithPath: "ViePDF/Sources/Core/Bridge/PDFViewWrapper.swift"), encoding: .utf8)
            check(bridge.contains("func scrollPageChanged()") && bridge.contains("override func viewDidMoveToWindow()") && !bridge.contains("documentView?.enclosingScrollView?.contentView"),
                  "Scrolling reports the page under the viewport centre; the observer no longer depends on enclosingScrollView")
        }
        // Build 50: home page — start actions, continue-reading cards, drop to open.
        do {
            func source(_ path: String) throws -> String { try String(contentsOf: URL(fileURLWithPath: "ViePDF/Sources/" + path), encoding: .utf8) }
            let home = try source("Features/Library/HomeView.swift"), library = try source("Features/Library/LibraryView.swift")
            let toolbar = try source("Features/Viewer/WorkspaceToolbarA.swift")
            check(!home.contains("HomeActionCard") && home.contains("ForEach(items)"),
                  "Home lists every recent document; start-action cards are gone (build 56)")
            check(home.contains("RecentDocumentCard") && home.contains("QLThumbnailGenerator") && home.contains("lastPageIndex + 1"),
                  "Continue-reading cards show a first-page preview and the page reached")
            check(home.contains(".dropDestination(for: URL.self)") && home.contains("pathExtension.lowercased() == \"pdf\""),
                  "Dropping PDFs on the home page opens them; other files are ignored")
            check(library.contains("HomeView(items:") && !library.contains("Table(Array(library.items.prefix(50))"),
                  "The old recent-files table is replaced by the home page")
            check(toolbar.contains("struct HomeToolbarItems") && toolbar.contains("Tìm tài liệu đã mở") && toolbar.contains("Mở PDF…"),
                  "Home toolbar finds opened documents and opens PDFs")
            let english = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: "ViePDF/Resources/Localization/en.json"))) as! [String: String]
            check(["Tiếp tục đọc", "Kéo thả PDF vào đây", "Tìm tài liệu đã mở", "Xóa khỏi danh sách gần đây"].allSatisfy { english[$0] != nil },
                  "Home page labels have English translations")
        }
        // Build 51–54: Preview-style window at native proportions.
        do {
            func source(_ path: String) throws -> String { try String(contentsOf: URL(fileURLWithPath: "ViePDF/Sources/" + path), encoding: .utf8) }
            let toolbar = try source("Features/Viewer/WorkspaceToolbarA.swift"), library = try source("Features/Library/LibraryView.swift")
            let inspector = try source("Features/Viewer/DocumentInspectorView.swift"), tabs = try source("Features/Library/DocumentTabBar.swift")
            let viewer = try source("Features/Viewer/ViewerView.swift")
            check(!toolbar.contains("struct HomeTitle") && library.contains(".navigationSubtitle(activeVM?.documentSubtitle ?? L("),
                  "The system draws the title and subtitle on home and documents")
            check(!toolbar.contains("struct DocumentTitle") && !library.contains("toolbar(removing: .title)"),
                  "No hand-drawn title: the window title is the native one")
            check(inspector.contains("model.session.isWorkingCopy ? Color.accentColor : Color(nsColor: .systemGray)")
                  && inspector.contains("documentDetails"), "The inspector shows document details with a state-coloured tile")
            check(!toolbar.contains(".controlSize(.extraLarge)") && !library.contains(".controlSize(.extraLarge)"),
                  "Toolbar controls keep the native size that fits the bar")
            check(library.contains("if openTabs.count > 1 {") && library.contains(".frame(height: 28)") && tabs.contains("static let minimumTab: CGFloat = 110"),
                  "Flat 28 pt tabs across the full width from two documents, at least 110 pt each")
            check(toolbar.contains("systemImage: \"sidebar.right\"") && toolbar.contains("model.showInspector.toggle()") && !toolbar.contains("Đang chú thích"),
                  "The inspector button sits at the trailing edge; annotation lives in the Tools menu")
            check(viewer.contains("TaskContextBar(model: model, onCrop:") && !viewer.contains(".clipShape(RoundedRectangle(cornerRadius: 14"),
                  "Task tools sit in a strip under the tabs; the page area runs edge to edge")
            let pages = try source("Features/Viewer/PageListView.swift")
            let wrapper = try String(contentsOf: URL(fileURLWithPath: "ViePDF/Sources/Core/Bridge/PDFViewWrapper.swift"), encoding: .utf8)
            check(pages.contains("labelStyle(.iconOnly).help(tab.title)") && library.contains("minWidth: 196, idealWidth: 196"),
                  "Sidebar picker uses named icon segments in a 196 pt sidebar, never clipped")
            check(wrapper.contains("contentView.frame.width ?? bounds.width") && wrapper.contains("pageBreakMargins.left")
                  && wrapper.contains("scroll.autohidesScrollers = true"),
                  "Fit width leaves room for a visible scroller; an unneeded horizontal scroller hides")
            check(toolbar.contains("Color.black.opacity(0.78)"), "The page pill is opaque enough to read over page text")
        }

        // Build 55: VieFinder toolbar — native title, one glass capsule per control.
        do {
            func source(_ path: String) throws -> String { try String(contentsOf: URL(fileURLWithPath: "ViePDF/Sources/" + path), encoding: .utf8) }
            let toolbar = try source("Features/Viewer/WorkspaceToolbarA.swift"), workspace = try source("Features/Library/DocumentWorkspace.swift")
            check(workspace.contains("window.toolbarStyle = .unified") && workspace.contains("window.titleVisibility = .visible")
                  && !workspace.contains("unifiedCompact") && !workspace.contains("titleVisibility = .hidden"),
                  "Standard unified toolbar with the visible system title, not the compact style")
            check(toolbar.contains("Picker(L(\"Thu phóng\"), selection: $model.zoomPercent)") && toolbar.contains("model.zoomChoices"),
                  "A zoom pop-up names the current scale, like VieFinder's Workspace pop-up")
            check(toolbar.contains("Picker(L(\"Kiểu hiển thị\")") && toolbar.contains(".pickerStyle(.segmented).labelsHidden().fixedSize()")
                  && toolbar.contains("case .grid: activateTask(.pages)"), "One page · two pages · page grid as a segmented control")
            check(toolbar.contains("Label(L(\"Công cụ\"), systemImage: \"wrench.and.screwdriver\").labelStyle(.titleAndIcon)")
                  && toolbar.contains("Toggle(L(\"Chú thích\")"), "A labelled Tools menu holds annotation and the document tools")
            check(!toolbar.contains(".controlSize(.large)") && !toolbar.contains("ControlGroup") && !toolbar.contains("plainToolbarBackground"),
                  "Controls keep the system toolbar size and capsules")
        }
        // Build 56: features removed at the owner's request stay removed.
        do {
            let fm = FileManager.default
            let sources = (fm.enumerator(atPath: "ViePDF/Sources")?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".swift") }
            let all = try sources.map { try String(contentsOf: URL(fileURLWithPath: "ViePDF/Sources/" + $0), encoding: .utf8) }.joined(separator: "\n")
            let gone = ["Đọc to", "Sửa nội dung PDF gốc", "Ký số và xác minh", "Tạo trường…", "Phát hiện ô từ scan", "Kiểm tra và tính toán",
                        "Mục lục…", "Xuất sang Word, Excel, PowerPoint", "Làm sạch PDF", "Lập chỉ mục lại toàn bộ", "Xuất sao lưu", "Nhập sao lưu",
                        "Chèn kết quả thành ghi chú", "Chèn thành ghi chú", "Đánh dấu mọi kết quả tìm", "Đánh dấu tất cả kết quả"]
            check(gone.allSatisfy { !all.contains("L(\"" + $0) }, "No menu, toolbar or inspector entry for the 12 removed features")
            check(!all.contains("import AppIntents") && !all.contains("AVSpeechSynthesizer") && !all.contains("NativePDFEngine")
                  && !all.contains("SpotlightIndexer") && !all.contains("BackupService") && !all.contains("OfficePDFExport")
                  && !all.contains("PDFCertificateSigner") && !all.contains("FormDetectionService") && !all.contains("OutlineEditing"),
                  "Code for the removed features is gone")
            check(!fm.fileExists(atPath: "ViePDF/Resources/PDFEngine"), "The PDFium engine used only by content editing is no longer bundled")
            check(all.contains("deleteAllSearchableItems") && all.contains("spotlightIndexRemoved"), "Spotlight entries left by older builds are removed once")
            let goneB = ["So sánh PDF / scan", "Xử lý hàng loạt", "Số trang, đầu/chân trang, Bates", "Đánh số…", "Cửa sổ mới",
                         "Thư viện…", "Mở thư viện", "Bỏ yêu thích", "Nguồn và lịch sử xử lý", "Mở PDF từ Finder"]
            check(goneB.allSatisfy { !all.contains("L(\"" + $0) }, "No entry for comparison, batch, numbering, new window, library, favorites or processing history")
            check(!all.contains("PDFComparisonService") && !all.contains("BatchService") && !all.contains("PDFNumberingService")
                  && !all.contains("finderOpenMode") && !all.contains("recordOperation") && !all.contains("isFavorite"),
                  "Code for the removed group-B features is gone")
            check(all.contains("saved.flatMap(\\.documents)"), "Windows saved by older builds reopen as tabs of the one window")
            let commands = try String(contentsOf: URL(fileURLWithPath: "ViePDF/Sources/App/AppCommands.swift"), encoding: .utf8)
            check(commands.contains("Menu(L(\"Mở gần đây\"))") && commands.contains("workspace?.openRecent(item.id)")
                  && all.contains("recents: Array(library.items.prefix(10))"), "File › Open Recent lists the ten most recent documents")
            check(all.contains("takeRestoration(sceneKey, workspace: workspace.instanceID)") && all.contains("for id in incoming { workspace.move(id, before: nil) }"),
                  "Previous tabs come back even when the app is opened with a PDF from Finder; that PDF stays last and selected")
            check(all.contains("relinkID = id; showRelinker = true"), "Opening a moved recent file asks to locate it again")
            check(all.contains(".onChange(of: openTabs) { _, _ in persistSession() }") && all.contains(".onChange(of: activeVM?.currentPageIndex) { _, _ in persistSession() }")
                  && all.contains("WorkspaceResumeStore.scheduleCapture(workspace)"), "Build 58: tabs, selection and page are saved as they change, not only at Quit")
            check(all.contains("WorkspaceOpeningPlan.release(workspace.instanceID)") && all.contains("guard !workspaces.isEmpty else { return }"),
                  "Build 58: closing the window keeps its tabs for the next window and the next launch")
            check(all.contains("mutating func writeOutlines") && all.contains("FormFieldFlags.isRequired"),
                  "Saving still writes the document outline and keeps required/read-only flags of older fields")
        }
        print("ALL \(checks) CHECKS PASSED")
    }
}

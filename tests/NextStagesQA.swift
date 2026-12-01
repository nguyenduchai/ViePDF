import AppKit
import PDFKit

final class AppDelegate:NSObject { nonisolated(unsafe) static var pendingURLs:[URL]=[] }
@main struct NextStagesQA {
    struct Result:Codable { let id:String;let passed:Bool;let detail:String }
    @MainActor static func main() async throws {
        _ = NSApplication.shared;UserDefaults.standard.register(defaults:["autosave":false])
        let root=URL(fileURLWithPath:ProcessInfo.processInfo.environment["MOPDF_DATA_DIRECTORY"]!),fm=FileManager.default
        var results:[Result]=[]
        func check(_ value:Bool,_ detail:String) {let id=String(format:"NEXT%03d",results.count+1);results.append(Result(id:id,passed:value,detail:detail));print("\(value ? "PASS":"FAIL") [\(id)] \(detail)");fflush(nil)}
        func file(_ name:String)->URL { root.appendingPathComponent(name) }
        func rejects(_ detail:String,_ body:() throws -> Void) { do { try body();check(false,detail) } catch {check(true,detail)} }
        func textPDF()->PDFDocument {
            let content="BT /F1 16 Tf 30 360 Td (SOURCE ORIGINAL SECRET) Tj ET\nBT /F1 12 Tf 30 300 Td (UNCHANGED SECOND LINE) Tj ET\n"
            let objects=[1:"<< /Type /Catalog /Pages 2 0 R >>",2:"<< /Type /Pages /Count 1 /Kids [3 0 R] >>",3:"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 500] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",4:"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",5:"<< /Length \(content.utf8.count) >>\nstream\n\(content)endstream"]
            var data=Data("%PDF-1.7\n".utf8),offsets:[Int]=[0]
            for id in 1...5 {offsets.append(data.count);data.append(Data("\(id) 0 obj\n\(objects[id]!)\nendobj\n".utf8))}
            let xref=data.count;data.append(Data("xref\n0 6\n0000000000 65535 f \n".utf8));for offset in offsets.dropFirst() {data.append(Data(String(format:"%010d 00000 n \n",offset).utf8))};data.append(Data("trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8));return PDFDocument(data:data)!
        }
        func imagePDF(_ color:NSColor)->PDFDocument {
            let image=NSImage(size:CGSize(width:400,height:500));image.lockFocus();NSColor.white.setFill();NSRect(x:0,y:0,width:400,height:500).fill();color.setFill();NSRect(x:40,y:70,width:100,height:80).fill();image.unlockFocus()
            let d=PDFDocument();d.insert(PDFPage(image:image)!,at:0);return d
        }
        func widgets(_ doc:PDFDocument)->[PDFAnnotation] { (0..<doc.pageCount).flatMap { doc.page(at:$0)?.annotations ?? [] }.filter { $0.type=="Widget" } }
        let source=textPDF();try FormPDFWriter.write(source,to:file("Original.pdf"))
        // Build 56 removed original-content editing, Office export, outline editing,
        // form rules/detection, certificate signing and comparison; the remaining
        // checks cover the cleanup engine used by redaction, OCR preparation, and
        // that saving preserves data written by older builds.
        // Saving keeps a document's own outline (bookmarks).
        let outlined=textPDF(),outlineRoot=PDFOutline(),chapter=PDFOutline(),section=PDFOutline()
        chapter.label="Chương 1";chapter.destination=PDFDestination(page:outlined.page(at:0)!,at:CGPoint(x:0,y:400))
        section.label="Mục con";section.destination=PDFDestination(page:outlined.page(at:0)!,at:CGPoint(x:0,y:300))
        chapter.insertChild(section,at:0);outlineRoot.insertChild(chapter,at:0);outlined.outlineRoot=outlineRoot
        try FormPDFWriter.write(outlined,to:file("Outline.pdf"));let reopened=PDFDocument(url:file("Outline.pdf"))!
        check(reopened.outlineRoot?.child(at:0)?.child(at:0)?.label=="Mục con","Saving preserves a nested outline")
        // Fields authored by older builds keep their rule data and required flag.
        let form=textPDF(),page=form.page(at:0)!
        func addField(_ name:String,_ value:String,flags:Int=0,rule:String?=nil)->PDFAnnotation {
            var c=EditableFieldConfig();c.name=name
            let a=PDFAnnotation(bounds:CGRect(x:30,y:40+CGFloat(page.annotations.count)*36,width:180,height:30),forType:.widget,withProperties:nil)
            EditableFormService.apply(c,to:a);a.widgetStringValue=value
            if flags != 0 {a.setValue(flags,forAnnotationKey:PDFAnnotationKey(rawValue:"/Ff"))}
            if let rule {a.setValue(rule,forAnnotationKey:PDFAnnotationKey(rawValue:"/VioPDFFormRule"))}
            page.addAnnotation(a);return a
        }
        let legacyRule=Data(#"{"required":true,"calculation":"sum","inputs":"A\nB"}"#.utf8).base64EncodedString()
        let required=addField("A","12.5",flags:2),total=addField("Total","14.5",flags:1,rule:legacyRule)
        _ = addField("B","2");_ = addField("Email","");_ = addField("Date","")
        check(FormFieldFlags.isRequired(required) && FormFieldFlags.isReadOnly(total),"Required and read-only flags are read from the field")
        try FormPDFWriter.write(form,to:file("Legacy-fields.pdf"));let savedForm=PDFDocument(url:file("Legacy-fields.pdf"))!
        let savedTotal=widgets(savedForm).first { $0.fieldName=="Total" }
        check(savedTotal?.value(forAnnotationKey:PDFAnnotationKey(rawValue:"/VioPDFFormRule")) as? String==legacyRule,"Saving keeps an older field rule untouched")
        check(savedTotal?.widgetStringValue=="14.5","Saving keeps the stored calculated value")
        check(widgets(savedForm).count==5,"Saving keeps every authored field")
        let editModel=ViewerViewModel();editModel.open(url:file("Legacy-fields.pdf"));editModel.makeQAWorkingCopy()
        if let field=editModel.formFields.first(where:{$0.name=="Total"}) {
            editModel.setFormText(field:field,value:"999")
            check(widgets(editModel.session.document!).first { $0.fieldName=="Total" }?.widgetStringValue=="14.5","A read-only calculated field cannot be typed over")
        } else { check(false,"A read-only calculated field cannot be typed over") }
        let cleanSource=textPDF();cleanSource.documentAttributes=[PDFDocumentAttribute.authorAttribute:"TOP SECRET AUTHOR",PDFDocumentAttribute.titleAttribute:"PRIVATE TITLE"]
        var editor=try PDFIncrementalEditor(cleanSource.dataRepresentation()!);var catalog=try editor.dictionary(editor.root)
        let metadata=editor.allocate(),script=editor.allocate(),attachment=editor.allocate(),spec=editor.allocate()
        let xml="<x:xmpmeta xmlns:x='adobe:ns:meta/'>TOP SECRET XMP</x:xmpmeta>"
        editor.updates[metadata]="<< /Type /Metadata /Subtype /XML /Length \(xml.utf8.count) >>\nstream\n\(xml)\nendstream"
        editor.updates[script]="<< /S /JavaScript /JS (app.alert\\(PRIVATE SCRIPT\\)) >>"
        let payload="TOP SECRET ATTACHMENT";editor.updates[attachment]="<< /Type /EmbeddedFile /Length \(payload.utf8.count) >>\nstream\n\(payload)\nendstream"
        editor.updates[spec]="<< /Type /Filespec /F (private.txt) /EF << /F \(attachment) 0 R >> >>"
        catalog["Metadata"]="\(metadata) 0 R";catalog["OpenAction"]="\(script) 0 R";catalog["Names"]="<< /EmbeddedFiles << /Names [(private.txt) \(spec) 0 R] >> >>";editor.updates[editor.root]=PDFSyntax.dictionary(catalog)
        let dirtyData=editor.finish();try dirtyData.write(to:file("Dirty.pdf"));let dirty=PDFDocument(data:dirtyData)!
        let cleaned=try await PDFCleanupService.clean(dirty,options:PDFCleanupOptions(),progress:{_ in});try cleaned.write(to:file("Clean.pdf"));let clean=PDFDocument(data:cleaned)!
        check(clean.string?.contains("SOURCE ORIGINAL SECRET")==true,"Metadata cleanup preserves visible original text")
        check(clean.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String != "TOP SECRET AUTHOR","Metadata cleanup removes document author")
        check(!String(decoding:cleaned,as:UTF8.self).contains("TOP SECRET XMP") && !String(decoding:cleaned,as:UTF8.self).contains("TOP SECRET ATTACHMENT"),"Full rewrite drops unreachable XMP/attachment bytes")
        check(!String(decoding:cleaned,as:UTF8.self).contains("PRIVATE SCRIPT"),"Cleanup drops script payload bytes")
        let cleanForms=try await PDFCleanupService.clean(form,options:PDFCleanupOptions(),progress:{_ in});try cleanForms.write(to:file("Clean-rules.pdf"))
        check(widgets(PDFDocument(data:cleanForms)!).count==5,"Cleanup preserves authored AcroForm fields")
        var strict=PDFCleanupOptions();strict.rasterOnly=true
        let rasterOnly=try await PDFCleanupService.clean(form,options:strict,progress:{_ in});try rasterOnly.write(to:file("Raster-only.pdf"))
        check(!SearchableOCRService.hasStoredText(PDFDocument(data:rasterOnly)!.page(at:0)!),"Raster-only cleanup removes stored text")
        check(widgets(PDFDocument(data:rasterOnly)!).isEmpty,"Raster-only cleanup removes interactive forms")
        func scanImage(angle:Double=0,boxes:Bool=false)->Data {
            let image=NSImage(size:CGSize(width:600,height:800));image.lockFocus();NSColor.white.setFill();NSRect(x:0,y:0,width:600,height:800).fill()
            if boxes {NSColor.black.setStroke();for r in [NSRect(x:60,y:550,width:300,height:45),NSRect(x:70,y:180,width:40,height:40)] {let p=NSBezierPath(rect:r);p.lineWidth=3;p.stroke()} }
            else {let transform=NSAffineTransform();transform.rotate(byDegrees:CGFloat(angle));transform.concat();NSColor.black.setFill();for y in stride(from:150,through:650,by:70) {for x in stride(from:70,through:470,by:30) {NSRect(x:x,y:y,width:20,height:4).fill()} } }
            image.unlockFocus();return NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!
        }
        let tilted=scanImage(angle:3)
        let disabled=try await OCRImagePreparation.prepare(tilted,options:OCRPreprocessingOptions())
        check(disabled.data==tilted && disabled.transform == .identity,"Disabled OCR preparation preserves original image bytes")
        var prep=OCRPreprocessingOptions();prep.deskew=true
        let straight=try await OCRImagePreparation.prepare(tilted,options:prep)
        check(abs(straight.angle)>=2.5 && abs(straight.angle)<=3.5,"Deskew estimates a synthetic three-degree scan slope")
        let again=try await OCRImagePreparation.prepare(straight.data,options:prep)
        check(abs(again.angle)<=0.5,"Deskew output is measured as horizontal on a second pass")
        let pixelBox=CGRect(x:100,y:300,width:120,height:20),transformed=pixelBox.applying(straight.transform)
        let normalized=CGRect(x:transformed.minX/straight.preparedSize.width,y:transformed.minY/straight.preparedSize.height,width:transformed.width/straight.preparedSize.width,height:transformed.height/straight.preparedSize.height)
        let mapped=straight.originalBounds(normalized)
        check(mapped.contains(CGPoint(x:pixelBox.midX/straight.originalSize.width,y:pixelBox.midY/straight.originalSize.height)) && mapped.width<0.22,"Prepared OCR boxes map back to source page coordinates")
        prep.denoise=true;let filtered=try await OCRImagePreparation.prepare(tilted,options:prep)
        check(NSBitmapImageRep(data:filtered.data) != nil,"Deskew and noise reduction return a decodable image")
        rejects("Malformed OCR image rejects") {_ = try OCRImagePreparation.process(Data([1,2,3]),options:prep)}
        try straight.data.write(to:file("Deskew.png"));try tilted.write(to:file("Tilted.png"))
        let data=try JSONEncoder().encode(results);try data.write(to:file("next-results.json"))
        print("RESULT: \(results.filter(\.passed).count) PASS / \(results.filter { !$0.passed }.count) FAIL")
        if results.contains(where: { !$0.passed }) { exit(1) }
    }
}

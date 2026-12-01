import AppKit
import PDFKit

/// Native object interaction surface. PDFKit annotations are updated during the gesture;
/// snapshots are committed once on mouse-up, or restored on Escape.
final class InkOverlayView: NSView, NSTextViewDelegate {
    weak var pdfView: PDFView?
    var model: ViewerViewModel?
    var strokeColor: NSColor = .red
    var lineWidth: CGFloat = 3
    var selectMode = false
    var placeArmed = false
    var selectedPageRect: (page: PDFPage, rect: CGRect)?
    var onStroke: ((PDFPage, NSBezierPath) -> Void)?
    var onSelect: ((PDFPage, NSPoint) -> Void)?
    var onMoveEnd: ((PDFPage, NSPoint) -> Void)?
    var onDelete: (() -> Void)?
    var onCancel: (() -> Void)?
    private enum Gesture { case move, resize(Int), create(AnnotationTool), ink, lasso, erase }
    private var gesture: Gesture?
    private var page: PDFPage?
    private var start = CGPoint.zero
    private var last = CGPoint.zero
    private var originalRect = CGRect.zero
    private var points: [CGPoint] = []
    private var draft: PDFAnnotation?
    private var hover: (PDFPage, PDFAnnotation)?
    private var tracking: NSTrackingArea?
    private var textView: ObjectTextView?
    private var editingRef: PDFObjectRef?
    private var finishingText = false
    private var lastRevision = -1

    override init(frame: NSRect) { super.init(frame:frame); wantsLayer = true }
    @available(*, unavailable) required init?(coder:NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.mouseMoved,.mouseEnteredAndExited,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(area); tracking=area
    }
    override func resetCursorRects() {
        addCursorRect(bounds,cursor: model?.selectMode == true ? .arrow : .crosshair)
    }
    private func pagePoint(_ event:NSEvent) -> (PDFPage, CGPoint)? {
        guard let pdfView else { return nil }
        let location=pdfView.convert(event.locationInWindow,from:nil)
        guard let page=pdfView.page(for:location,nearest:false) else{return nil}
        return (page,pdfView.convert(location,to:page))
    }
    private func point(_ event:NSEvent, on page:PDFPage) -> CGPoint {
        guard let pdfView else{return .zero}
        return pdfView.convert(pdfView.convert(event.locationInWindow,from:nil),to:page)
    }
    private func viewPoint(_ point:CGPoint, on page:PDFPage) -> CGPoint {
        guard let pdfView else{return .zero}
        return convert(pdfView.convert(point,from:page),from:pdfView)
    }
    private func viewRect(_ rect:CGRect,on page:PDFPage) -> CGRect {
        guard let pdfView else{return .zero}
        return convert(pdfView.convert(rect,from:page),from:pdfView)
    }
    private func handles(_ rect:CGRect) -> [CGPoint] {
        [CGPoint(x:rect.minX,y:rect.minY),CGPoint(x:rect.midX,y:rect.minY),CGPoint(x:rect.maxX,y:rect.minY),CGPoint(x:rect.maxX,y:rect.midY),CGPoint(x:rect.maxX,y:rect.maxY),CGPoint(x:rect.midX,y:rect.maxY),CGPoint(x:rect.minX,y:rect.maxY),CGPoint(x:rect.minX,y:rect.midY)]
    }
    func syncFromModel() {
        guard let model else{return}
        if let editingRef, !model.selectedObjects.contains(where:{$0.annotation === editingRef.annotation}) || !model.selectMode && !model.keepObjectTool { _ = finishText() }
        if lastRevision != model.objectPreviewRevision { lastRevision=model.objectPreviewRevision; redraw() }
        if let textView, let ref=editingRef, !textView.hasMarkedText(), textView.string != (ref.annotation.contents ?? "") {
            textView.string=ref.annotation.contents ?? ""
        }
        positionTextView()
        if model.objectPointerGesture == false && gesture != nil { clearGesture() }
        discardCursorRects()
    }
    private func redraw() {
        var pages = model?.selectedObjects.map(\.page) ?? []
        if let page {pages.append(page)}
        if let model {pages += model.objectEditBefore?.map(\.page) ?? []}
        var seen = Set<ObjectIdentifier>()
        for p in pages where seen.insert(ObjectIdentifier(p)).inserted {pdfView?.annotationsChanged(on:p)}
        pdfView?.documentView?.needsDisplay = true
        pdfView?.needsDisplay = true
        needsDisplay = true
    }
    override func mouseMoved(with event:NSEvent) {
        hover=nil
        guard let model, let tool=model.placeTool, let (page,p)=pagePoint(event) else{needsDisplay=true;return}
        let size = model.placementSize(tool)
        let rect=AnnotationService.clampedRect(center:p,size:size,in:page.bounds(for:.cropBox))
        if let annotation=model.makePlacedObject(tool:tool,page:page,rect:rect) {hover=(page,annotation)}
        needsDisplay=true
    }
    override func mouseExited(with event:NSEvent) {hover=nil;needsDisplay=true}
    override func mouseDown(with event:NSEvent) {
        guard let model, model.canEdit, let (p,loc)=pagePoint(event) else{return}
        if !finishText(){return}
        window?.makeFirstResponder(self)
        page=p;start=loc;last=loc;points=[loc];hover=nil;draft=nil
        if model.lassoEnabled {gesture = .lasso}
        else if model.erasing {gesture = .erase;model.beginObjectEdit(pages:[p],label:model.eraseWholeStroke ? L("Tẩy nét") : L("Tẩy đoạn nét"));erase(at:loc)}
        else if model.inkDrawingEnabled {gesture = .ink;model.beginObjectEdit(pages:[p],label:L("Vẽ nét"))}
        else if let tool=model.placeTool {gesture = .create(tool);model.beginObjectEdit(pages:[p],label:L("Chèn đối tượng"))}
        else if model.selectMode {
            let screen=convert(event.locationInWindow,from:nil)
            if model.selectedObjects.first?.page === p, let rect=model.objectBounds, model.canResizeObjects,
               let index=handles(rect).firstIndex(where:{ q in let v=viewPoint(q,on:p);return hypot(v.x-screen.x,v.y-screen.y)<7 }) {
                originalRect=rect;gesture = .resize(index);model.beginObjectEdit(label:L("Đổi kích thước"))
            } else {
                let hit=p.annotations.reversed().first {ObjectGeometry.supported($0) && ObjectGeometry.hit($0,at:loc,tolerance:5/max(pdfView?.scaleFactor ?? 1,0.1))}
                let extending=event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift)
                if extending || hit == nil || !model.selectedObjects.contains(where:{$0.annotation === hit}) {
                    model.selectObject(at:loc,page:p,extending:extending,tolerance:5/max(pdfView?.scaleFactor ?? 1,0.1))
                }
                if event.clickCount >= 2, let ref=model.selectedObjects.first, ["FreeText","Text"].contains(ref.annotation.type ?? "") {startText(ref);redraw();return}
                if !extending, let rect=model.objectBounds, hit != nil {originalRect=rect;gesture = .move;model.beginObjectEdit(label:L("Di chuyển đối tượng"))}
            }
        }
        model.objectPointerGesture = gesture != nil
        redraw()
    }
    override func mouseDragged(with event:NSEvent) {
        guard let model, let page, let gesture else{return}
        let p=point(event,on:page);last=p
        switch gesture {
        case .move:
            model.previewTransform(from:originalRect,to:model.clampObjectRect(originalRect.offsetBy(dx:p.x-start.x,dy:p.y-start.y),page:page))
        case .resize(let handle):
            var r=originalRect
            if [0,6,7].contains(handle){r.origin.x=p.x;r.size.width=originalRect.maxX-p.x}
            if [2,3,4].contains(handle){r.size.width=p.x-originalRect.minX}
            if [0,1,2].contains(handle){r.origin.y=p.y;r.size.height=originalRect.maxY-p.y}
            if [4,5,6].contains(handle){r.size.height=p.y-originalRect.minY}
            r=r.standardized
            if model.selectedObjects.contains(where:{$0.annotation.type == "Ink" || LiveImageAnnotation.isImage($0.annotation)}) || event.modifierFlags.contains(.shift) {
                let ratio=originalRect.width/max(originalRect.height,1)
                r.size.height=max(4,r.width/ratio)
                if [0,1,2].contains(handle){r.origin.y=originalRect.maxY-r.height}
            }
            model.previewTransform(from:originalRect,to:model.clampObjectRect(r,page:page))
        case .create(let tool):
            var rect=CGRect(x:min(start.x,p.x),y:min(start.y,p.y),width:max(4,abs(start.x-p.x)),height:max(4,abs(start.y-p.y)))
            if event.modifierFlags.contains(.shift),tool == .rectangle || tool == .ellipse {let side=max(rect.width,rect.height);rect.size=CGSize(width:side,height:side);rect.origin=CGPoint(x:p.x<start.x ? start.x-side:start.x,y:p.y<start.y ? start.y-side:start.y)}
            if tool == .signature || tool == .image {let size=model.placementSize(tool);rect.size.height=rect.width*size.height/max(size.width,1)}
            rect=model.clampObjectRect(rect,page:page)
            if let draft {
                if tool == .signature {let before=ObjectSnapshot(draft);before.transform(from:ObjectGeometry.bounds(draft),to:rect)} else {draft.bounds=rect}
            } else if let a=model.makePlacedObject(tool:tool,page:page,rect:rect) {draft=a;page.addAnnotation(a)}
            model.touchObjectPreview()
        case .ink:
            let box=page.bounds(for:.cropBox)
            let clamped=CGPoint(x:min(max(p.x,box.minX),box.maxX),y:min(max(p.y,box.minY),box.maxY))
            // Trackpads report sub-pixel motion; points closer than 0.75 px on
            // screen add path length and redraw cost without visible detail.
            if let previous=points.last {
                let a=viewPoint(previous,on:page),b=viewPoint(clamped,on:page)
                if points.count>1, hypot(a.x-b.x,a.y-b.y)<0.75 {return}
            }
            points.append(clamped)
            updateInk()
        case .lasso:points.append(p)
        case .erase:
            // Sample the travelled segment so quick mouse motion cannot skip a stroke.
            let count=max(1,Int(hypot(p.x-points.last!.x,p.y-points.last!.y)/max(1,model.eraserRadius/2)))
            let a=points.last!;for i in 1...count{erase(at:CGPoint(x:a.x+(p.x-a.x)*CGFloat(i)/CGFloat(count),y:a.y+(p.y-a.y)*CGFloat(i)/CGFloat(count)))};points.append(p)
        }
        redraw()
    }
    private func updateInk() {
        guard let model,let page,points.count>=2 else{return}
        let path=NSBezierPath();path.move(to:points[0]);for p in points.dropFirst(){path.line(to:p)}
        if let draft {ObjectGeometry.setPagePaths([path],on:draft)} else {
            let a=PDFAnnotation(bounds:.zero,forType:.ink,withProperties:nil);a.color=NSColor(model.inkColor)
            let b=PDFBorder();b.lineWidth=CGFloat(model.inkLineWidth);a.border=b
            ObjectGeometry.setOpacity(a.color.alphaComponent,on:a)
            ObjectGeometry.setPagePaths([path],on:a);page.addAnnotation(a);draft=a
        }
        model.touchObjectPreview()
    }
    private func erase(at point:CGPoint) {
        guard let model,let page else{return}
        model.eraseInk(page:page,at:point,radius:CGFloat(model.eraserRadius)/max(pdfView?.scaleFactor ?? 1,0.1),whole:model.eraseWholeStroke)
    }
    override func mouseUp(with event:NSEvent) {
        guard let model,let page,let gesture else{return}
        model.objectPointerGesture=false
        switch gesture {
        case .create(let tool):
            if draft == nil {
                let size=model.placementSize(tool)
                let rect=AnnotationService.clampedRect(center:start,size:size,in:page.bounds(for:.cropBox))
                if let a=model.makePlacedObject(tool:tool,page:page,rect:rect){draft=a;page.addAnnotation(a)}
            }
            if let draft {
                model.finishPlacedObject(draft,page:page)
                if tool == .text || tool == .note {startText(PDFObjectRef(page:page,annotation:draft))}
            } else {model.cancelObjectEdit()}
        case .ink:
            if draft == nil {points.append(CGPoint(x:start.x+0.01,y:start.y+0.01));updateInk()}
            else if let draft, points.count >= 3 {
                // Smooth the hand-drawn polyline once, at the end of the stroke.
                let box=page.bounds(for:.cropBox)
                let smooth=ObjectGeometry.smoothStroke(points).map { CGPoint(x:min(max($0.x,box.minX),box.maxX),y:min(max($0.y,box.minY),box.maxY)) }
                let path=NSBezierPath();path.move(to:smooth[0]);for q in smooth.dropFirst(){path.line(to:q)}
                ObjectGeometry.setPagePaths([path],on:draft)
            }
            model.commitObjectEdit()
        case .lasso:model.lassoSelect(page:page,polygon:points,extending:event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift))
        default:model.commitObjectEdit()
        }
        clearGesture();redraw()
    }
    private func clearGesture() {gesture=nil;page=nil;points=[];draft=nil;hover=nil;model?.objectPointerGesture=false;needsDisplay=true}
    override func scrollWheel(with event:NSEvent) {
        if let scrollView = pdfView.flatMap(PDFViewWrapper.scrollView(in:)) { scrollView.scrollWheel(with:event) }
        else { pdfView?.scrollWheel(with:event) }
        positionTextView();needsDisplay=true
    }
    override func keyDown(with event:NSEvent) {
        guard let model else{return}
        if event.keyCode == 53 {
            if gesture != nil {model.cancelObjectEdit();clearGesture()} else {model.selectedAnnotation=nil;model.objectSelection=[];model.interaction = .text}
            redraw()
        } else if event.keyCode == 51 || event.keyCode == 117 {model.removeSelectedObjects();redraw()}
        else if gesture == nil, textView == nil, model.handleToolShortcut(event) {redraw()}
        else if [123,124,125,126].contains(event.keyCode) {
            let amount:CGFloat=event.modifierFlags.contains(.shift) ? 10:1
            model.nudgeObjects(dx:event.keyCode == 123 ? -amount:event.keyCode == 124 ? amount:0,dy:event.keyCode == 125 ? -amount:event.keyCode == 126 ? amount:0);redraw()
        } else {super.keyDown(with:event)}
    }
    private func startText(_ ref:PDFObjectRef) {
        guard let model else{return}
        model.beginObjectEdit(pages:[ref.page],label:L("Sửa chữ"))
        let editor=ObjectTextView(frame:.zero);editor.delegate=self;editor.isRichText=false;editor.allowsUndo=true
        editor.drawsBackground=true;editor.backgroundColor = .textBackgroundColor
        editor.textContainerInset=CGSize(width:2,height:2);editor.textContainer?.lineFragmentPadding=0
        editor.string=ref.annotation.contents ?? "";editor.isVerticallyResizable=false
        editor.autoresizingMask=[];editor.onFinish={ [weak self] cancel in
            guard let self else{return};if cancel{self.model?.cancelObjectEdit()};_ = self.finishText(commit:!cancel)
        }
        textView=editor;editingRef=ref;addSubview(editor);positionTextView();window?.makeFirstResponder(editor)
        model.finishInlineEditing={ [weak self] in self?.finishText() ?? true }
    }
    func viewportChanged() { positionTextView(); needsDisplay = true }
    override func layout() { super.layout(); viewportChanged() }
    private func positionTextView() {
        guard let editor=textView,let ref=editingRef,let pdfView else{return}
        var frame=viewRect(ref.annotation.bounds,on:ref.page)
        if ref.annotation.type == "Text" {frame=CGRect(x:frame.minX,y:frame.maxY+5,width:280,height:100);frame.origin.x=min(max(0,frame.minX),max(0,bounds.width-frame.width));frame.origin.y=min(max(0,frame.minY),max(0,bounds.height-frame.height))}
        editor.frame=frame
        let scale=ref.annotation.type == "Text" ? 1:pdfView.scaleFactor
        editor.font=NSFont(name:ref.annotation.font?.fontName ?? "Helvetica",size:(ref.annotation.font?.pointSize ?? 14)*scale)
        editor.textColor=(ref.annotation.fontColor ?? .textColor).withAlphaComponent(ObjectGeometry.opacity(ref.annotation))
        editor.textContainer?.containerSize=CGSize(width:max(10,frame.width-4),height:100000)
    }
    func textDidChange(_ notification:Notification) {
        guard let model,let editor=textView,let ref=editingRef else{return}
        model.beginObjectEdit(pages:[ref.page],label:L("Sửa chữ"))
        ref.annotation.contents=editor.string
        if ref.annotation.type == "FreeText",let container=editor.textContainer,let layout=editor.layoutManager {
            layout.ensureLayout(for:container)
            let height=(layout.usedRect(for:container).height+4)/max(pdfView?.scaleFactor ?? 1,0.1)
            if height>ref.annotation.bounds.height {var r=ref.annotation.bounds;r.origin.y-=height-r.height;r.size.height=height;ref.annotation.bounds=model.clampObjectRect(r,page:ref.page)}
        }
        model.touchObjectPreview();redraw();positionTextView()
    }
    @discardableResult func finishText(commit:Bool=true) -> Bool {
        guard !finishingText,let editor=textView else{return true}
        if editor.hasMarkedText(){return false}
        finishingText=true;defer{finishingText=false}
        if commit {model?.commitObjectEdit()}
        editor.removeFromSuperview();textView=nil;editingRef=nil;model?.finishInlineEditing=nil
        window?.makeFirstResponder(self);redraw();return true
    }
    func textDidEndEditing(_ notification:Notification) {if !finishingText{_ = finishText()}}
    override func draw(_ dirtyRect:NSRect) {
        super.draw(dirtyRect)
        guard let model else{return}
        if let hover {drawAnnotation(hover.1,on:hover.0,opacity:0.7)}
        if let rect=model.objectBounds,let page=model.selectedObjects.first?.page {
            let r=viewRect(rect,on:page);NSColor.systemBlue.setStroke();let p=NSBezierPath(rect:r);p.lineWidth=1;p.stroke()
            if model.canResizeObjects && !model.inkDrawingEnabled {
                for q in handles(rect) {let v=viewPoint(q,on:page);let b=NSBezierPath(rect:CGRect(x:v.x-3,y:v.y-3,width:6,height:6));NSColor.white.setFill();b.fill();NSColor.systemBlue.setStroke();b.stroke()}
            }
        }
        if case .lasso = gesture,let page,points.count>1 {
            let p=NSBezierPath();p.move(to:viewPoint(points[0],on:page));for q in points.dropFirst(){p.line(to:viewPoint(q,on:page))};p.close()
            NSColor.systemBlue.withAlphaComponent(0.08).setFill();p.fill();NSColor.systemBlue.setStroke();p.setLineDash([4,3],count:2,phase:0);p.stroke()
        }
    }
    private func drawAnnotation(_ annotation:PDFAnnotation,on page:PDFPage,opacity:CGFloat) {
        guard let context=NSGraphicsContext.current?.cgContext else{return}
        let p0=viewPoint(.zero,on:page),px=viewPoint(CGPoint(x:1,y:0),on:page),py=viewPoint(CGPoint(x:0,y:1),on:page)
        context.saveGState();context.setAlpha(opacity)
        context.concatenate(CGAffineTransform(a:px.x-p0.x,b:px.y-p0.y,c:py.x-p0.x,d:py.y-p0.y,tx:p0.x,ty:p0.y))
        annotation.draw(with:.mediaBox,in:context);context.restoreGState()
    }
}

private final class ObjectTextView:NSTextView {
    var onFinish:((Bool)->Void)?
    override func keyDown(with event:NSEvent) {
        if event.keyCode == 53 {onFinish?(true)}
        else if event.keyCode == 36 && event.modifierFlags.contains(.command) {onFinish?(false)}
        else {super.keyDown(with:event)}
    }
}

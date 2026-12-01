import AppKit
import PDFKit
import SwiftUI

@MainActor
extension ViewerViewModel {
    var selectedObjects: [PDFObjectRef] {
        let _ = objectPreviewRevision
        if !objectSelection.isEmpty { return objectSelection.filter { ref in
            ref.page.document === session.document && ref.page.annotations.contains { $0 === ref.annotation }
        } }
        if let pair = selectedPair() { return [PDFObjectRef(page: pair.page, annotation: pair.ann)] }
        return []
    }
    var objectBounds: CGRect? { selectedObjects.map { ObjectGeometry.bounds($0.annotation) }.reduce(nil) { $0?.union($1) ?? $1 } }
    var objectLineWidth: Double { Double(selectedObjects.first?.annotation.border?.lineWidth ?? CGFloat(inkLineWidth)) }
    var objectOpacity: Double { Double(selectedObjects.first.map { ObjectSnapshot($0.annotation).opacity } ?? 1) }
    var objectFontSize: Double { Double(selectedObjects.first?.annotation.font?.pointSize ?? 14) }
    var objectFill: Color { Color(nsColor: selectedObjects.first?.annotation.interiorColor ?? .clear) }
    var objectFontName: String { selectedObjects.first?.annotation.font?.familyName ?? "Helvetica" }
    var canResizeObjects: Bool { !selectedObjects.isEmpty && selectedObjects.allSatisfy { ObjectGeometry.resizable($0.annotation) } }
    var erasing: Bool { if case .erase = interaction { true } else { false } }
    var lassoEnabled: Bool { if case .lasso = interaction { true } else { false } }
    var eraseWholeStroke: Bool { if case .erase(let whole) = interaction { whole } else { true } }

    func selectObjects(_ refs: [PDFObjectRef]) {
        commitObjectEdit()
        let valid = refs.filter { ref in
            ref.page.document === session.document && ObjectGeometry.supported(ref.annotation)
                && ref.page.annotations.contains { $0 === ref.annotation }
        }
        if let first = valid.first, let doc = session.document {
            let pageIndex = doc.index(for: first.page)
            if let index = first.page.annotations.firstIndex(where: { $0 === first.annotation }) {
                selectedAnnotation = SelectedAnnotation(id: index, pageIndex: pageIndex)
                currentPageIndex = pageIndex
                annotationColor = Color(nsColor: first.annotation.type == "FreeText" ? first.annotation.fontColor ?? first.annotation.color : first.annotation.color)
                showInspector = true
            }
        } else { selectedAnnotation = nil }
        objectSelection = valid
        objectPreviewRevision += 1
    }
    func selectObject(at point: CGPoint, page: PDFPage, extending: Bool = false, tolerance: CGFloat = 5) {
        let hit = page.annotations.reversed().first { ObjectGeometry.supported($0) && ObjectGeometry.hit($0, at: point, tolerance: tolerance) }
        var refs = extending ? selectedObjects.filter { $0.page === page } : []
        if let hit {
            if let index = refs.firstIndex(where: { $0.annotation === hit }) { refs.remove(at: index) }
            else { refs.append(PDFObjectRef(page: page, annotation: hit)) }
        }
        selectObjects(refs)
    }
    func lassoSelect(page: PDFPage, polygon: [CGPoint], extending: Bool) {
        var refs = extending ? selectedObjects.filter { $0.page === page } : []
        for annotation in page.annotations where ObjectGeometry.supported(annotation) && ObjectGeometry.selectedByLasso(annotation, polygon: polygon) {
            if !refs.contains(where: { $0.annotation === annotation }) { refs.append(PDFObjectRef(page: page, annotation: annotation)) }
        }
        selectObjects(refs)
    }
    func beginObjectEdit(pages: [PDFPage]? = nil, label: String = L("Sửa đối tượng")) {
        guard canEdit else { return }
        guard objectEditBefore == nil else { return }
        cancelAutosave()
        let pages = pages ?? selectedObjects.map(\.page)
        var unique: [PDFPage] = []
        for page in pages where !unique.contains(where: { $0 === page }) { unique.append(page) }
        guard !unique.isEmpty else { return }
        objectEditBefore = unique.map(ObjectPageSnapshot.init)
        objectEditLabel = label
        objectEditChanged = false
    }
    /// During a pointer gesture the overlay redraws the touched pages itself.
    /// Publishing a revision for every mouse event would rebuild the SwiftUI
    /// viewer and inspector per event; the commit at mouse-up publishes once.
    func touchObjectPreview() {
        objectEditChanged = true
        if !objectPointerGesture { objectPreviewRevision += 1 }
    }
    func commitObjectEdit() {
        propertyCommitTask?.cancel(); propertyCommitTask = nil
        guard let before = objectEditBefore else { return }
        restoreEraseOrder(before)
        objectEditBefore = nil
        let after = before.map { ObjectPageSnapshot($0.page) }
        if objectEditChanged && !zip(before, after).allSatisfy({ $0.same(as: $1) }) {
            pushUndo(.objectEdit(label: objectEditLabel, before: before, after: after))
            docChanged(pages: before.map(\.page))
        } else if isDirty { resumeAutosave() }
        objectEditChanged = false
        objectPreviewRevision += 1
    }
    func cancelObjectEdit() {
        propertyCommitTask?.cancel(); propertyCommitTask = nil
        eraseReplacements = []
        guard let before = objectEditBefore else { return }
        objectEditBefore = nil
        for snapshot in before { snapshot.apply() }
        objectEditChanged = false
        objectPreviewRevision += 1
        if isDirty { resumeAutosave() }
    }
    func finishRealtimeEditing() -> Bool {
        if let finishInlineEditing, !finishInlineEditing() { return false }
        if objectPointerGesture { return false }
        commitObjectEdit()
        return true
    }
    func changeSelectedStyle(color: NSColor? = nil, width: Double? = nil, opacity: Double? = nil,
                             fill: NSColor? = nil, fontSize: Double? = nil, fontName: String? = nil) {
        guard canEdit, !selectedObjects.isEmpty else { return }
        beginObjectEdit()
        objectSelection = selectedObjects.map { PDFObjectRef(page: $0.page, annotation: ObjectGeometry.editableText($0.annotation, on: $0.page)) }
        for ref in selectedObjects {
            let a = ref.annotation
            if let color { if a.type == "FreeText" { a.fontColor = color.withAlphaComponent(ObjectGeometry.opacity(a)) } else { a.color = color.withAlphaComponent(ObjectGeometry.opacity(a)) } }
            if let width, ["Ink", "Square", "Circle"].contains(a.type ?? "") {
                let b = a.border?.copy() as? PDFBorder ?? PDFBorder(); b.lineWidth = CGFloat(width); a.border = b
                if a.type == "Ink" { ObjectGeometry.setPagePaths(ObjectGeometry.pagePaths(a), on: a) }
            }
            if let opacity { ObjectGeometry.setOpacity(CGFloat(opacity), on: a) }
            if let fill, ["Square", "Circle"].contains(a.type ?? "") { a.interiorColor = fill.alphaComponent == 0 ? .clear : fill.withAlphaComponent(ObjectGeometry.opacity(a)) }
            if a.type == "FreeText", fontSize != nil || fontName != nil {
                a.font = NSFont(name: fontName ?? a.font?.fontName ?? "Helvetica", size: CGFloat(fontSize ?? Double(a.font?.pointSize ?? 14))) ?? .systemFont(ofSize: CGFloat(fontSize ?? 14))
            }
            ObjectGeometry.storeTextStyle(a)
        }
        touchObjectPreview()
    }
    func previewSelectedText(_ text: String, coalescing: Bool = true) {
        guard canEdit else { return }
        guard let ref = selectedObjects.first, ["FreeText", "Text"].contains(ref.annotation.type ?? ""), ref.annotation.contents != text else { return }
        beginObjectEdit(label: L("Sửa chữ"))
        ref.annotation.contents = text
        touchObjectPreview()
        if coalescing { deferPropertyCommit() }
    }
    func deferPropertyCommit() {
        propertyCommitTask?.cancel()
        propertyCommitTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, let self, !self.objectPointerGesture else { return }
            if let text = NSApp.keyWindow?.firstResponder as? NSTextView, text.hasMarkedText() { self.deferPropertyCommit(); return }
            self.commitObjectEdit()
        }
    }
    func previewTransform(from source: CGRect, to target: CGRect) {
        guard canEdit else { return }
        guard let before = objectEditBefore else { return }
        let selected = selectedObjects.map(\.annotation)
        for snapshot in before { for item in snapshot.items where selected.contains(where: { $0 === item.annotation }) { item.transform(from: source, to: target) } }
        touchObjectPreview()
    }
    func nudgeObjects(dx: CGFloat, dy: CGFloat) {
        guard canEdit else { return }
        guard let b = objectBounds, let page = selectedObjects.first?.page else { return }
        beginObjectEdit(label: L("Di chuyển đối tượng"))
        previewTransform(from: b, to: clampObjectRect(b.offsetBy(dx: dx, dy: dy), page: page))
        commitObjectEdit()
    }
    func clampObjectRect(_ rect: CGRect, page: PDFPage) -> CGRect {
        let p = page.bounds(for: .cropBox)
        let w = min(max(rect.width, 4), p.width), h = min(max(rect.height, 4), p.height)
        return CGRect(x: min(max(rect.minX, p.minX), p.maxX-w), y: min(max(rect.minY, p.minY), p.maxY-h), width:w, height:h)
    }
    func removeSelectedObjects() {
        guard canEdit else { return }
        let refs = selectedObjects; guard !refs.isEmpty else { return }
        beginObjectEdit(label: L("Xóa đối tượng"))
        for ref in refs { ref.page.removeAnnotation(ref.annotation) }
        touchObjectPreview(); commitObjectEdit(); selectedAnnotation = nil; objectSelection = []
    }
    func eraseInk(page: PDFPage, at point: CGPoint, radius: CGFloat, whole: Bool) {
        guard canEdit else { return }
        beginObjectEdit(pages: [page], label: whole ? L("Tẩy nét") : L("Tẩy đoạn nét"))
        for annotation in page.annotations where annotation.type == "Ink" && ObjectGeometry.hit(annotation, at: point, tolerance: radius) {
            if whole { page.removeAnnotation(annotation) } else {
                let oldPaths = ObjectGeometry.pagePaths(annotation)
                let paths = ObjectGeometry.erase(oldPaths, at: point, radius: radius + (annotation.border?.lineWidth ?? 1)/2)
                guard paths.map(ObjectGeometry.polylines) != oldPaths.map(ObjectGeometry.polylines) else { continue }
                let pieces = paths.map { path -> PDFAnnotation in
                    let piece = PDFAnnotation(bounds: .zero, forType: .ink, withProperties: nil)
                    piece.color = annotation.color; piece.border = annotation.border?.copy() as? PDFBorder
                    piece.contents = annotation.contents; piece.userName = annotation.userName
                    ObjectGeometry.setOpacity(ObjectGeometry.opacity(annotation), on: piece)
                    ObjectGeometry.setPagePaths([path], on: piece)
                    return piece
                }
                // Re-adding every annotation above the stroke per eraser sample
                // costs O(page) PDFKit calls. Fragments go on top while erasing;
                // commit puts them back at the original stroke's depth.
                page.removeAnnotation(annotation)
                for piece in pieces { page.addAnnotation(piece) }
                eraseReplacements.append((annotation, pieces))
            }
            touchObjectPreview()
        }
    }
    /// Order = snapshot order with each erased stroke replaced by its
    /// fragments (recursively); anything else new stays on top in its order.
    private func restoreEraseOrder(_ before: [ObjectPageSnapshot]) {
        guard !eraseReplacements.isEmpty else { return }
        defer { eraseReplacements = [] }
        for snapshot in before {
            let page = snapshot.page, current = page.annotations
            let present = Set(current.map(ObjectIdentifier.init))
            func expand(_ annotation: PDFAnnotation, depth: Int = 0) -> [PDFAnnotation] {
                if depth < 64, let entry = eraseReplacements.first(where: { $0.original === annotation }) {
                    return entry.pieces.flatMap { expand($0, depth: depth + 1) }
                }
                return present.contains(ObjectIdentifier(annotation)) ? [annotation] : []
            }
            var ordered: [PDFAnnotation] = [], placed = Set<ObjectIdentifier>()
            for annotation in snapshot.items.map(\.annotation).flatMap({ expand($0) }) where placed.insert(ObjectIdentifier(annotation)).inserted { ordered.append(annotation) }
            for annotation in current where placed.insert(ObjectIdentifier(annotation)).inserted { ordered.append(annotation) }
            guard ordered.count == current.count, zip(ordered, current).contains(where: { $0 !== $1 }) else { continue }
            for annotation in current { page.removeAnnotation(annotation) }
            for annotation in ordered { page.addAnnotation(annotation) }
        }
    }
    func makePlacedObject(tool: AnnotationTool, page: PDFPage, rect: CGRect) -> PDFAnnotation? {
        let a: PDFAnnotation
        switch tool {
        case .rectangle, .ellipse:
            a = PDFAnnotation(bounds: rect, forType: tool == .rectangle ? .square : .circle, withProperties: nil)
            a.color = NSColor(annotationColor); a.interiorColor = .clear
            let border=PDFBorder();border.lineWidth=2;a.border=border
        case .text:
            a=LiveFreeTextAnnotation(bounds:rect,forType:.freeText,withProperties:nil);ObjectGeometry.setOpacity(1,on:a);a.font = .systemFont(ofSize:14);a.fontColor=NSColor(annotationColor);a.color = .clear;a.contents=annotationText
        case .note:
            a=PDFAnnotation(bounds:CGRect(x:rect.midX-10,y:rect.midY-10,width:20,height:20),forType:.text,withProperties:nil);a.color=NSColor(annotationColor);a.contents=annotationText
        case .image:
            guard let data = pendingImageData else { return nil }; a = EditableImageService.make(data: data, bounds: rect)
        case .signature:
            guard let id=pendingSignatureID, let signature=signatures.items.first(where:{$0.id==id}), let doc=session.document else{return nil}
            // Service expects a page in the session; detach the temporary annotation for preview.
            guard let stamped=AnnotationService.stampSignature(in:session,pageIndex:doc.index(for:page),signature:signature,rect:rect,color:NSColor(inkColor)) else{return nil}
            page.removeAnnotation(stamped);a=stamped
        default:return nil
        }
        if a.type == "FreeText" { let border=PDFBorder();border.lineWidth=0;a.border=border }
        if a.type != "FreeText", !LiveImageAnnotation.isImage(a) { ObjectGeometry.setOpacity(a.color.alphaComponent,on:a) }
        ObjectGeometry.storeTextStyle(a)
        return a
    }
    func finishPlacedObject(_ annotation: PDFAnnotation, page: PDFPage) {
        guard canEdit else { return }
        touchObjectPreview();commitObjectEdit()
        if !keepObjectTool { interaction = .select; pendingSignatureID = nil }
        selectObjects([PDFObjectRef(page:page,annotation:annotation)])
    }
}

@MainActor
extension ObjectPageSnapshot {
    func same(as other: ObjectPageSnapshot) -> Bool {
        guard items.count == other.items.count else { return false }
        return zip(items, other.items).allSatisfy { $0.matches($1) }
    }
}

@MainActor
extension ObjectSnapshot {
    func matches(_ b: ObjectSnapshot) -> Bool {
        let a = self
        return a.annotation === b.annotation && a.bounds == b.bounds && a.color == b.color && a.fontColor == b.fontColor && a.fill == b.fill && a.contents == b.contents && a.width == b.width && a.opacity == b.opacity && a.font == b.font && a.alignment == b.alignment && ObjectGeometry.samePaths(a.paths, b.paths) && a.imageData == b.imageData && a.imageAngle == b.imageAngle && a.textRotation == b.textRotation && a.fieldConfig == b.fieldConfig && a.fieldValue == b.fieldValue && a.fieldState == b.fieldState
    }
}

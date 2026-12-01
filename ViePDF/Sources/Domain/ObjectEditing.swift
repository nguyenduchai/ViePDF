import AppKit
import PDFKit
import CoreText

/// PDFKit's FreeText font color stores RGB only. Global alpha here also becomes
/// a standard PDF appearance stream, so other readers display the same opacity.
final class LiveFreeTextAnnotation: PDFAnnotation {
    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        let opacity = (value(forAnnotationKey: .init(rawValue: "/MoPDFOpacity")) as? NSNumber)?.doubleValue ?? 1
        context.saveGState()
        context.setAlpha(CGFloat(opacity))
        if let rotation = value(forAnnotationKey: .init(rawValue: "/MoPDFTextRotation")) as? NSNumber, rotation.intValue % 360 != 0 {
            context.clip(to: bounds)
            context.translateBy(x: bounds.midX, y: bounds.midY)
            context.rotate(by: CGFloat(rotation.intValue) * .pi / 180)
            let swapped = rotation.intValue % 180 != 0
            let size = swapped ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
            let paragraph = NSMutableParagraphStyle(); paragraph.alignment = alignment
            let text = NSAttributedString(string: contents ?? "", attributes: [.font: font ?? NSFont.systemFont(ofSize: 10), .foregroundColor: fontColor ?? NSColor.black, .paragraphStyle: paragraph])
            context.textMatrix = .identity
            let path = CGPath(rect: CGRect(x: -size.width/2, y: -size.height/2, width: size.width, height: size.height), transform: nil)
            let frame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(text), CFRange(location: 0, length: 0), path, nil)
            CTFrameDraw(frame, context)
        } else { super.draw(with: box, in: context) }
        context.restoreGState()
    }
}

/// References survive reordering and removal; annotation indices are only used at the UI boundary.
@MainActor
struct PDFObjectRef {
    let page: PDFPage
    let annotation: PDFAnnotation
}

@MainActor
struct ObjectSnapshot {
    let annotation: PDFAnnotation
    let bounds: CGRect
    let color: NSColor
    let fontColor: NSColor?
    let fill: NSColor?
    let font: NSFont?
    let contents: String?
    let border: PDFBorder?
    let width: CGFloat
    let paths: [NSBezierPath]
    let opacity: CGFloat
    let alignment: NSTextAlignment
    let imageData: Data?
    let textRotation: Int?
    let imageAngle: Int
    let fieldConfig: EditableFieldConfig?
    let fieldValue: String?
    let fieldState: PDFWidgetCellState

    init(_ annotation: PDFAnnotation) {
        self.annotation = annotation
        bounds = annotation.bounds; color = annotation.color; fontColor = annotation.fontColor
        fill = annotation.interiorColor; font = annotation.font; contents = annotation.contents
        border = annotation.border?.copy() as? PDFBorder
        width = annotation.border?.lineWidth ?? 1
        paths = (annotation.paths ?? []).map { $0.copy() as! NSBezierPath }
        opacity = ObjectGeometry.opacity(annotation)
        alignment = annotation.alignment
        imageData = (annotation as? LiveImageAnnotation)?.imageData
        textRotation = (annotation.value(forAnnotationKey: .init(rawValue: "/MoPDFTextRotation")) as? NSNumber)?.intValue
        imageAngle = (annotation as? LiveImageAnnotation)?.angle ?? 0
        fieldConfig = EditableFormService.isField(annotation) ? EditableFormService.config(annotation) : nil
        fieldValue = annotation.widgetStringValue; fieldState = annotation.buttonWidgetState
    }
    func apply(to target: PDFAnnotation? = nil) {
        let annotation = target ?? self.annotation
        // Do not regenerate untouched appearances on the same page. PDFKit can
        // expose fallback text style for an older PDF with only an AP stream.
        let cloning = target != nil
        if let textRotation { annotation.setValue(textRotation, forAnnotationKey: .init(rawValue: "/MoPDFTextRotation")) }
        if let image = annotation as? LiveImageAnnotation, let imageData {
            if image.imageData != imageData { image.imageData = imageData }; image.angle = imageAngle
        }
        if let fieldConfig {
            EditableFormService.apply(fieldConfig, to: annotation)
            if fieldConfig.kind == .radio || fieldConfig.kind == .checkbox { annotation.buttonWidgetState = fieldState }
            else { annotation.widgetStringValue = fieldValue }
        }
        if cloning || annotation.bounds != bounds { annotation.bounds = bounds }
        if cloning || annotation.alignment != alignment { annotation.alignment = alignment }
        if cloning || annotation.color != color {
            annotation.color = cloning && annotation.type == "FreeText" && color.usingColorSpace(.deviceRGB) == nil ? .clear : color
        }
        if cloning || annotation.fontColor != fontColor { annotation.fontColor = fontColor }
        if cloning || annotation.interiorColor != fill { annotation.interiorColor = fill }
        if cloning || annotation.font != font { annotation.font = font }
        if cloning || annotation.contents != contents { annotation.contents = contents }
        let current = annotation.border
        if cloning || (current?.borderKeyValues as NSDictionary?) != (border?.borderKeyValues as NSDictionary?) {
            annotation.border = border?.copy() as? PDFBorder
            if cloning && annotation.type == "FreeText" && color.usingColorSpace(.deviceRGB) == nil {
                let clearBorder = PDFBorder(); clearBorder.lineWidth = 0; annotation.border = clearBorder
            }
        }
        if annotation is LiveFreeTextAnnotation { ObjectGeometry.storeTextStyle(annotation) }
        if ObjectGeometry.supported(annotation), annotation.type != "FreeText" || annotation is LiveFreeTextAnnotation {
            annotation.setValue(opacity, forAnnotationKey: .init(rawValue: "/MoPDFOpacity"))
        }
        if annotation.type == "Ink" {
            for path in annotation.paths ?? [] { annotation.remove(path) }
            for path in paths { annotation.add(path.copy() as! NSBezierPath) }
        }
    }
    var pagePaths: [NSBezierPath] {
        paths.map { path in
            let copy = path.copy() as! NSBezierPath
            copy.transform(using: AffineTransform(translationByX: bounds.minX, byY: bounds.minY))
            return copy
        }
    }
    func transform(from source: CGRect, to target: CGRect) {
        let sx = target.width / max(source.width, 0.01), sy = target.height / max(source.height, 0.01)
        let transform = AffineTransform(m11: sx, m12: 0, m21: 0, m22: sy,
                                        tX: target.minX - source.minX * sx, tY: target.minY - source.minY * sy)
        if annotation.type == "Ink" {
            let transformed = pagePaths.map { p in p.transform(using: transform); return p }
            ObjectGeometry.setPagePaths(transformed, on: annotation)
        } else {
            annotation.bounds = CGRect(x: target.minX + (bounds.minX - source.minX) * sx,
                                       y: target.minY + (bounds.minY - source.minY) * sy,
                                       width: bounds.width * sx, height: bounds.height * sy)
        }
    }
}

@MainActor
struct ObjectPageSnapshot {
    let page: PDFPage
    let items: [ObjectSnapshot]
    init(_ page: PDFPage) { self.page = page; items = page.annotations.map(ObjectSnapshot.init) }
    func apply() {
        // Same objects in the same order: restore only the objects that
        // differ, instead of removing and re-adding every annotation.
        let current = page.annotations
        if current.count == items.count, zip(current, items).allSatisfy({ $0 === $1.annotation }) {
            for item in items where !item.matches(ObjectSnapshot(item.annotation)) { item.apply() }
            for item in items where item.fieldConfig?.kind == .radio && item.fieldState == .onState { item.annotation.buttonWidgetState = .onState }
            return
        }
        for annotation in page.annotations { page.removeAnnotation(annotation) }
        for item in items { item.apply(); page.addAnnotation(item.annotation) }
        for item in items where item.fieldConfig?.kind == .radio && item.fieldState == .onState { item.annotation.buttonWidgetState = .onState }
    }
}

@MainActor
enum ObjectGeometry {
    static func opacity(_ annotation: PDFAnnotation) -> CGFloat {
        if let value = annotation.value(forAnnotationKey: .init(rawValue: "/MoPDFOpacity")) as? NSNumber { return CGFloat(value.doubleValue) }
        if let value = annotation.annotationKeyValues["/CA"] as? NSNumber { return CGFloat(value.doubleValue) }
        return annotation.type == "FreeText" ? annotation.fontColor?.alphaComponent ?? 1 : annotation.color.alphaComponent
    }
    static func setOpacity(_ opacity: CGFloat, on annotation: PDFAnnotation) {
        annotation.setValue(opacity, forAnnotationKey: .init(rawValue: "/MoPDFOpacity"))
        if annotation.type == "FreeText" { annotation.fontColor = (annotation.fontColor ?? .black).withAlphaComponent(1) }
        else { annotation.color = annotation.color.withAlphaComponent(opacity) }
        if let fill=annotation.interiorColor,fill.alphaComponent>0 {annotation.interiorColor=fill.withAlphaComponent(opacity)}
    }
    static func storeTextStyle(_ annotation: PDFAnnotation) {
        guard annotation.type == "FreeText", let font = annotation.font else { return }
        annotation.setValue(font.fontName, forAnnotationKey: .init(rawValue: "/MoPDFFontName"))
        annotation.setValue(font.pointSize, forAnnotationKey: .init(rawValue: "/MoPDFFontSize"))
        if let background = annotation.color.usingColorSpace(.deviceRGB) {
            annotation.setValue([background.redComponent, background.greenComponent, background.blueComponent, background.alphaComponent], forAnnotationKey: .init(rawValue: "/MoPDFTextBackground"))
        }
        if let color = annotation.fontColor?.usingColorSpace(.deviceRGB) {
            annotation.setValue([color.redComponent, color.greenComponent, color.blueComponent], forAnnotationKey: .init(rawValue: "/MoPDFTextColor"))
        }
    }
    static func editableText(_ annotation: PDFAnnotation, on page: PDFPage) -> PDFAnnotation {
        guard annotation.type == "FreeText", !(annotation is LiveFreeTextAnnotation) else { return annotation }
        let replacement = LiveFreeTextAnnotation(bounds: annotation.bounds, forType: .freeText, withProperties: nil)
        ObjectSnapshot(annotation).apply(to: replacement)
        // An absent /C means transparent FreeText background. PDFKit may return
        // its default yellow annotation color instead after reading the file.
        if annotation.value(forAnnotationKey: .color) == nil { replacement.color = .clear }
        storeTextStyle(replacement)
        replacement.userName = annotation.userName
        replacement.shouldDisplay = annotation.shouldDisplay
        replacement.shouldPrint = annotation.shouldPrint
        let order = page.annotations.map { $0 === annotation ? replacement : $0 }
        for current in page.annotations { page.removeAnnotation(current) }
        for current in order { page.addAnnotation(current) }
        return replacement
    }
    static func restoreStoredStyle(on page: PDFPage) {
        EditableImageService.restore(on: page)
        EditableFormService.restore(on: page)
        for original in page.annotations where supported(original) {
            guard original.value(forAnnotationKey: .init(rawValue: "/MoPDFOpacity")) != nil else { continue }
            // PDFKit can expose the fallback font when reopening an appearance
            // stream. Restore our editable style before cloning or regenerating it.
            if original.type == "FreeText" {
                if let background = original.value(forAnnotationKey: .init(rawValue: "/MoPDFTextBackground")) as? [NSNumber], background.count == 4 {
                    original.color = NSColor(deviceRed: CGFloat(background[0].doubleValue), green: CGFloat(background[1].doubleValue), blue: CGFloat(background[2].doubleValue), alpha: CGFloat(background[3].doubleValue))
                } else if original.value(forAnnotationKey: .color) == nil { original.color = .clear }
                if let name = original.value(forAnnotationKey: .init(rawValue: "/MoPDFFontName")) as? String,
                   let size = original.value(forAnnotationKey: .init(rawValue: "/MoPDFFontSize")) as? NSNumber {
                    original.font = NSFont(name: name, size: CGFloat(size.doubleValue)) ?? .systemFont(ofSize: CGFloat(size.doubleValue))
                }
                if let components = original.value(forAnnotationKey: .init(rawValue: "/MoPDFTextColor")) as? [NSNumber], components.count == 3 {
                    original.fontColor = NSColor(deviceRed: CGFloat(components[0].doubleValue), green: CGFloat(components[1].doubleValue), blue: CGFloat(components[2].doubleValue), alpha: 1)
                }
            }
            let annotation = editableText(original, on: page)
            setOpacity(opacity(annotation), on: annotation)
        }
    }
    static func supported(_ annotation: PDFAnnotation) -> Bool {
        LiveImageAnnotation.isImage(annotation) || EditableFormService.isField(annotation) || ["Ink", "FreeText", "Text", "Square", "Circle", "Highlight", "Underline", "StrikeOut"].contains(annotation.type ?? "")
    }
    static func resizable(_ annotation: PDFAnnotation) -> Bool {
        LiveImageAnnotation.isImage(annotation) || EditableFormService.isField(annotation) || ["Ink", "FreeText", "Square", "Circle"].contains(annotation.type ?? "")
    }
    /// Ink paths in page coordinates. Copies only the paths, not a full
    /// object snapshot (border, field and image state).
    static func pagePaths(_ annotation: PDFAnnotation) -> [NSBezierPath] {
        let origin = annotation.bounds.origin
        return (annotation.paths ?? []).map { path in
            let copy = path.copy() as! NSBezierPath
            copy.transform(using: AffineTransform(translationByX: origin.x, byY: origin.y))
            return copy
        }
    }
    /// Union of the path control points in page coordinates, without copying
    /// paths. Curves lie inside their control points, so this always contains
    /// the drawn stroke centre line.
    static func inkControlBounds(_ annotation: PDFAnnotation) -> CGRect? {
        guard let paths = annotation.paths, let first = paths.first else { return nil }
        let local = paths.dropFirst().reduce(first.controlPointBounds) { $0.union($1.controlPointBounds) }
        return local.offsetBy(dx: annotation.bounds.minX, dy: annotation.bounds.minY)
    }
    static func bounds(_ annotation: PDFAnnotation) -> CGRect {
        if annotation.type == "Ink", let paths = annotation.paths, let first = paths.first {
            let b = paths.dropFirst().reduce(first.bounds) { $0.union($1.bounds) }
                .offsetBy(dx: annotation.bounds.minX, dy: annotation.bounds.minY)
            return b.insetBy(dx: -max(2, annotation.border?.lineWidth ?? 1), dy: -max(2, annotation.border?.lineWidth ?? 1))
        }
        return annotation.bounds
    }
    /// Freehand stroke clean-up: two Chaikin corner-cutting passes (smooth
    /// curve, endpoints kept), then Ramer–Douglas–Peucker with `epsilon`
    /// page points. The result stays a polyline, as PDF /InkList requires.
    static func smoothStroke(_ points: [CGPoint], epsilon: CGFloat = 0.3) -> [CGPoint] {
        guard points.count >= 3 else { return points }
        var current = points
        for _ in 0..<2 {
            var next = [current[0]]
            for (a, b) in zip(current, current.dropFirst()) {
                next.append(CGPoint(x: a.x * 0.75 + b.x * 0.25, y: a.y * 0.75 + b.y * 0.25))
                next.append(CGPoint(x: a.x * 0.25 + b.x * 0.75, y: a.y * 0.25 + b.y * 0.75))
            }
            next.append(current[current.count - 1]); current = next
        }
        func simplify(_ range: ArraySlice<CGPoint>) -> [CGPoint] {
            guard range.count > 2, let first = range.first, let last = range.last else { return Array(range) }
            var worst = 0 as CGFloat, index = range.startIndex
            for i in range.indices.dropFirst().dropLast() {
                let d = distance(range[i], to: first, last)
                if d > worst { worst = d; index = i }
            }
            guard worst > epsilon else { return [first, last] }
            return simplify(range[range.startIndex...index]).dropLast() + simplify(range[index..<range.endIndex])
        }
        return simplify(current[...])
    }
    /// Element-by-element equality first; only differing paths are flattened.
    static func samePaths(_ a: [NSBezierPath], _ b: [NSBezierPath]) -> Bool {
        guard a.count == b.count else { return false }
        let left = UnsafeMutablePointer<NSPoint>.allocate(capacity: 3), right = UnsafeMutablePointer<NSPoint>.allocate(capacity: 3)
        defer { left.deallocate(); right.deallocate() }
        func identical(_ p: NSBezierPath, _ q: NSBezierPath) -> Bool {
            guard p.elementCount == q.elementCount else { return false }
            for index in 0..<p.elementCount {
                let kind = p.element(at: index, associatedPoints: left)
                guard kind == q.element(at: index, associatedPoints: right) else { return false }
                let count = kind == .cubicCurveTo ? 3 : kind == .quadraticCurveTo ? 2 : kind == .closePath ? 0 : 1
                for point in 0..<count where left[point] != right[point] { return false }
            }
            return true
        }
        return zip(a, b).allSatisfy { identical($0, $1) || polylines($0) == polylines($1) }
    }
    static func setPagePaths(_ paths: [NSBezierPath], on annotation: PDFAnnotation) {
        guard let first = paths.first else { return }
        let pad = max(2, (annotation.border?.lineWidth ?? 1) * 2)
        annotation.bounds = paths.dropFirst().reduce(first.bounds) { $0.union($1.bounds) }.insetBy(dx: -pad, dy: -pad)
        for path in annotation.paths ?? [] { annotation.remove(path) }
        for path in paths {
            let local = path.copy() as! NSBezierPath
            local.transform(using: AffineTransform(translationByX: -annotation.bounds.minX, byY: -annotation.bounds.minY))
            annotation.add(local)
        }
    }
    /// Flatten curves as segments for hit tests, lasso and vector erasing.
    static func polylines(_ path: NSBezierPath) -> [[CGPoint]] {
        let flat = path.flattened
        var result: [[CGPoint]] = []; var current: [CGPoint] = []
        let points = UnsafeMutablePointer<NSPoint>.allocate(capacity: 3)
        defer { points.deallocate() }
        for index in 0..<flat.elementCount {
            switch flat.element(at: index, associatedPoints: points) {
            case .moveTo:
                if !current.isEmpty { result.append(current) }; current = [points[0]]
            case .lineTo: current.append(points[0])
            case .closePath: if let first = current.first { current.append(first) }
            default: break
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
    static func distance(_ p: CGPoint, to a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x-a.x, dy = b.y-a.y
        let t = min(1, max(0, ((p.x-a.x)*dx + (p.y-a.y)*dy) / max(dx*dx+dy*dy, 0.000001)))
        return hypot(p.x-a.x-t*dx, p.y-a.y-t*dy)
    }
    static func hit(_ annotation: PDFAnnotation, at point: CGPoint, tolerance: CGFloat) -> Bool {
        guard annotation.type == "Ink" else { return annotation.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) }
        let radius = tolerance + (annotation.border?.lineWidth ?? 1)/2
        // Most strokes on a crowded page are far away: reject by bounds first.
        guard let reach = inkControlBounds(annotation), reach.insetBy(dx: -radius, dy: -radius).contains(point) else { return false }
        return pagePaths(annotation).contains { path in polylines(path).contains { points in
            if points.count == 1 { return hypot(points[0].x-point.x, points[0].y-point.y) <= radius }
            return zip(points, points.dropFirst()).contains { distance(point, to: $0, $1) <= radius }
        }}
    }
    static func inside(_ p: CGPoint, polygon: [CGPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false; var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x { inside.toggle() }
            j = i
        }
        return inside
    }
    static func selectedByLasso(_ annotation: PDFAnnotation, polygon: [CGPoint]) -> Bool {
        guard polygon.count >= 3, let first = polygon.first else { return false }
        let hull = polygon.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
        let reach = annotation.type == "Ink" ? inkControlBounds(annotation) : annotation.bounds
        guard let reach, reach.insetBy(dx: -1, dy: -1).intersects(hull.insetBy(dx: -1, dy: -1)) else { return false }
        let paths = annotation.type == "Ink" ? pagePaths(annotation) : [NSBezierPath(rect: annotation.bounds)]
        // Sample segments, including long straight lines crossing a small lasso.
        return paths.contains { path in polylines(path).contains { points in
            if points.contains(where: { inside($0, polygon: polygon) }) { return true }
            return zip(points, points.dropFirst()).contains { a, b in
                let steps = max(1, Int(hypot(b.x-a.x, b.y-a.y)/3))
                return (0...steps).contains { i in inside(CGPoint(x: a.x+(b.x-a.x)*CGFloat(i)/CGFloat(steps), y:a.y+(b.y-a.y)*CGFloat(i)/CGFloat(steps)), polygon: polygon) }
            }
        }}
    }
    /// Split at the circular eraser boundary analytically (no resolution-dependent gaps).
    static func erase(_ paths: [NSBezierPath], at center: CGPoint, radius: CGFloat) -> [NSBezierPath] {
        var output: [NSBezierPath] = []
        for line in paths.flatMap({ polylines($0) }) {
            var run: [CGPoint] = []
            func flush() { if run.count >= 2 { let p=NSBezierPath(); p.move(to:run[0]); for q in run.dropFirst(){p.line(to:q)}; output.append(p) }; run=[] }
            for (a,b) in zip(line, line.dropFirst()) {
                let dx=b.x-a.x, dy=b.y-a.y, fx=a.x-center.x, fy=a.y-center.y
                let aa=dx*dx+dy*dy, bb=2*(fx*dx+fy*dy), cc=fx*fx+fy*fy-radius*radius
                var cuts:[CGFloat]=[0,1]; let disc=bb*bb-4*aa*cc
                if aa>0.000001 && disc>=0 { let s=sqrt(disc); for t in [(-bb-s)/(2*aa),(-bb+s)/(2*aa)] where t>0 && t<1 {cuts.append(t)} }
                cuts.sort()
                for (t0,t1) in zip(cuts,cuts.dropFirst()) {
                    let mid=(t0+t1)/2, m=CGPoint(x:a.x+mid*dx,y:a.y+mid*dy)
                    if hypot(m.x-center.x,m.y-center.y)<radius {flush()} else {
                        let p=CGPoint(x:a.x+t0*dx,y:a.y+t0*dy),q=CGPoint(x:a.x+t1*dx,y:a.y+t1*dy)
                        if let last=run.last, hypot(last.x-p.x,last.y-p.y)>0.001 {flush()}
                        if run.isEmpty {run.append(p)};run.append(q)
                    }
                }
            }
            flush()
        }
        return output
    }
}

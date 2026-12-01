import AppKit
import CoreImage
import Foundation
import PDFKit

/// Cắt phối cảnh: nắn 4 góc bất kỳ thành trang chữ nhật (dùng `CIPerspectiveCorrection`,
/// không cần OpenCV). Trang kết quả là ảnh render — chữ gốc mất (giống đốt), undo được.
@MainActor
enum CropService {
    static func defaultQuad(page:PDFPage,inset:CGFloat=0.12) -> [NSPoint] {
        let transform=page.transform(for:.cropBox)
        let bounds=page.bounds(for:.cropBox).applying(transform)
        return defaultQuad(pageBounds:bounds,inset:inset).map { $0.applying(transform.inverted()) }
    }
    /// Khung mặc định theo bounds trang (tọa độ trang, gốc dưới-trái).
    /// Thứ tự: trên-trái, trên-phải, dưới-phải, dưới-trái.
    static func defaultQuad(pageBounds: CGRect, inset: CGFloat = 0.12) -> [NSPoint] {
        let mx = pageBounds.width * inset
        let my = pageBounds.height * inset
        return [
            NSPoint(x: pageBounds.minX + mx, y: pageBounds.maxY - my),
            NSPoint(x: pageBounds.maxX - mx, y: pageBounds.maxY - my),
            NSPoint(x: pageBounds.maxX - mx, y: pageBounds.minY + my),
            NSPoint(x: pageBounds.minX + mx, y: pageBounds.minY + my),
        ]
    }

    /// Nắn khung quad thành trang mới. `scale`: độ phân giải render (2.5 ≈ 180dpi).
    static func cropPage(_ page: PDFPage, quad: [NSPoint], scale: CGFloat = 2.5) -> PDFPage? {
        guard quad.count == 4, scale.isFinite, scale > 0,
              quad.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        // Only a convex, non-degenerate quadrilateral can be rectified safely.
        let crosses = (0..<4).map { i -> CGFloat in
            let a=quad[i], b=quad[(i+1)%4], c=quad[(i+2)%4]
            return (b.x-a.x)*(c.y-b.y)-(b.y-a.y)*(c.x-b.x)
        }
        guard crosses.allSatisfy({ $0 > 1 }) || crosses.allSatisfy({ $0 < -1 }) else { return nil }
        let bounds = page.bounds(for: .cropBox)
        guard bounds.width > 10, bounds.height > 10 else { return nil }
        // Render trang ở độ phân giải cao.
        let rotated = page.rotation % 180 != 0
        let size = NSSize(width: (rotated ? bounds.height : bounds.width) * scale,
                          height: (rotated ? bounds.width : bounds.height) * scale)
        let rendered = page.thumbnail(of: size, for: .cropBox)
        guard let tiff = rendered.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let cg = rep.cgImage
        else { return nil }
        let ci = CIImage(cgImage: cg)
        // PDF page points include cropBox origin and may be rotated. PDFKit's
        // transform maps them into the same local space as the rendered image.
        let transform = page.transform(for: .cropBox)
        let renderedBounds = bounds.applying(transform)
        func px(_ p: NSPoint) -> CIVector {
            let point = p.applying(transform)
            return CIVector(x: (point.x-renderedBounds.minX) * CGFloat(cg.width)/renderedBounds.width,
                            y: (point.y-renderedBounds.minY) * CGFloat(cg.height)/renderedBounds.height)
        }
        guard let filter = CIFilter(name: "CIPerspectiveCorrection") else { return nil }
        filter.setValue(ci, forKey: kCIInputImageKey)
        filter.setValue(px(quad[0]), forKey: "inputTopLeft")
        filter.setValue(px(quad[1]), forKey: "inputTopRight")
        filter.setValue(px(quad[2]), forKey: "inputBottomRight")
        filter.setValue(px(quad[3]), forKey: "inputBottomLeft")
        guard let out = filter.outputImage else { return nil }
        let ctx = CIContext(options: nil)
        let rect = out.extent.integral
        guard let outCG = ctx.createCGImage(out, from: rect) else { return nil }
        let result = NSImage(cgImage: outCG, size: NSSize(width: rect.width, height: rect.height))
        return PDFPage(image: result)
    }
}

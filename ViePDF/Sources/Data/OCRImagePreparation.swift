import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers

struct OCRPreprocessingOptions:Equatable,Sendable {
    var deskew=false
    var denoise=false
    var enabled:Bool { deskew || denoise }
}
struct PreparedOCRImage:Sendable {
    let data:Data
    let originalSize:CGSize
    let preparedSize:CGSize
    let transform:CGAffineTransform
    let angle:Double
    func originalBounds(_ box:CGRect)->CGRect {
        let pixels=CGRect(x:box.minX*preparedSize.width,y:box.minY*preparedSize.height,width:box.width*preparedSize.width,height:box.height*preparedSize.height)
        let mapped=pixels.applying(transform.inverted())
        return CGRect(x:mapped.minX/originalSize.width,y:mapped.minY/originalSize.height,width:mapped.width/originalSize.width,height:mapped.height/originalSize.height).intersection(CGRect(x:0,y:0,width:1,height:1))
    }
}
enum OCRImagePreparation {
    /// Creating a CIContext per page is expensive; one context is thread-safe.
    static let sharedContext = CIContext(options:[.useSoftwareRenderer:false])
    static func prepare(_ data:Data,options:OCRPreprocessingOptions) async throws -> PreparedOCRImage {
        let task=Task.detached(priority:.userInitiated) { try process(data,options:options) }
        return try await withTaskCancellationHandler(operation: { try await task.value },onCancel: { task.cancel() })
    }
    static func process(_ data:Data,options:OCRPreprocessingOptions) throws -> PreparedOCRImage {
        try Task.checkCancellation()
        guard let source=CGImageSourceCreateWithData(data as CFData,nil),let cg=CGImageSourceCreateImageAtIndex(source,0,nil),cg.width>0,cg.height>0,cg.width*cg.height<=20_000_000 else { throw ProPDFError(L("Ảnh OCR không hợp lệ hoặc vượt 20 triệu pixel.")) }
        let size=CGSize(width:cg.width,height:cg.height)
        guard options.enabled else { return PreparedOCRImage(data:data,originalSize:size,preparedSize:size,transform:.identity,angle:0) }
        var image=CIImage(cgImage:cg),transform=CGAffineTransform.identity,angle=0.0
        if options.deskew { angle=try skewAngle(cg) }
        if abs(angle)>0.1 {
            let radians=angle * .pi/180, sine=sin(radians), cosine=cos(radians), cx=size.width/2, cy=size.height/2
            let rotation=CGAffineTransform(a:cosine,b:sine,c:-sine,d:cosine,tx:cx-cosine*cx+sine*cy,ty:cy-sine*cx-cosine*cy)
            let rotated=image.transformed(by:rotation),extent=rotated.extent.integral
            transform=rotation.concatenating(CGAffineTransform(translationX:-extent.minX,y:-extent.minY))
            let white=CIImage(color:CIColor(red:1,green:1,blue:1)).cropped(to:extent)
            image=rotated.composited(over:white).transformed(by:CGAffineTransform(translationX:-extent.minX,y:-extent.minY))
        }
        if options.denoise { image=image.applyingFilter("CINoiseReduction",parameters:["inputNoiseLevel":0.025,"inputSharpness":0.4]) }
        let context=sharedContext,extent=image.extent.integral
        guard let output=context.createCGImage(image,from:extent) else { throw ProPDFError(L("Không xử lý được ảnh OCR.")) }
        let bytes=NSMutableData();guard let writer=CGImageDestinationCreateWithData(bytes,UTType.png.identifier as CFString,1,nil) else { throw ProPDFError(L("Không ghi được ảnh OCR.")) }
        CGImageDestinationAddImage(writer,output,nil);guard CGImageDestinationFinalize(writer) else { throw ProPDFError(L("Không hoàn tất được ảnh OCR.")) }
        try Task.checkCancellation()
        return PreparedOCRImage(data:bytes as Data,originalSize:size,preparedSize:CGSize(width:output.width,height:output.height),transform:transform,angle:angle)
    }
    private static func skewAngle(_ image:CGImage) throws -> Double {
        let factor=480.0/Double(max(image.width,image.height)),width=max(1,Int(Double(image.width)*factor)),height=max(1,Int(Double(image.height)*factor))
        var gray=[UInt8](repeating:255,count:width*height)
        guard let context=CGContext(data:&gray,width:width,height:height,bitsPerComponent:8,bytesPerRow:width,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else { return 0 }
        context.setFillColor(gray:1,alpha:1);context.fill(CGRect(x:0,y:0,width:width,height:height));context.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
        var ink:[(Double,Double)]=[]
        for y in (height/20)..<(height-height/20) { for x in (width/20)..<(width-width/20) where gray[y*width+x]<150 { ink.append((Double(x),Double(y))) } }
        guard ink.count>100,Double(ink.count)<Double(width*height)*0.25 else { return 0 }
        let padding=Int(Double(width)*0.1)+4
        func score(_ angle:Double)->Double {
            var rows=[Double](repeating:0,count:height+padding*2)
            let rad=angle * .pi/180,sinA=sin(rad),cosA=cos(rad)
            for (x,y) in ink { let index=Int((x*sinA+y*cosA).rounded())+padding;if rows.indices.contains(index) { rows[index]+=1 } }
            return rows.reduce(0) { $0+$1*$1 }
        }
        let base=score(0);var best=base,result=0.0
        for step in -20...20 { try Task.checkCancellation();let angle=Double(step)*0.25,value=score(angle);if value>best {best=value;result=angle} }
        // Bitmap row indices grow downwards; Core Image rotates in bottom-left coordinates.
        return best>base*1.08 ? -result:0
    }
}

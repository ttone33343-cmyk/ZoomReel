import CoreGraphics
import CoreImage
import CoreVideo
import Foundation

enum ReelFrame {
    case pixel(CVPixelBuffer)
    case image(CGImage)

    var ci: CIImage {
        switch self {
        case .pixel(let value): CIImage(cvPixelBuffer: value)
        case .image(let value): CIImage(cgImage: value)
        }
    }

    func cg(colorSpace: CGColorSpace) -> CGImage? {
        switch self {
        case .image(let image): return image
        case .pixel(let pixel):
            guard CVPixelBufferGetPixelFormatType(pixel) == kCVPixelFormatType_32BGRA,
                  CVPixelBufferLockBaseAddress(pixel, .readOnly) == kCVReturnSuccess else { return nil }
            defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddress(pixel) else { return nil }
            let stride = CVPixelBufferGetBytesPerRow(pixel)
            let h = CVPixelBufferGetHeight(pixel)
            let bytes = Data(bytes: base, count: stride * h)
            guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
            return CGImage(width: CVPixelBufferGetWidth(pixel), height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                           bytesPerRow: stride, space: colorSpace,
                           bitmapInfo: RasterFallback.bgra, provider: provider,
                           decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }
}

enum RasterFallback {
    static let bgra = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little)

    static func image(_ frame: ReelFrame, size: CGSize, time: Double, zoom: ZoomEngine,
                      settings: ReelSettings, colorSpace: CGColorSpace) -> CGImage? {
        guard let source = frame.cg(colorSpace: colorSpace),
              let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: bgra.rawValue) else { return nil }
        let palette = settings.backdrop.colors
        func color(_ v: (Double,Double,Double), _ a: CGFloat = 1) -> CGColor {
            CGColor(srgbRed: v.0, green: v.1, blue: v.2, alpha: a)
        }
        if let gradient = CGGradient(colorsSpace: colorSpace, colors:[color(palette[0]),color(palette[1])] as CFArray, locations: nil) {
            c.drawLinearGradient(gradient, start: CGPoint(x: 0,y: size.height), end: CGPoint(x: size.width,y: 0),
                                 options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
        }
        let point = CGPoint(x: size.width*0.82,y: size.height*0.16)
        if let glow = CGGradient(colorsSpace: colorSpace, colors:[color(palette[2],0.78),color(palette[2],0)] as CFArray, locations: nil) {
            c.drawRadialGradient(glow,startCenter: point,startRadius: size.height*0.04,endCenter: point,
                                 endRadius: size.width*0.68,options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
        }
        let fit = min(size.width*0.88/Double(source.width),size.height*0.86/Double(source.height))
        let w = Double(source.width)*fit, h = Double(source.height)*fit
        let area = CGRect(x:(size.width-w)/2,y:(size.height-h)/2,width:w,height:h)
        let radius = min(w/2,h/2,settings.radius*size.width/1280)
        let path = CGPath(roundedRect: area, cornerWidth: radius, cornerHeight: radius, transform: nil)
        c.saveGState()
        c.setShadow(offset: CGSize(width:0,height:-9*size.width/1280), blur: 15*size.width/1280,
                    color: CGColor(gray: 0,alpha: 0.52))
        c.setFillColor(CGColor(gray:0,alpha:1)); c.addPath(path); c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(path); c.clip()
        let crop = zoom.sample(at:time,level:settings.zoom)
        c.interpolationQuality = .high
        c.draw(source, in: CGRect(x: area.minX - crop.minX*w/crop.width,
                                  y: area.minY - (1-crop.maxY)*h/crop.height,
                                  width: w/crop.width, height: h/crop.height))
        if let click = zoom.recentClick(at:time) {
            let t = min(1,max(0,(time-click.time)/0.52))
            let x = area.minX + (click.x-crop.minX)*w/crop.width
            let y = area.maxY - (click.y-crop.minY)*h/crop.height
            let r = (9+27*ZoomEngine.ease(t))*size.width/1280
            c.setStrokeColor(CGColor(srgbRed:0.76,green:1,blue:0.93,alpha:0.85*(1-t)))
            c.setLineWidth(2.3*size.width/1280)
            c.strokeEllipse(in:CGRect(x:x-r,y:y-r,width:2*r,height:2*r))
        }
        c.restoreGState()
        return c.makeImage()
    }

    static func write(_ image: CGImage, to pixel: CVPixelBuffer, colorSpace: CGColorSpace) -> Bool {
        guard CVPixelBufferLockBaseAddress(pixel, []) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
        guard let base = CVPixelBufferGetBaseAddress(pixel),
              let c = CGContext(data:base,width:image.width,height:image.height,bitsPerComponent:8,
                                bytesPerRow:CVPixelBufferGetBytesPerRow(pixel),space:colorSpace,bitmapInfo:bgra.rawValue)
        else { return false }
        c.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
        return true
    }
}

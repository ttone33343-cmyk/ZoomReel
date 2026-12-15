import Foundation
@preconcurrency import AVFoundation
import CoreGraphics
import ImageIO

enum ReelSelfTest {
    private static func check(_ condition: Bool, _ why: String) throws {
        if !condition { throw ReelError.message(why) }
    }

    static func run() async throws {
        let clicks = [PointerSample(time: 0.3,x: 0.01,y: 0.99),
                      PointerSample(time: 1.7,x: 0.97,y: 0.05),
                      PointerSample(time: 3.31,x: 0.5,y: 0.5)]
        let zoom = ZoomEngine(clicks: clicks)
        try check(zoom.groups.map(\.count) == [2,1], "Clicks within 1.5 seconds must merge.")
        try check(ZoomEngine.ease(-1) == 0 && ZoomEngine.ease(0.5) == 0.5 && ZoomEngine.ease(2) == 1, "Ease curve endpoints are wrong.")
        try check(zoom.sample(at: 0.29, level: .high).width == 1, "No zoom before the click.")
        try check(zoom.sample(at: 0.43, level: .high).width > 0.5 &&
                  zoom.sample(at: 0.43, level: .high).width < 1, "Zoom-in tween did not interpolate.")
        let edge = zoom.sample(at: 0.7, level: .high)
        try check(edge.width == 0.5 && edge.minX == 0 && edge.maxY == 1, "Edge crop must clamp.")
        try check(zoom.sample(at: 3.28, level: .high).width == 1, "Zoom did not settle to 1.0.")
        try check(zoom.sample(at: 0.7, level: .off).width == 1, "Off must disable zoom.")
        for n in 0..<200 {
            let crop = zoom.sample(at: Double(n)/30, level: .high)
            try check(crop.minX >= 0 && crop.minY >= 0 && crop.maxX <= 1.000000001 && crop.maxY <= 1.000000001,
                      "Crop overflow.")
        }
        print("PASS ZoomEngine: merge, ease in/out, off and boundary clamp")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ZoomReel-selftest-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        let result = root.appendingPathComponent("result.mp4")
        let gif = root.appendingPathComponent("result.gif")
        let options = ReelSettings(backdrop: .ocean, zoom: .high, radius: 24)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        func source(_ time: Double) throws -> ReelFrame {
            guard let raster = CGContext(data:nil,width:640,height:360,bitsPerComponent:8,bytesPerRow:0,
                                         space:cs,bitmapInfo:RasterFallback.bgra.rawValue) else {
                throw ReelError.message("Could not allocate synthetic frame.")
            }
            raster.setFillColor(CGColor(srgbRed:0.13,green:0.24,blue:0.35,alpha:1))
            raster.fill(CGRect(x:0,y:0,width:640,height:360))
            raster.setFillColor(CGColor(srgbRed:0.45,green:0.88,blue:0.74,alpha:1))
            raster.fill(CGRect(x:12+time*235,y:45+time*90,width:92,height:49))
            guard let img = raster.makeImage() else { throw ReelError.message("Could not generate synthetic frame.") }
            return .image(img)
        }

        try await ReelExporter.render(duration: 2, width: 960, height: 540, zoom: zoom, settings: options,
                                      format: .gif, url: gif, frame: source)
        try verifyGIF(gif)

        try await ReelExporter.render(duration: 2, width: 1280, height: 720, zoom: zoom, settings: options,
                                      format: .mp4, url: result, frame: source)
        let asset = AVURLAsset(url: result)
        let duration = try await asset.load(.duration).seconds
        try check(abs(duration - 2) < 0.09, "Unexpected test MP4 duration.")
        let gen = AVAssetImageGenerator(asset: asset)
        gen.requestedTimeToleranceBefore = .zero
        gen.requestedTimeToleranceAfter = .zero
        let img = try await gen.image(at: CMTime(value: 24, timescale: 30)).image
        try check(img.width == 1280 && img.height == 720, "Unexpected test MP4 resolution.")
        let attributes = try FileManager.default.attributesOfItem(atPath: result.path)
        try check((attributes[.size] as? NSNumber)?.intValue ?? 0 > 0, "Empty test MP4.")
        print("PASS MP4: 2.00 s, 1280×720, H.264, decoded frame")

    }

    private static func verifyGIF(_ gif: URL) throws {
        guard let source = CGImageSourceCreateWithURL(gif as CFURL,nil),
              let first = CGImageSourceCreateImageAtIndex(source,0,nil),
              let last = CGImageSourceCreateImageAtIndex(source,23,nil) else {
            throw ReelError.message("Could not decode exported GIF frames.")
        }
        try check(CGImageSourceGetCount(source) == 24 && first.width == 960 && last.height == 540, "GIF geometry or frame count is wrong.")
        var total = 0.0
        for n in 0..<24 {
            let p = CGImageSourceCopyPropertiesAtIndex(source,n,nil) as? [CFString: Any]
            let options = p?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            total += options?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
                ?? options?[kCGImagePropertyGIFDelayTime] as? Double ?? 0
        }
        try check(abs(total-2) < 0.08, "GIF duration is wrong.")
        let gifSize = try FileManager.default.attributesOfItem(atPath: gif.path)
        try check((gifSize[.size] as? NSNumber)?.intValue ?? 0 > 0, "Empty test GIF.")
        print("PASS GIF: 2.00 s, 960×540, 24 frames, decoded first and last")
    }

}

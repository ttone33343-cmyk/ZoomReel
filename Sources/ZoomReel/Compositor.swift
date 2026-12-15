import Foundation
@preconcurrency import AVFoundation
import CoreImage
import CoreVideo
import ImageIO
import Metal
import UniformTypeIdentifiers

enum Backdrop: String, CaseIterable, Identifiable, Sendable {
    case emerald = "Midnight Emerald"
    case ocean = "Ocean Dusk"
    case sunset = "Warm Sunset"
    case obsidian = "Obsidian Minimal"
    var id: Self { self }
    var colors: [(Double, Double, Double)] {
        switch self {
        case .emerald: [(0.025,0.105,0.105), (0.08,0.30,0.23), (0.32,0.65,0.47)]
        case .ocean: [(0.05,0.08,0.20), (0.16,0.30,0.52), (0.49,0.58,0.88)]
        case .sunset: [(0.22,0.085,0.20), (0.62,0.26,0.29), (0.98,0.64,0.42)]
        case .obsidian: [(0.045,0.049,0.06), (0.16,0.17,0.20), (0.34,0.36,0.42)]
        }
    }
}

struct ReelSettings: Equatable, Sendable {
    var backdrop: Backdrop = .emerald
    var zoom: ZoomLevel = .medium
    var radius: Double = 22
}

enum ReelFormat: Sendable { case mp4, gif }

enum VideoEncoding {
    static func input(width: Int, height: Int, realtime: Bool) -> AVAssetWriterInput {
        let rate: Int = realtime
            ? max(2_000_000, min(18_000_000, width * height * 6))
            : max(1_600_000, min(4_500_000, Int(Double(width * height) * 2.1)))
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: rate,
            AVVideoExpectedSourceFrameRateKey: 30,
            AVVideoMaxKeyFrameIntervalKey: realtime ? 60 : 90,
            AVVideoAllowFrameReorderingKey: !realtime
        ]
        if !realtime {
            compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = realtime
        return input
    }
}

final class Compositor {
    let context: CIContext
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let usesMetal: Bool
    private var cached: (key: String, background: CIImage, rect: CGRect, mask: CIImage)?

    init() {
        if let gpu = MTLCreateSystemDefaultDevice() {
            usesMetal = true
            context = CIContext(mtlDevice: gpu, options: [.cacheIntermediates: false])
        } else {
            usesMetal = false
            context = CIContext(options: [.cacheIntermediates: false, .useSoftwareRenderer: true])
        }
    }

    func image(_ source: CIImage, size: CGSize, time: Double, zoom: ZoomEngine, settings: ReelSettings) -> CIImage {
        let screen = CGRect(origin: .zero, size: size)
        let extent = source.extent
        let key = "\(size.width),\(size.height),\(extent.width),\(extent.height),\(settings.radius),\(settings.backdrop.rawValue)"
        let base: CIImage, area: CGRect, mask: CIImage
        if let entry = cached, entry.key == key {
            (base, area, mask) = (entry.background, entry.rect, entry.mask)
        } else {
            let colors = settings.backdrop.colors
            func ci(_ p: (Double, Double, Double), _ opacity: Double = 1) -> CIColor {
                CIColor(red: p.0, green: p.1, blue: p.2, alpha: opacity)
            }
            let gradient = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: 0, y: size.height), "inputPoint1": CIVector(x: size.width, y: 0),
                "inputColor0": ci(colors[0]), "inputColor1": ci(colors[1])
            ])!.outputImage!.cropped(to: screen)
            let light = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: size.width * 0.82, y: size.height * 0.16),
                "inputRadius0": size.height * 0.04, "inputRadius1": size.width * 0.68,
                "inputColor0": ci(colors[2], 0.78), "inputColor1": ci(colors[2], 0)
            ])!.outputImage!.cropped(to: screen)
            let fit = min(size.width * 0.88 / extent.width, size.height * 0.86 / extent.height)
            let w = extent.width * fit, h = extent.height * fit
            area = CGRect(x: (size.width - w)/2, y: (size.height - h)/2, width: w, height: h)
            let radius = min(area.width/2, area.height/2, settings.radius * size.width / 1280)
            mask = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
                "inputExtent": CIVector(cgRect: area), "inputRadius": radius,
                "inputColor": CIColor.white
            ])!.outputImage!.composited(over: CIImage(color: .clear).cropped(to: screen)).cropped(to: screen)
            let shadow = CIImage(color: CIColor(red: 0,green: 0,blue: 0,alpha: 0.52))
                .cropped(to: area)
                .applyingFilter("CIBlendWithAlphaMask", parameters: [
                    "inputBackgroundImage": CIImage(color: .clear).cropped(to: screen),
                    "inputMaskImage": mask
                ]).transformed(by: CGAffineTransform(translationX: 0, y: -9 * size.width / 1280))
                .applyingGaussianBlur(sigma: 15 * size.width / 1280).cropped(to: screen)
            base = shadow.composited(over: light.composited(over: gradient)).cropped(to: screen)
            cached = (key, base, area, mask)
        }

        let normalized = zoom.sample(at: time, level: settings.zoom)
        let crop = CGRect(x: extent.minX + extent.width * normalized.minX,
                          y: extent.minY + extent.height * (1 - normalized.maxY),
                          width: extent.width * normalized.width, height: extent.height * normalized.height)
        // Clamp before scaling so interpolation never samples beyond the valid picture.
        var picture = source.cropped(to: crop).clampedToExtent()
            .transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
            .transformed(by: CGAffineTransform(scaleX: area.width / crop.width, y: area.height / crop.height))
            .transformed(by: CGAffineTransform(translationX: area.minX, y: area.minY)).cropped(to: area)
        if let click = zoom.recentClick(at: time) {
            let progress = max(0, min(1, (time - click.time) / 0.52))
            let cx = area.minX + ((click.x - normalized.minX) / normalized.width) * area.width
            let cy = area.maxY - ((click.y - normalized.minY) / normalized.height) * area.height
            let radius = (9 + 27 * ZoomEngine.ease(progress)) * size.width / 1280
            let line = 2.3 * size.width / 1280
            func disc(_ r: Double) -> CIImage {
                CIFilter(name: "CIRadialGradient", parameters:[
                    "inputCenter": CIVector(x: cx, y: cy), "inputRadius0": max(0,r-1.2), "inputRadius1": r,
                    "inputColor0": CIColor(red: 0.76, green: 1, blue: 0.93, alpha: 1),
                    "inputColor1": CIColor.clear
                ])!.outputImage!.cropped(to: area)
            }
            let ring = disc(radius).applyingFilter("CISourceOutCompositing", parameters:["inputBackgroundImage": disc(radius-line)])
                .applyingFilter("CIColorMatrix", parameters:["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.85 * (1-progress))])
            picture = ring.composited(over: picture).cropped(to: area)
        }
        return picture.applyingFilter("CIBlendWithAlphaMask", parameters: [
            "inputMaskImage": mask, "inputBackgroundImage": base
        ]).cropped(to: screen)
    }

    func preview(_ frame: ReelFrame, size: CGSize, time: Double, zoom: ZoomEngine, settings: ReelSettings) -> CGImage? {
        if usesMetal {
            let rendered = image(frame.ci, size: size, time: time, zoom: zoom, settings: settings)
            if let cg = context.createCGImage(rendered, from: rendered.extent, format: .RGBA8, colorSpace: colorSpace) { return cg }
        }
        return RasterFallback.image(frame, size: size, time: time, zoom: zoom, settings: settings, colorSpace: colorSpace)
    }

}

enum ReelExporter {
    static func export(_ recording: Recording, settings: ReelSettings, format: ReelFormat, to url: URL,
                       progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let asset = AVURLAsset(url: recording.url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw ReelError.message("The recording has no video track.")
        }
        let seconds = try await asset.load(.duration).seconds
        guard seconds.isFinite && seconds > 0 else { throw ReelError.message("The recording has no duration.") }
        let native = try await track.load(.naturalSize)
        let width = format == .gif ? (seconds > 30 ? 720 : 960) : (native.width >= 1600 ? 1920 : 1280)
        let height = width * 9 / 16
        let owner = UUID().uuidString
        let temp = url.deletingLastPathComponent().appendingPathComponent(".ZoomReel-\(owner)-partial.\(format == .gif ? "gif" : "mp4")")
        defer { try? FileManager.default.removeItem(at: temp) }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw ReelError.message("Could not read the source video.") }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? ReelError.message("Could not start video decoding.") }
        defer { if reader.status == .reading { reader.cancelReading() } }
        var current = output.copyNextSampleBuffer()
        var next = output.copyNextSampleBuffer()
        guard current != nil else { throw reader.error ?? ReelError.message("Could not decode the first frame.") }
        try await render(duration: seconds, width: width, height: height, zoom: recording.zoom, settings: settings,
                         format: format, url: temp, progress: progress) { time in
            while let n = next, CMSampleBufferGetPresentationTimeStamp(n).seconds <= time + 0.000001 {
                current = n
                next = output.copyNextSampleBuffer()
            }
            guard let s = current, let pb = CMSampleBufferGetImageBuffer(s) else { throw ReelError.message("Missing video frame.") }
            return .pixel(pb)
        }
        guard reader.status != .failed else { throw reader.error ?? ReelError.message("The source video could not be decoded.") }
        try FileManager.default.moveItem(at: temp, to: url)
    }

    // Both capture export and the synthetic test use this exact rendering and encoding pipeline.
    static func render(duration: Double, width: Int, height: Int, zoom: ZoomEngine, settings: ReelSettings,
                       format: ReelFormat, url: URL, progress: @escaping @Sendable (Double) -> Void = { _ in },
                       frame source: (Double) throws -> ReelFrame) async throws {
        let renderer = Compositor()
        let size = CGSize(width: width, height: height)
        let fps = format == .mp4 ? 30 : 12
        let count = max(1, Int(ceil(duration * Double(fps) - 0.00001)))

        if format == .gif {
            guard let gif = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil)
            else { throw ReelError.message("Could not create the GIF file.") }
            CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            for n in 0..<count {
                try Task.checkCancellation()
                try autoreleasepool {
                    let time = Double(n) / Double(fps)
                    guard let frame = renderer.preview(try source(time), size: size, time: time, zoom: zoom, settings: settings) else {
                        throw ReelError.message("Could not render a GIF frame.")
                    }
                    // Alternate centisecond delays without accumulated rounding drift.
                    let cs = (Double(n+1) * 100 / Double(fps)).rounded() - (Double(n) * 100 / Double(fps)).rounded()
                    CGImageDestinationAddImage(gif, frame, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: cs/100]] as CFDictionary)
                }
                if n % 6 == 0 { progress(Double(n) / Double(count)) }
            }
            guard CGImageDestinationFinalize(gif) else { throw ReelError.message("Could not finalize the GIF.") }
        } else {
            let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            writer.shouldOptimizeForNetworkUse = true
            let input = VideoEncoding.input(width: width, height: height, realtime: false)
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ])
            guard writer.canAdd(input) else { throw ReelError.message("H.264 encoding is unavailable.") }
            writer.add(input)
            guard writer.startWriting() else { throw writer.error ?? ReelError.message("Could not start the MP4 export.") }
            defer { if writer.status == .writing { writer.cancelWriting() } }
            writer.startSession(atSourceTime: .zero)
            for n in 0..<count {
                var waits = 0
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing, waits < 1_000 else { throw writer.error ?? ReelError.message("Video encoder timed out.") }
                    waits += 1
                    try await Task.sleep(for: .milliseconds(8))
                }
                try Task.checkCancellation()
                try autoreleasepool {
                    let time = CMTime(value: Int64(n), timescale: 30)
                    let frame = try source(time.seconds)
                    var value: CVPixelBuffer?
                    guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &value) == kCVReturnSuccess,
                          let buffer = value else { throw ReelError.message("Could not allocate an export frame.") }
                    if renderer.usesMetal {
                        let image = renderer.image(frame.ci, size: size, time: time.seconds, zoom: zoom, settings: settings)
                        renderer.context.render(image, to: buffer, bounds: image.extent, colorSpace: renderer.colorSpace)
                    } else {
                        guard let image = renderer.preview(frame, size: size, time: time.seconds, zoom: zoom, settings: settings),
                              RasterFallback.write(image, to: buffer, colorSpace: renderer.colorSpace) else {
                            throw ReelError.message("Could not render an MP4 frame.")
                        }
                    }
                    guard adaptor.append(buffer, withPresentationTime: time) else {
                        throw writer.error ?? ReelError.message("Could not write an MP4 frame.")
                    }
                }
                if n % 15 == 0 { progress(Double(n) / Double(count)) }
            }
            input.markAsFinished()
            writer.endSession(atSourceTime: CMTime(value: Int64(count), timescale: 30))
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? ReelError.message("Could not finalize the MP4.") }
        }
        progress(1)
    }
}

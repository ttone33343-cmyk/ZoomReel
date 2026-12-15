import AppKit
@preconcurrency import AVFoundation
@preconcurrency import ScreenCaptureKit
import CoreGraphics
import CoreMedia

enum ReelError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): text }
    }
}

struct Recording: Sendable {
    let url: URL
    let zoom: ZoomEngine
    let initial: ReelSettings
}

struct CaptureTarget: Identifiable {
    let id: String
    let title: String
    let display: SCDisplay?
    let window: SCWindow?
    var rect: CGRect { display?.frame ?? window?.frame ?? .zero }
}

@MainActor
final class CaptureEngine {
    private var stream: SCStream?
    private var receiver: CaptureSink?
    private var captureURL: URL?
    private var target: CaptureTarget?
    private var tracker: Timer?
    private var local: Any?
    private var global: Any?
    private var track: [PointerSample] = []
    private var clicks: [PointerSample] = []
    private var lastDown: Double = -.infinity
    private var wasDown = false
    private var quartzRect = CGRect.zero
    var onInterrupted: ((Error) -> Void)?

    static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    static func discover() async throws -> (SCShareableContent, [CaptureTarget]) {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        var targets: [CaptureTarget] = []
        if let d = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) {
            targets.append(CaptureTarget(id: "display", title: "Main Display", display: d, window: nil))
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        for w in content.windows where w.isOnScreen && w.windowLayer == 0 && w.frame.width >= 80 && w.frame.height >= 60 {
            guard let app = w.owningApplication, app.processID != pid,
                  !["com.apple.dock", "com.apple.WindowManager", "com.apple.loginwindow", "com.apple.controlcenter"].contains(app.bundleIdentifier)
            else { continue }
            let title = w.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            targets.append(CaptureTarget(id: "w\(w.windowID)",
                                         title: title.isEmpty ? app.applicationName : "\(app.applicationName) · \(title)",
                                         display: nil, window: w))
        }
        return (content, targets)
    }

    func start(_ target: CaptureTarget, content: SCShareableContent) async throws {
        guard Self.allowed else { throw ReelError.message("Allow Screen Recording for ZoomReel in System Settings, then reopen the app.") }
        guard stream == nil else { throw ReelError.message("A recording is already active.") }
        let filter: SCContentFilter
        let bounds = target.rect
        if let display = target.display {
            let pid = ProcessInfo.processInfo.processIdentifier
            let own = content.applications.filter { $0.processID == pid }
            if own.isEmpty {
                let ownWindows = content.windows.filter { $0.owningApplication?.processID == pid }
                filter = SCContentFilter(display: display, excludingWindows: ownWindows)
            } else {
                filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
            }
        } else if let window = target.window {
            filter = SCContentFilter(desktopIndependentWindow: window)
        } else { throw ReelError.message("Choose a display or a window first.") }
        guard bounds.width > 0, bounds.height > 0 else { throw ReelError.message("The selected target is unavailable.") }

        let backing = Double(filter.pointPixelScale)
        let factor = min(max(backing, 1), 2560 / bounds.width, 1600 / bounds.height)
        let width = max(2, Int(bounds.width * factor) & ~1)
        let height = max(2, Int(bounds.height * factor) & ~1)
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 4
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = true
        config.capturesAudio = false
        if target.window != nil { config.ignoreShadowsSingleWindow = true }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ZoomReel-\(UUID().uuidString).mp4")
        let sink = try CaptureSink(url: url, width: width, height: height)
        sink.interruption = { [weak self] error in Task { @MainActor in self?.onInterrupted?(error) } }
        let candidate = SCStream(filter: filter, configuration: config, delegate: sink)
        do { try candidate.addStreamOutput(sink, type: .screen, sampleHandlerQueue: sink.queue) }
        catch {
            await sink.cancel()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        stream = candidate
        receiver = sink
        captureURL = url
        self.target = target
        quartzRect = bounds
        track = []; clicks = []; lastDown = -.infinity
        wasDown = NSEvent.pressedMouseButtons & 1 != 0
        beginPointer()
        do {
            try await candidate.startCapture()
        } catch {
            endPointer()
            stream = nil; receiver = nil; captureURL = nil; self.target = nil
            await sink.cancel()
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    func stop(settings: ReelSettings) async throws -> Recording {
        guard let stream, let receiver, let captureURL else { throw ReelError.message("No recording is active.") }
        let ended = Self.hostTime
        endPointer()
        self.stream = nil
        self.receiver = nil
        self.captureURL = nil
        target = nil
        try? await stream.stopCapture()
        do {
            let start = try await receiver.finish(ended: ended)
            func relative(_ points: [PointerSample]) -> [PointerSample] {
                points.filter { $0.time >= start && $0.time <= ended }.map {
                    PointerSample(time: $0.time - start, x: $0.x, y: $0.y)
                }
            }
            return Recording(url: captureURL, zoom: ZoomEngine(clicks: relative(clicks), track: relative(track)), initial: settings)
        } catch {
            try? FileManager.default.removeItem(at: captureURL)
            throw error
        }
    }

    private static var hostTime: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    private func beginPointer() {
        global = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            let time = event.timestamp
            let point = event.cgEvent?.location
            Task { @MainActor in self?.observeClick(at: time, point: point) }
        }
        local = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            // An own-app click is deliberately not treated as a click on the recorded app.
            MainActor.assumeIsolated { self?.lastDown = event.timestamp }
            return event
        }
        let poll = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollPointer() }
        }
        poll.tolerance = 0.004
        RunLoop.main.add(poll, forMode: .common)
        tracker = poll
    }

    private func endPointer() {
        tracker?.invalidate(); tracker = nil
        if let local { NSEvent.removeMonitor(local) }
        if let global { NSEvent.removeMonitor(global) }
        local = nil; global = nil
    }

    private func cursorPoint(_ time: Double, point eventPoint: CGPoint? = nil) -> PointerSample? {
        guard let target else { return nil }
        if let w = target.window,
           let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, w.windowID) as? [[String: Any]],
           let raw = list.first?[kCGWindowBounds as String] as? [String: Any],
           let updated = CGRect(dictionaryRepresentation: raw as CFDictionary), !updated.isEmpty {
            quartzRect = updated
        }
        let pointer = NSEvent.mouseLocation
        let top = NSScreen.screens.first { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == CGMainDisplayID()
        }?.frame.maxY ?? 0
        let point = eventPoint ?? CGPoint(x: pointer.x, y: top - pointer.y)
        guard quartzRect.contains(point), quartzRect.width > 0, quartzRect.height > 0 else { return nil }
        return PointerSample(time: time, x: (point.x - quartzRect.minX) / quartzRect.width,
                             y: (point.y - quartzRect.minY) / quartzRect.height)
    }

    private func observeClick(at time: Double, point: CGPoint?) {
        guard abs(time - lastDown) > 0.055, let p = cursorPoint(time, point: point) else { return }
        lastDown = time
        clicks.append(p)
    }

    private func pollPointer() {
        let time = Self.hostTime
        let down = NSEvent.pressedMouseButtons & 1 != 0
        if let p = cursorPoint(time) {
            track.append(p)
            if down && !wasDown && abs(time - lastDown) > 0.055 {
                // The global monitor is preferred; this catches presses when it is unavailable.
                let underPanel = NSApp.windows.contains { $0.isVisible && $0.frame.contains(NSEvent.mouseLocation) }
                if !underPanel { lastDown = time; clicks.append(p) }
            }
        }
        wasDown = down
    }
}

final class CaptureSink: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "ZoomReel.capture")
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var first = CMTime.invalid
    private var last = CMTime.invalid
    private var lastBuffer: CVPixelBuffer?
    private var frames = 0
    private var open = true
    var interruption: (@Sendable (Error) -> Void)?

    init(url: URL, width: Int, height: Int) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        input = VideoEncoding.input(width: width, height: height, realtime: true)
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { throw ReelError.message("H.264 encoder is not available.") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? ReelError.message("Could not start the encoder.") }
        writer.startSession(atSourceTime: .zero)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { interruption?(error) }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard open, type == .screen, CMSampleBufferDataIsReady(sampleBuffer), input.isReadyForMoreMediaData,
              let list = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let code = list.first?[.status] as? Int, SCFrameStatus(rawValue: code) == .complete,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard time.isValid && time.seconds.isFinite else { return }
        if !first.isValid { first = time }
        let relative = CMTimeSubtract(time, first)
        guard !last.isValid || relative > last else { return }
        if adaptor.append(buffer, withPresentationTime: relative) {
            frames += 1; last = relative; lastBuffer = buffer
        }
    }

    func cancel() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { self.open = false; self.writer.cancelWriting(); continuation.resume() }
        }
    }

    func finish(ended: Double) async throws -> Double {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.open = false
                guard self.frames > 0, self.writer.status == .writing else {
                    let error = self.writer.error ?? ReelError.message("No screen frames received. Try a visible window and record for at least a second.")
                    if self.writer.status == .writing { self.writer.cancelWriting() }
                    continuation.resume(throwing: error)
                    return
                }
                // ScreenCaptureKit can stop sending complete frames on an unchanged desktop.
                // Repeat the last frame at Stop so duration and pointer timing remain correct.
                let end = CMTime(seconds: max(self.last.seconds + 1.0 / 30, ended - self.first.seconds), preferredTimescale: 600)
                if let buffer = self.lastBuffer, self.input.isReadyForMoreMediaData, end > self.last {
                    _ = self.adaptor.append(buffer, withPresentationTime: end)
                }
                self.lastBuffer = nil
                self.input.markAsFinished()
                self.writer.endSession(atSourceTime: end + CMTime(value: 1, timescale: 30))
                self.writer.finishWriting {
                    if self.writer.status == .completed { continuation.resume(returning: self.first.seconds) }
                    else { continuation.resume(throwing: self.writer.error ?? ReelError.message("Could not finish the recording.")) }
                }
            }
        }
    }
}

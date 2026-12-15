import AppKit
@preconcurrency import AVFoundation
import CoreGraphics
import QuartzCore
import ScreenCaptureKit
import SwiftUI

@MainActor
final class ReelController: NSObject, ObservableObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    @Published var settings = ReelSettings()
    @Published var targets: [CaptureTarget] = []
    @Published var selection = "display"
    @Published var allowed = CaptureEngine.allowed
    @Published var state: State = .idle
    @Published var startDate: Date?
    @Published var banner: String?
    @Published var preview: PreviewModel?
    enum State { case idle, loading, starting, recording, stopping }

    private var control: NSPanel?
    private var previewWindow: NSWindow?
    private var status: NSStatusItem?
    private var capture = CaptureEngine()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        let show = NSMenuItem(title: "Show Recorder", action: #selector(showControls), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        let stop = NSMenuItem(title: "Stop Recording", action: #selector(stopFromMenu), keyEquivalent: "")
        stop.target = self
        menu.addItem(stop)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit ZoomReel", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        status.menu = menu
        self.status = status
        updateStatus()
        capture.onInterrupted = { [weak self] error in
            guard let self, self.state == .recording else { return }
            self.banner = "Capture ended: \(error.localizedDescription)"
            self.stop()
        }
        showControls()
        if allowed { reload() }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(stopFromMenu) { return state == .recording }
        if item.action == #selector(quit) {
            return state == .idle && preview?.working != true
        }
        return true
    }

    private func updateStatus() {
        let symbol = state == .recording ? "record.circle.fill" : "record.circle"
        status?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "ZoomReel")
        status?.button?.image?.isTemplate = true
        status?.button?.toolTip = state == .recording ? "ZoomReel is recording" : "ZoomReel"
    }

    @objc func showControls() {
        if control == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0,y: 0,width: 644,height: 150),
                                styleMask: [.titled,.closable,.fullSizeContentView,.utilityWindow],
                                backing: .buffered, defer: false)
            panel.title = "ZoomReel"
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.contentView = NSHostingView(rootView: Controls().environmentObject(self))
            if let frame = NSScreen.main?.visibleFrame {
                panel.setFrameOrigin(NSPoint(x: frame.midX - 322, y: frame.minY + 62))
            }
            control = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        control?.makeKeyAndOrderFront(nil)
    }

    func allowCapture() {
        _ = CGRequestScreenCaptureAccess()
        allowed = CaptureEngine.allowed
        if allowed { reload() }
        else { settingsLink() }
    }

    func settingsLink() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func reload() {
        allowed = CaptureEngine.allowed
        guard allowed, state == .idle else { return }
        state = .loading; banner = nil
        Task {
            defer { state = .idle }
            do {
                let (_, list) = try await CaptureEngine.discover()
                targets = list
                if !list.contains(where: { $0.id == selection }) { selection = list.first?.id ?? "display" }
                if list.isEmpty { banner = "No visible capture targets. Open a window and refresh." }
            } catch { banner = error.localizedDescription }
        }
    }

    func record() {
        guard state == .idle, preview?.working != true else { return }
        allowed = CaptureEngine.allowed
        guard allowed else { return }
        state = .starting; banner = nil
        Task {
            do {
                let (content, list) = try await CaptureEngine.discover()
                targets = list
                guard let target = list.first(where: { $0.id == selection }) else {
                    throw ReelError.message("That window is no longer visible. Refresh and select it again.")
                }
                try await capture.start(target, content: content)
                startDate = Date()
                state = .recording
                updateStatus()
                previewWindow?.close()
            } catch {
                allowed = CaptureEngine.allowed
                state = .idle
                banner = error.localizedDescription
            }
        }
    }

    @objc private func stopFromMenu() { stop() }

    func stop() {
        guard state == .recording else { return }
        state = .stopping; updateStatus()
        let choices = settings
        Task {
            defer { state = .idle; startDate = nil }
            do {
                let recording = try await capture.stop(settings: choices)
                openPreview(recording)
            } catch { banner = error.localizedDescription; showControls() }
        }
    }

    private func openPreview(_ recording: Recording) {
        previewWindow?.close()
        let model = PreviewModel(recording)
        let window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 850,height: 625),
                              styleMask: [.titled,.closable,.resizable,.miniaturizable],
                              backing: .buffered, defer: false)
        preview = model
        previewWindow = window
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.minSize = CGSize(width: 605, height: 475)
        window.title = "ZoomReel · Preview"
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: PreviewView(model: model))
        window.center()
        control?.orderOut(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === previewWindow && preview?.working == true { NSSound.beep(); return false }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === previewWindow {
            preview?.dispose()
            preview = nil
            previewWindow = nil
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard state == .idle, preview?.working != true else { return .terminateCancel }
        preview?.dispose()
        return .terminateNow
    }
}

private struct Controls: View {
    @EnvironmentObject var app: ReelController

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 7) {
                Image(systemName: "record.circle").foregroundStyle(Color.mint)
                Text("ZoomReel").font(.system(size: 17,weight: .semibold))
                Spacer()
                Text("LOCAL CAPTURE").font(.system(size: 9,weight: .semibold,design: .monospaced)).tracking(2)
                    .foregroundStyle(.secondary)
            }
            if !app.allowed {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Screen Recording permission needed").fontWeight(.semibold)
                        Text("Allow ZoomReel in Privacy & Security, then reopen it if asked.").foregroundStyle(.secondary).font(.caption)
                    }
                    Spacer()
                    Button("Check again") { app.reload() }
                    Button("Open Settings") { app.allowCapture() }.buttonStyle(.borderedProminent)
                }
            } else if app.state == .recording {
                HStack(spacing: 10) {
                    Circle().fill(.red).frame(width: 7,height: 7)
                    TimelineView(.periodic(from: .now, by: 1)) { tick in
                        let s = max(0, Int(tick.date.timeIntervalSince(app.startDate ?? tick.date)))
                        Text(String(format: "%02d:%02d",s/60,s%60)).monospacedDigit()
                    }
                    Spacer()
                    Button("Stop") { app.stop() }.buttonStyle(.borderedProminent).tint(.red)
                }.padding(9).background(.red.opacity(0.11), in: Capsule())
            } else {
                HStack(spacing: 9) {
                    Picker("Target", selection: $app.selection) {
                        if app.targets.isEmpty { Text("Main Display").tag("display") }
                        ForEach(app.targets) { t in Text(t.title).tag(t.id) }
                    }.labelsHidden().frame(maxWidth: 222)
                    Button { app.reload() } label: { Image(systemName: "arrow.clockwise").accessibilityLabel("Refresh capture targets") }
                    Picker("Background", selection: $app.settings.backdrop) {
                        ForEach(Backdrop.allCases) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().frame(maxWidth: 145)
                    Picker("Click zoom", selection: $app.settings.zoom) {
                        ForEach(ZoomLevel.allCases) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().frame(maxWidth: 68)
                    Spacer()
                    Button(app.state == .stopping ? "Finishing…" : app.state == .starting ? "Starting…" : "Record") {
                        app.record()
                    }.buttonStyle(.borderedProminent).tint(.mint)
                }.disabled(app.state != .idle || app.preview?.working == true)
            }
            if let text = app.banner {
                Text(text).font(.caption).foregroundStyle(.orange).lineLimit(2)
            } else {
                Text(app.state == .recording ? "Recording stays on this Mac." : "Choose a window or the main display. No audio is recorded.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 32)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.ultraThinMaterial)
        .overlay(Rectangle().strokeBorder(.white.opacity(0.11)).allowsHitTesting(false))
        .preferredColorScheme(.dark)
    }
}

@MainActor
final class PreviewModel: ObservableObject {
    let recording: Recording
    let player: AVPlayer
    private let output: AVPlayerItemVideoOutput
    private let compositor = Compositor()
    private var timer: Timer?
    private var latest: ReelFrame?
    private var time = 0.0
    private var disposed = false
    private var observer: NSObjectProtocol?
    @Published var settings: ReelSettings { didSet { draw() } }
    @Published var frame: CGImage?
    @Published var playing = false
    @Published var working = false
    @Published var progress = 0.0
    @Published var lastExport: URL?
    @Published var issue: String?

    init(_ recording: Recording) {
        self.recording = recording
        settings = recording.initial
        let item = AVPlayerItem(url: recording.url)
        output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        item.add(output)
        player = AVPlayer(playerItem: item)
        player.isMuted = true
        observer = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.playing = false }
        }
        let timer = Timer(timeInterval: 1.0/30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.002
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        Task {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: recording.url))
            do {
                let result = try await generator.image(at: .zero)
                if !disposed, latest == nil { latest = .image(result.image); draw() }
            } catch { if !disposed, latest == nil { issue = "The first preview frame could not be decoded." } }
        }
    }

    private func tick() {
        guard playing || latest == nil else { return }
        let stamp = output.itemTime(forHostTime: CACurrentMediaTime())
        var display = CMTime.invalid
        guard stamp.isValid, stamp.seconds.isFinite else { return }
        if output.hasNewPixelBuffer(forItemTime: stamp),
           let buffer = output.copyPixelBuffer(forItemTime: stamp, itemTimeForDisplay: &display) {
            latest = .pixel(buffer)
        }
        guard latest != nil else { return }
        // The camera can keep moving when the recorded desktop has no new video frame.
        time = max(0, stamp.seconds)
        draw()
    }

    private func draw() {
        guard let latest, !disposed else { return }
        autoreleasepool {
            frame = compositor.preview(latest, size: CGSize(width: 960,height: 540),
                                       time: time, zoom: recording.zoom, settings: settings)
        }
    }

    func toggle() {
        guard !disposed else { return }
        if playing { player.pause(); playing = false }
        else {
            let end = player.currentItem?.duration.seconds ?? .nan
            if end.isFinite && player.currentTime().seconds >= end - 0.1 { player.seek(to: .zero) }
            playing = true; player.play()
        }
    }

    func export(_ format: ReelFormat) {
        guard !working, !disposed else { return }
        player.pause(); playing = false
        working = true; progress = 0; issue = nil; lastExport = nil
        let take = recording, preset = settings
        let ext = format == .mp4 ? "mp4" : "gif"
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
        let date = Date().formatted(.iso8601).replacingOccurrences(of: ":", with: "-")
        let url = desktop.appendingPathComponent("ZoomReel-\(date)-\(UUID().uuidString.prefix(5)).\(ext)")
        Task {
            defer { working = false }
            do {
                try await ReelExporter.export(take, settings: preset, format: format, to: url) { [weak self] p in
                    Task { @MainActor [weak self] in self?.progress = p }
                }
                lastExport = url
            } catch {
                if (error as NSError).code == NSFileWriteNoPermissionError {
                    issue = "Allow Desktop folder access for ZoomReel in System Settings, then retry."
                } else { issue = error.localizedDescription }
            }
        }
    }

    func dispose() {
        guard !disposed else { return }
        disposed = true
        timer?.invalidate(); timer = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        player.pause()
        player.replaceCurrentItem(with: nil)
        try? FileManager.default.removeItem(at: recording.url)
    }
}

private struct PreviewView: View {
    @ObservedObject var model: PreviewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Preview").font(.title2.weight(.semibold))
                    Text("Click the frame to play or pause. Changes apply immediately.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("16:9").font(.system(.caption,design: .monospaced)).foregroundStyle(.mint)
            }
            GeometryReader { geo in
                Button(action: model.toggle) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 13).fill(.black.opacity(0.5))
                        if let frame = model.frame {
                            Image(decorative: frame, scale: 1, orientation: .up).resizable().scaledToFit()
                        } else if model.issue == nil { ProgressView().controlSize(.small) }
                        if !model.playing && model.frame != nil {
                            Image(systemName: "play.fill")
                                .padding(14).background(.black.opacity(0.56), in: Circle())
                        }
                    }.frame(width: geo.size.width,height: geo.size.height)
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.10)))
                }.buttonStyle(.plain).accessibilityLabel(model.playing ? "Pause preview" : "Play preview")
            }
            HStack(spacing: 13) {
                Picker("Background", selection: $model.settings.backdrop) {
                    ForEach(Backdrop.allCases) { Text($0.rawValue).tag($0) }
                }.frame(maxWidth: 240)
                Picker("Click zoom", selection: $model.settings.zoom) {
                    ForEach(ZoomLevel.allCases) { Text($0.rawValue).tag($0) }
                }.frame(maxWidth: 148)
                Slider(value: $model.settings.radius, in: 0...50) { Text("Corners") }.frame(maxWidth: 190)
            }
            HStack {
                Button("Export MP4") { model.export(.mp4) }.buttonStyle(.borderedProminent).tint(.mint)
                Button("Export GIF") { model.export(.gif) }.buttonStyle(.bordered)
                Spacer()
                if model.working { ProgressView(value: model.progress).frame(width: 142) }
                if let url = model.lastExport {
                    Text("Saved to Desktop").font(.caption).foregroundStyle(.secondary)
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            }.disabled(model.working)
            if let issue = model.issue { Text(issue).foregroundStyle(.orange).font(.caption) }
        }
        .padding(18)
        .background(Color(red: 0.055, green: 0.071, blue: 0.078))
        .preferredColorScheme(.dark)
    }
}

@main
struct ZoomReelEntry {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--self-test") {
            Task { @MainActor in
                do { try await ReelSelfTest.run(); exit(0) }
                catch { FileHandle.standardError.write(Data("Self-test failed: \(error)\n".utf8)); exit(1) }
            }
            RunLoop.main.run()
            return
        }
        let app = NSApplication.shared
        let delegate = ReelController()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

import Foundation

struct PointerSample: Sendable {
    let time: Double
    let x: Double
    let y: Double
}

enum ZoomLevel: String, CaseIterable, Identifiable, Sendable {
    case off = "Off", medium = "1.6×", high = "2.0×"
    var id: Self { self }
    var factor: Double {
        switch self { case .off: 1; case .medium: 1.6; case .high: 2 }
    }
}

struct ZoomEngine: Sendable {
    let clicks: [PointerSample]
    let track: [PointerSample]
    let groups: [[PointerSample]]

    init(clicks: [PointerSample], track: [PointerSample] = []) {
        self.clicks = clicks.sorted { $0.time < $1.time }
        self.track = track.sorted { $0.time < $1.time }
        var result: [[PointerSample]] = []
        for click in self.clicks {
            if let previous = result.last?.last, click.time - previous.time <= 1.5 {
                result[result.count - 1].append(click)
            } else {
                result.append([click])
            }
        }
        groups = result
    }

    static func ease(_ input: Double) -> Double {
        let t = min(1, max(0, input))
        return t * t * (3 - 2 * t)
    }

    func sample(at t: Double, level: ZoomLevel) -> CGRect {
        guard level != .off, let group = groups.last(where: { $0[0].time <= t }),
              let last = group.last, t < last.time + 1.55 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        let up = Self.ease((t - group[0].time) / 0.28)
        let down = Self.ease((t - last.time - 1.2) / 0.35)
        let zoom = 1 + (level.factor - 1) * up * (1 - down)
        let width = 1 / zoom
        var center = group[0]
        for next in group.dropFirst() where next.time <= t {
            let blend = Self.ease((t - next.time) / 0.32)
            center = PointerSample(time: t, x: center.x + (next.x - center.x) * blend,
                                   y: center.y + (next.y - center.y) * blend)
        }
        // Use low-pass mouse motion near the active click, not rapid full-screen pans.
        if let pointer = position(at: t - 0.11, in: track), t > group[0].time + 0.1 {
            let weight = 0.24 * Self.ease((t - group[0].time - 0.1) / 0.25)
            center = PointerSample(time: t, x: center.x + max(-0.18, min(0.18, pointer.x - center.x)) * weight,
                                   y: center.y + max(-0.18, min(0.18, pointer.y - center.y)) * weight)
        }
        return CGRect(x: min(1 - width, max(0, center.x - width / 2)),
                      y: min(1 - width, max(0, center.y - width / 2)),
                      width: width, height: width)
    }

    private func position(at t: Double, in samples: [PointerSample]) -> PointerSample? {
        guard !samples.isEmpty else { return nil }
        var lo = 0, hi = samples.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if samples[mid].time <= t { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0, t - samples[lo - 1].time < 0.2 else { return nil }
        let a = samples[lo - 1]
        guard lo < samples.count else { return a }
        let b = samples[lo]
        let u = min(1, max(0, (t - a.time) / max(0.001, b.time - a.time)))
        return PointerSample(time: t, x: a.x + (b.x-a.x)*u, y: a.y + (b.y-a.y)*u)
    }

    func recentClick(at t: Double) -> PointerSample? {
        // Find latest click without scanning the entire recording on each frame.
        var lo = 0, hi = clicks.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if clicks[mid].time <= t { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0, t - clicks[lo-1].time <= 0.52 else { return nil }
        return clicks[lo-1]
    }
}

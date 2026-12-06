#if DEBUG
import QuartzCore
import UIKit

/// Frame pacing while Home's Stage scrolls (round 6 history, measured on the simulator): `-HiFrameMeter 1`. Counts frames whose
/// interval exceeds 1.5 x the display's target interval (a hitch) while `scrolling` is true; read through `home.history.probe`.
@MainActor final class FrameMeter: NSObject {
    static let shared = FrameMeter()
    static var enabled: Bool { DebugScenes.arg("-HiFrameMeter") == "1" }

    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    var scrolling = false { didSet { if !scrolling { last = 0 } } }
    private(set) var frames = 0
    private(set) var hitches = 0
    private(set) var worst: CFTimeInterval = 0

    func start() {
        guard Self.enabled, link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ l: CADisplayLink) {
        guard scrolling else { return }
        defer { last = l.timestamp }
        guard last > 0 else { return }
        let dt = l.timestamp - last
        let target = l.targetTimestamp - l.timestamp > 0 ? l.targetTimestamp - l.timestamp : 1.0 / 60
        frames += 1
        if dt > target * 1.5 { hitches += 1 }
        worst = max(worst, dt)
    }

    var summary: String { "frames=\(frames) hitches=\(hitches) worstMs=\(Int(worst * 1000))" }
}
#endif

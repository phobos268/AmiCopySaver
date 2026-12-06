import ScreenSaver
import AppKit


// MARK: - Palette (Workbench 1.3 colours + a few extras)

enum Pal {
    static func c(_ r: Int, _ g: Int, _ b: Int) -> CGColor {
        CGColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
    }
    static let blue = c(0x00, 0x55, 0xAA)
    static let white = c(0xFF, 0xFF, 0xFF)
    static let black = c(0x00, 0x00, 0x22)
    static let orange = c(0xFF, 0x88, 0x00)
    static let darkBlue = c(0x00, 0x33, 0x77)
    static let grey = c(0x77, 0x88, 0x99)
    static let green = c(0x22, 0xDD, 0x44)
    static let darkGreen = c(0x11, 0x77, 0x22)
    static let red = c(0xEE, 0x22, 0x22)
    static let yellow = c(0xFF, 0xDD, 0x00)
    static let cyan = c(0x55, 0xCC, 0xFF)
    static let purple = c(0xAA, 0x55, 0xFF)
}

// MARK: - Screen saver view

@objc(AmiCopyView)
final class AmiCopyView: ScreenSaverView {
    private let sim = CopySimulator()
    private let monitor = SystemMonitor()
    private var renderer = RetroRenderer()
    private var time: Double = 0

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        animationTimeInterval = 1.0 / 30.0
        if !isPreview {
            // macOS 14+ keeps legacyScreenSaver alive after the saver stops;
            // quit cleanly so it does not keep burning CPU in the background.
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(willStop(_:)),
                name: NSNotification.Name("com.apple.screensaver.willstop"), object: nil)
        }
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        animationTimeInterval = 1.0 / 30.0
    }

    @objc private func willStop(_ note: Notification) {
        if !isPreview { exit(0) }
    }

    override func startAnimation() {
        super.startAnimation()
        monitor.start()
    }

    override func stopAnimation() {
        super.stopAnimation()
        monitor.stop()
    }

    override var hasConfigureSheet: Bool { false }
    override var configureSheet: NSWindow? { nil }

    override func animateOneFrame() {
        let dt = animationTimeInterval
        time += dt
        sim.step(dt: dt)
        needsDisplay = true
    }

    /// Advance the simulation without a run loop (used by the preview tool).
    @objc func simulate(seconds: Double) {
        monitor.start()
        var t = 0.0
        while t < seconds { sim.step(dt: 1.0 / 30.0); time += 1.0 / 30.0; t += 1.0 / 30.0 }
    }

    override func draw(_ rect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(bounds)
        guard bounds.width > 0, bounds.height > 0 else { return }

        // Logical resolution: 480 lines, width follows the screen aspect.
        let h = 480
        let w = max(640, min(860, Int((Double(h) * Double(bounds.width / bounds.height)).rounded())))
        guard let image = renderer.render(width: w, height: h, sim: sim,
                                          stats: monitor.snapshot, time: time) else { return }

        let scale = min(bounds.width / CGFloat(w), bounds.height / CGFloat(h))
        let dw = CGFloat(w) * scale, dh = CGFloat(h) * scale
        let dest = CGRect(x: (bounds.width - dw) / 2, y: (bounds.height - dh) / 2, width: dw, height: dh)
        ctx.interpolationQuality = .none
        ctx.draw(image, in: dest)

        // CRT scanlines
        if scale >= 1.5 {
            ctx.setFillColor(CGColor(gray: 0, alpha: 0.22))
            var rects: [CGRect] = []
            rects.reserveCapacity(h)
            for y in 0..<h {
                rects.append(CGRect(x: dest.minX, y: dest.minY + CGFloat(y) * scale,
                                    width: dw, height: scale * 0.35))
            }
            ctx.fill(rects)
        }
    }
}

// MARK: - Formatting

func formatBytes(_ b: Int64) -> String {
    let d = Double(b)
    if d >= 1e12 { return String(format: "%.1fTB", d / 1e12) }
    if d >= 1e9 { return String(format: "%.1fGB", d / 1e9) }
    if d >= 1e6 { return String(format: "%.0fMB", d / 1e6) }
    return String(format: "%.0fKB", d / 1e3)
}

func formatRate(_ r: Double) -> String {
    if r >= 1e6 { return String(format: "%6.1f MB/s", r / 1e6) }
    return String(format: "%6.1f KB/s", r / 1e3)
}

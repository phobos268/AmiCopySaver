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
    private lazy var director = SoundDirector { FloppySoundEngine.shared.post($0) }
    /// Only one screen plays sound when several displays run the saver.
    private static weak var soundOwner: AmiCopyView?
    private var sheet: NSWindow?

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
        if !isPreview && Prefs.soundEnabled && Self.soundOwner == nil {
            Self.soundOwner = self
            FloppySoundEngine.shared.volume = Prefs.volume
            FloppySoundEngine.shared.start()
        }
    }

    override func stopAnimation() {
        super.stopAnimation()
        monitor.stop()
        if Self.soundOwner === self {
            FloppySoundEngine.shared.stop()
            Self.soundOwner = nil
        }
    }

    // MARK: Options

    override var hasConfigureSheet: Bool { true }
    override var configureSheet: NSWindow? {
        if let sheet { return sheet }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 170),
                         styleMask: [.titled], backing: .buffered, defer: true)
        w.title = "AmiCopy"
        let v = w.contentView!
        let title = NSTextField(labelWithString: "Geräusche des Diskettenlaufwerks")
        title.font = .boldSystemFont(ofSize: 13)
        title.frame = NSRect(x: 20, y: 128, width: 340, height: 20)
        let check = NSButton(checkboxWithTitle: "Laufwerksgeräusche abspielen", target: nil, action: nil)
        check.state = Prefs.soundEnabled ? .on : .off
        check.frame = NSRect(x: 20, y: 98, width: 340, height: 20)
        let label = NSTextField(labelWithString: "Lautstärke")
        label.frame = NSRect(x: 20, y: 66, width: 80, height: 20)
        let slider = NSSlider(value: Double(Prefs.volume), minValue: 0, maxValue: 1, target: nil, action: nil)
        slider.frame = NSRect(x: 105, y: 66, width: 255, height: 20)
        let ok = NSButton(title: "OK", target: self, action: #selector(closeSheet(_:)))
        ok.keyEquivalent = "\r"
        ok.frame = NSRect(x: 270, y: 16, width: 90, height: 30)
        check.identifier = NSUserInterfaceItemIdentifier("sound")
        slider.identifier = NSUserInterfaceItemIdentifier("volume")
        [title, check, label, slider, ok].forEach { v.addSubview($0) }
        sheet = w
        return w
    }

    @objc private func closeSheet(_ sender: NSButton) {
        guard let w = sender.window else { return }
        for sub in w.contentView?.subviews ?? [] {
            if sub.identifier?.rawValue == "sound", let b = sub as? NSButton { Prefs.soundEnabled = b.state == .on }
            if sub.identifier?.rawValue == "volume", let s = sub as? NSSlider { Prefs.volume = Float(s.doubleValue) }
        }
        FloppySoundEngine.shared.volume = Prefs.volume
        if let parent = w.sheetParent { parent.endSheet(w) } else { w.close() }
    }

    override func animateOneFrame() {
        let dt = animationTimeInterval
        time += dt
        sim.step(dt: dt)
        if Self.soundOwner === self { director.update(sim: sim, dt: dt) }
        needsDisplay = true
    }

    /// Advance the simulation without a run loop (used by the preview tool).
    @objc func simulate(seconds: Double) {
        monitor.start()
        var t = 0.0
        while t < seconds { sim.step(dt: 1.0 / 30.0); time += 1.0 / 30.0; t += 1.0 / 30.0 }
    }

    /// Render the drive sounds of a fresh copy run into a 16-bit WAV file (preview tool).
    @objc func renderSound(toWAV path: NSString, seconds: NSNumber) {
        let rate = 44_100.0, fps = 30.0
        let sim = CopySimulator()
        let synth = FloppySynth(sampleRate: rate)
        let dir = SoundDirector { synth.trigger($0) }
        let perFrame = Int(rate / fps)
        let frames = Int(seconds.doubleValue * fps)
        var buf = [Float](repeating: 0, count: perFrame)
        var pcm = Data(capacity: frames * perFrame * 2)
        for _ in 0..<frames {
            sim.step(dt: 1 / fps)
            dir.update(sim: sim, dt: 1 / fps)
            buf.withUnsafeMutableBufferPointer { synth.render($0.baseAddress!, frames: perFrame, volume: 0.8) }
            for x in buf {
                var v = Int16(max(-1, min(1, x)) * 32767).littleEndian
                withUnsafeBytes(of: &v) { pcm.append(contentsOf: $0) }
            }
        }
        var wav = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { wav.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + pcm.count))
        wav.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
        wav.append(contentsOf: Array("data".utf8)); u32(UInt32(pcm.count))
        wav.append(pcm)
        try? wav.write(to: URL(fileURLWithPath: path as String))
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

// MARK: - Preferences

enum Prefs {
    static let defaults: UserDefaults = ScreenSaverDefaults(forModuleWithName: "local.amicopy.screensaver") ?? .standard
    static var soundEnabled: Bool {
        get { defaults.object(forKey: "soundEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "soundEnabled"); defaults.synchronize() }
    }
    static var volume: Float {
        get { defaults.object(forKey: "soundVolume") as? Float ?? 0.6 }
        set { defaults.set(newValue, forKey: "soundVolume"); defaults.synchronize() }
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

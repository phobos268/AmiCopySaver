import AppKit

/// Colours of the black "classic copier" look.
enum XPal {
    static let bg = Pal.c(0x00, 0x00, 0x00)
    static let frameLight = Pal.c(0xEE, 0xEE, 0xEE)
    static let frame = Pal.c(0xAA, 0xAA, 0xAA)
    static let frameDark = Pal.c(0x55, 0x55, 0x55)
    static let label = Pal.c(0xBB, 0xBB, 0xBB)
    static let labelShadow = Pal.c(0x44, 0x44, 0x44)
    static let lineBlue = Pal.c(0x22, 0x66, 0xEE)
    static let arrowBlue = Pal.c(0x33, 0x88, 0xFF)
    static let value = Pal.c(0x22, 0xBB, 0x22)
    static let valueDim = Pal.c(0x11, 0x55, 0x11)
    static let releaseGreen = Pal.c(0x11, 0x66, 0x11)
    static let orange = Pal.c(0xFF, 0x77, 0x00)
    static let orangeDim = Pal.c(0x66, 0x22, 0x00)
    static let floppy = Pal.c(0x22, 0x44, 0xDD)
    static let floppyDark = Pal.c(0x10, 0x20, 0x88)
    static let floppyLight = Pal.c(0x66, 0x88, 0xFF)
}

/// Draws the screen into a low-res bitmap (flipped coordinates, y down).
/// The copier panel is 640 x 480 logical pixels, centred horizontally.
final class RetroRenderer {
    private var ctx: CGContext?
    private var logo: CGImage?
    private var w = 0, h = 0
    private var ox: CGFloat = 0

    private let font = NSFont(name: "Menlo-Bold", size: 10) ?? NSFont.monospacedSystemFont(ofSize: 10, weight: .bold)
    private let labelFont = NSFont(name: "Arial-BoldMT", size: 11) ?? NSFont.boldSystemFont(ofSize: 11)
    private let valueFont = NSFont(name: "Menlo-Bold", size: 17) ?? NSFont.monospacedSystemFont(ofSize: 17, weight: .heavy)
    private let midFont = NSFont(name: "Menlo-Bold", size: 14) ?? NSFont.monospacedSystemFont(ofSize: 14, weight: .heavy)
    private let creditFont = NSFont(name: "ArialRoundedMTBold", size: 13) ?? NSFont.boldSystemFont(ofSize: 13)
    private lazy var cw: CGFloat = ("M" as NSString).size(withAttributes: [.font: font]).width
    private lazy var vw: CGFloat = ("M" as NSString).size(withAttributes: [.font: valueFont]).width

    func render(width: Int, height: Int, sim: CopySimulator, stats: SystemSnapshot, time: Double) -> CGImage? {
        if ctx == nil || w != width || h != height {
            w = width; h = height
            ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            ctx?.translateBy(x: 0, y: CGFloat(h))
            ctx?.scaleBy(x: 1, y: -1)
        }
        if logo == nil { logo = Self.makeMetalLogo(text: "AMI-COPY", width: 360, height: 70) }
        guard let ctx else { return nil }
        ox = floor(CGFloat(w - 640) / 2)
        ctx.setShouldAntialias(false)
        ctx.setAllowsFontSmoothing(false)
        ctx.setShouldSmoothFonts(false)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)

        fill(0, 0, CGFloat(w), CGFloat(h), XPal.bg)
        drawHeader(stats: stats, time: time)
        drawControlPanel(sim: sim, time: time)
        drawDrives(sim: sim, time: time)
        drawGrid(x: ox + 264, title: "UPPER SIDE", head: 0, sim: sim, time: time)
        drawGrid(x: ox + 452, title: "LOWER SIDE", head: 1, sim: sim, time: time)
        text("RELEASE V1.0 / 05/12/26", ox + 466, 350, XPal.releaseGreen)
        drawMonitorPanel(s: stats, time: time)
        drawMessageBox(sim: sim, time: time)

        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    // MARK: Primitives

    private func fill(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: CGColor) {
        ctx!.setFillColor(c)
        ctx!.fill(CGRect(x: x, y: y, width: w, height: h))
    }

    private func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: CGColor) {
        ctx!.setFillColor(c)
        ctx!.fillEllipse(in: CGRect(x: x, y: y, width: w, height: h))
    }

    private func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ c: CGColor, font f: NSFont? = nil) {
        let attrs: [NSAttributedString.Key: Any] = [.font: f ?? font, .foregroundColor: NSColor(cgColor: c)!]
        (s as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: attrs)
    }

    private func size(_ s: String, _ f: NSFont? = nil) -> CGSize {
        (s as NSString).size(withAttributes: [.font: f ?? font])
    }

    /// Grey embossed label like the original's menu captions.
    private func emboss(_ s: String, _ x: CGFloat, _ y: CGFloat, font f: NSFont? = nil, color: CGColor = XPal.label) {
        text(s, x + 1, y + 1, XPal.labelShadow, font: f ?? labelFont)
        text(s, x, y, color, font: f ?? labelFont)
    }

    private func embossCentered(_ s: String, _ cx: CGFloat, _ y: CGFloat) {
        emboss(s, floor(cx - size(s, labelFont).width / 2), y)
    }

    /// Light grey double frame (raised).
    private func frame(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        fill(x, y, w, 3, XPal.frame); fill(x, y + h - 3, w, 3, XPal.frame)
        fill(x, y, 3, h, XPal.frame); fill(x + w - 3, y, 3, h, XPal.frame)
        fill(x, y, w, 1, XPal.frameLight); fill(x, y, 1, h, XPal.frameLight)
        fill(x + 2, y + h - 3, w - 4, 1, XPal.frameLight); fill(x + w - 3, y + 2, 1, h - 4, XPal.frameLight)
        fill(x, y + h - 1, w, 1, XPal.frameDark); fill(x + w - 1, y, 1, h, XPal.frameDark)
        fill(x + 2, y + 2, w - 4, 1, XPal.frameDark); fill(x + 2, y + 2, 1, h - 4, XPal.frameDark)
    }

    /// Orange glowing bullet.
    private func bullet(_ x: CGFloat, _ y: CGFloat, lit: Bool = true) {
        oval(x, y, 9, 9, lit ? Pal.c(0xCC, 0x44, 0x00) : Pal.c(0x44, 0x22, 0x00))
        oval(x + 1, y + 1, 6, 6, lit ? Pal.c(0xFF, 0xAA, 0x00) : Pal.c(0x66, 0x33, 0x00))
        fill(x + 2, y + 2, 2, 2, lit ? Pal.c(0xFF, 0xFF, 0xAA) : Pal.c(0x88, 0x55, 0x22))
    }

    private func triangle(_ x: CGFloat, _ y: CGFloat, up: Bool, _ c: CGColor) {
        for i in 0..<5 {
            let row = up ? y + CGFloat(i) : y + CGFloat(4 - i)
            fill(x + 4 - CGFloat(i), row, CGFloat(1 + 2 * i), 1, c)
        }
    }

    /// Rounded metal stud used for the riveted border boxes.
    private func stud(_ x: CGFloat, _ y: CGFloat) {
        fill(x, y + 1, 9, 7, Pal.c(0x55, 0x55, 0x55)); fill(x + 1, y, 7, 9, Pal.c(0x55, 0x55, 0x55))
        fill(x + 1, y + 1, 7, 7, Pal.c(0x99, 0x99, 0x99))
        fill(x + 2, y + 2, 4, 4, Pal.c(0xCC, 0xCC, 0xCC))
        fill(x + 2, y + 2, 2, 2, Pal.white)
        fill(x + 2, y + 7, 6, 1, Pal.c(0x33, 0x33, 0x33)); fill(x + 7, y + 2, 1, 6, Pal.c(0x33, 0x33, 0x33))
    }

    private func studBox(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        let n = Int((w - 9) / 11)
        let sx = (w - 9 - CGFloat(n) * 11) / 2
        for i in 0...n { stud(x + sx + CGFloat(i) * 11, y); stud(x + sx + CGFloat(i) * 11, y + h - 9) }
        let m = Int((h - 9) / 11)
        let sy = (h - 9 - CGFloat(m) * 11) / 2
        for j in 1..<m { stud(x, y + sy + CGFloat(j) * 11); stud(x + w - 9, y + sy + CGFloat(j) * 11) }
    }

    // MARK: Metal logo (built once)

    static func makeMetalLogo(text: String, width: Int, height: Int) -> CGImage? {
        // 1) glyph mask
        guard let mctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        mctx.setShouldAntialias(false)
        mctx.setFillColor(gray: 0, alpha: 1); mctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let base = NSFont(name: "ArialRoundedMTBold", size: 100) ?? NSFont.boldSystemFont(ofSize: 100)
        let attrsProbe: [NSAttributedString.Key: Any] = [.font: base]
        let probe = (text as NSString).size(withAttributes: attrsProbe)
        let scale = min(CGFloat(width - 8) / probe.width, CGFloat(height + 14) / probe.height)
        let f = NSFont(name: base.fontName, size: 100 * scale) ?? base
        let attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: NSColor.white]
        let sz = (text as NSString).size(withAttributes: attrs)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: mctx, flipped: false)
        (text as NSString).draw(at: CGPoint(x: (CGFloat(width) - sz.width) / 2, y: (CGFloat(height) - sz.height) / 2 + 2 + f.descender * -0.2),
                                withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        guard let mdata = mctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        // CG bitmap rows are bottom-up relative to drawing; read with flip
        func inside(_ x: Int, _ y: Int) -> Bool {
            guard x >= 0, y >= 0, x < width, y < height else { return false }
            return mdata[(height - 1 - y) * width + x] > 127
        }

        // 2) compose metal
        guard let out = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let o = out.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let levels: [UInt8] = [0x55, 0x77, 0x99, 0xBB, 0xDD, 0xFF]
        for y in 0..<height {
            for x in 0..<width {
                var c: (UInt8, UInt8, UInt8)
                if inside(x, y) {
                    let edge = !inside(x - 1, y) || !inside(x + 1, y) || !inside(x, y - 1) || !inside(x, y + 1)
                    if edge {
                        c = (0x11, 0x11, 0x11)
                    } else if !inside(x - 2, y - 2) || !inside(x - 3, y - 1) {
                        c = (0xFF, 0xFF, 0xFF)               // highlight
                    } else if !inside(x + 2, y + 2) || !inside(x + 3, y + 1) {
                        c = (0x44, 0x44, 0x4C)               // shadow
                    } else {
                        // brushed metal bands
                        let v = 0.5 + 0.45 * sin(Double(x) * 0.09 - Double(y) * 0.16)
                            + ((x + y) % 2 == 0 ? 0.06 : -0.06)
                        let l = levels[max(0, min(levels.count - 1, Int(v * Double(levels.count))))]
                        c = (l, l, UInt8(min(255, Int(l) + 8)))
                    }
                } else {
                    // dotted dark background
                    c = (x % 2 == 0 && y % 2 == 0) ? (0x3A, 0x3A, 0x3A) : (0x0C, 0x0C, 0x0C)
                    // drop shadow
                    if inside(x - 3, y - 3) { c = (0x00, 0x00, 0x00) }
                }
                let i = ((height - 1 - y) * width + x) * 4
                o[i] = c.0; o[i + 1] = c.1; o[i + 2] = c.2; o[i + 3] = 255
            }
        }
        // 3) rivets on the letters
        out.setShouldAntialias(false)
        var ry = 10
        while ry < height - 6 {
            var rx = 10 + (ry / 16 % 2) * 9
            while rx < width - 6 {
                var ok = true
                for dy in -3...3 where ok { for dx in -3...3 where !inside(rx + dx, ry + dy) { ok = false; break } }
                if ok {
                    let fy = CGFloat(height - 1 - ry)    // context is bottom-up
                    out.setFillColor(CGColor(gray: 0.2, alpha: 1)); out.fillEllipse(in: CGRect(x: CGFloat(rx) - 3, y: fy - 3, width: 7, height: 7))
                    out.setFillColor(CGColor(gray: 0.75, alpha: 1)); out.fillEllipse(in: CGRect(x: CGFloat(rx) - 3, y: fy - 2, width: 5, height: 5))
                    out.setFillColor(CGColor(gray: 1, alpha: 1)); out.fill(CGRect(x: CGFloat(rx) - 2, y: fy, width: 2, height: 2))
                }
                rx += 18
            }
            ry += 16
        }
        return out.makeImage()
    }

    // MARK: Header

    private func drawHeader(stats: SystemSnapshot, time: Double) {
        // left riveted box with credits
        studBox(ox + 4, 2, 132, 84)
        emboss("\u{00A9} 2026 by", ox + 22, 20, font: creditFont)
        emboss("RETRO SOFT", ox + 22, 42, font: creditFont)

        // centre logo
        fill(ox + 138, 2, 364, 76, Pal.c(0x88, 0x88, 0x88))
        if let logo {
            ctx!.saveGState()
            ctx!.translateBy(x: 0, y: 4 + 70); ctx!.scaleBy(x: 1, y: -1)
            ctx!.draw(logo, in: CGRect(x: ox + 140, y: 0, width: 360, height: 70))
            ctx!.restoreGState()
        }
        // banner
        let banner = "SCREEN SAVER PROFESSIONAL"
        let bw = size(banner).width + 16
        let bx = floor(ox + 320 - bw / 2)
        fill(bx, 70, bw, 16, Pal.c(0x66, 0x66, 0x66))
        fill(bx + 1, 71, bw - 2, 14, Pal.c(0x22, 0x22, 0x22))
        text(banner, bx + 9, 72, Pal.c(0x88, 0x22, 0x00))
        text(banner, bx + 8, 71, XPal.orange)
        fill(bx + 8, 77, bw - 16, 1, Pal.c(0x22, 0x22, 0x22))   // two-tone stripe through the letters
        // right riveted box: live clock instead of the author credits
        studBox(ox + 504, 2, 132, 84)
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        let clock = df.string(from: Date())
        df.dateFormat = "dd.MM.yyyy"
        let date = df.string(from: Date())
        let cx = ox + 570
        emboss(clock, floor(cx - size(clock, creditFont).width / 2), 18, font: creditFont)
        emboss(date, floor(cx - size(date, creditFont).width / 2), 38, font: creditFont)
        let up = Int(stats.uptime)
        let upStr = String(format: "UP %dd %02d:%02d", up / 86400, (up % 86400) / 3600, (up % 3600) / 60)
        text(upStr, floor(cx - size(upStr).width / 2), 58, XPal.label)
    }

    // MARK: Control panel (MODE / START / END ...)

    private func drawControlPanel(sim: CopySimulator, time: Double) {
        let y: CGFloat = 92
        frame(ox + 6, y, 628, 72)
        // GO / STOP column
        fill(ox + 34, y + 3, 1, 66, XPal.frame)
        let running = sim.phase != .insertDisk && sim.phase != .done
        let go = running ? XPal.value : XPal.valueDim
        let stop = running ? XPal.orangeDim : XPal.orange
        bullet(ox + 11, y + 6, lit: running)
        text("G", ox + 12, y + 18, go, font: midFont)
        text("O", ox + 12, y + 34, go, font: midFont)
        bullet(ox + 11, y + 54, lit: running)
        for (i, ch) in "STOP".enumerated() { text(String(ch), ox + 23, y + 3 + CGFloat(i) * 16, stop, font: midFont) }

        // captions
        let caps: [(String, CGFloat, Bool)] = [("MODE", 40, true), ("DEF", 166, true), ("LIST", 232, true),
                                               ("START", 314, false), ("END", 402, false), ("NAME", 452, true),
                                               ("SIDE", 518, true), ("SYNC", 580, true)]
        for (name, x, dot) in caps {
            if dot { bullet(ox + x, y + 7); emboss(name, ox + x + 12, y + 3) }
            else { emboss(name, ox + x, y + 3) }
        }
        fill(ox + 38, y + 21, 592, 2, XPal.lineBlue)

        // values
        let vy = y + 34
        text("DOSCOPY+", ox + 40, vy, XPal.value, font: valueFont)
        func field(_ s: String, _ x: CGFloat) {
            text(s, ox + x, vy, XPal.value, font: valueFont)
            for d in 0..<s.count {
                let ax = ox + x + CGFloat(d) * vw + (vw - 9) / 2
                triangle(ax, vy - 7, up: true, XPal.arrowBlue)
                triangle(ax, vy + 21, up: false, XPal.arrowBlue)
            }
        }
        field("00", 314); field("0", 356)
        field("79", 402); field("1", 444)
        text("BOTH", ox + 470, vy, XPal.value, font: valueFont)
        field("4489", 568)
        // current cylinder, small, under DEF/LIST
        let cyl = String(format: "CYL %02d  HEAD %d", sim.currentCylinder, sim.currentHead)
        text(running ? cyl : "", ox + 166, vy + 4, XPal.valueDim)
    }

    // MARK: Drives

    private func drawDrives(sim: CopySimulator, time: Double) {
        let top: CGFloat = 170
        embossCentered("SOURCE DRIVE", ox + 136, top)
        fill(ox + 6, top + 15, 254, 2, XPal.lineBlue)
        fill(ox + 6, 332, 254, 2, XPal.lineBlue)
        embossCentered("TARGET DRIVES", ox + 136, 336)

        let act = sim.driveActivity
        let blink = Int(time * 12) % 2 == 0
        let xs: [CGFloat] = [14, 76, 138, 200]
        // source bulb above DRIVE 0
        drawBulb(ox + xs[0] + 16, 192, lit: act[0] ? (blink ? .white : .yellow) : .off, letter: nil)
        // target bulbs below DRIVE 1 + 2
        for i in [1, 2] {
            let state: BulbState
            if sim.phase == .writing && act[i] { state = .orange }
            else if sim.phase == .verifying && act[i] { state = blink ? .orange : .dimOrange }
            else { state = .dimOrange }
            drawBulb(ox + xs[i] + 16, 290, lit: state, letter: sim.phase == .verifying ? "V" : (sim.phase == .writing ? "W" : nil), upsideDown: true)
        }
        for (i, x) in xs.enumerated() {
            drawFloppy(ox + x, 234, number: i, busy: i < act.count && act[i])
        }
        drawPointer(ox + 92 + CGFloat(sin(time * 0.3) * 30), 198 + CGFloat(cos(time * 0.23) * 6))
    }

    enum BulbState { case off, white, yellow, orange, dimOrange }

    private func drawBulb(_ x: CGFloat, _ y: CGFloat, lit: BulbState, letter: String?, upsideDown: Bool = false) {
        let glass: (CGColor, CGColor) = {
            switch lit {
            case .off: return (Pal.c(0x88, 0x88, 0x88), Pal.c(0xDD, 0xDD, 0xDD))
            case .white: return (Pal.c(0xFF, 0xFF, 0xAA), Pal.white)
            case .yellow: return (Pal.c(0xFF, 0xCC, 0x00), Pal.c(0xFF, 0xFF, 0x88))
            case .orange: return (Pal.c(0xFF, 0x66, 0x00), Pal.c(0xFF, 0xDD, 0x44))
            case .dimOrange: return (Pal.c(0x88, 0x33, 0x00), Pal.c(0xAA, 0x55, 0x22))
            }
        }()
        let gy = upsideDown ? y + 12 : y          // glass position
        let by = upsideDown ? y : y + 22          // screw base
        // glow
        if lit == .white || lit == .yellow || lit == .orange {
            oval(x - 4, gy - 4, 30, 30, Pal.c(0x33, 0x22, 0x00))
        }
        oval(x, gy, 22, 24, glass.0)
        oval(x + 4, gy + 3, 9, 10, glass.1)
        fill(x + 6, gy + 5, 3, 3, Pal.white)
        // screw base
        for i in 0..<4 {
            fill(x + 5, by + CGFloat(i) * 3, 12, 2, Pal.c(0xBB, 0xBB, 0xBB))
            fill(x + 5, by + CGFloat(i) * 3 + 2, 12, 1, Pal.c(0x55, 0x55, 0x55))
        }
        if let letter {
            text(letter, x + 7, gy + 5, Pal.c(0x66, 0x00, 0x00), font: midFont)
        }
    }

    private func drawFloppy(_ x: CGFloat, _ y: CGFloat, number: Int, busy: Bool) {
        let w: CGFloat = 52, h: CGFloat = 52
        fill(x, y, w, h, XPal.floppy)
        fill(x, y, w, 1, XPal.floppyLight); fill(x, y, 1, h, XPal.floppyLight)
        fill(x + w - 2, y, 2, h, XPal.floppyDark); fill(x, y + h - 2, w, 2, XPal.floppyDark)
        fill(x + w - 5, y + 2, 3, 4, XPal.bg)                         // write-protect notch
        // label with green top stripe
        fill(x + 5, y + 1, w - 12, 4, Pal.c(0x22, 0xAA, 0x22))
        fill(x + 5, y + 5, w - 12, 24, Pal.c(0xDD, 0xDD, 0xDD))
        let d = "DRIVE", n = "\(number)"
        text(d, floor(x + 5 + (w - 12 - size(d).width) / 2), y + 5, Pal.c(0x66, 0x66, 0x77))
        text(n, floor(x + 5 + (w - 12 - size(n).width) / 2), y + 15, Pal.c(0x66, 0x66, 0x77))
        // striped metal shutter
        let sx = x + 12, sy = y + 33, sw: CGFloat = 26, sh: CGFloat = 17
        fill(sx, sy, sw, sh, Pal.c(0xCC, 0xCC, 0xCC))
        for i in stride(from: -sh, to: sw, by: 5) {
            for j in 0..<Int(sh) {
                let px = sx + i + CGFloat(j)
                if px >= sx && px < sx + sw - 1 { fill(px, sy + sh - 1 - CGFloat(j), 2, 1, Pal.c(0x66, 0x66, 0x66)) }
            }
        }
        fill(sx + 3, sy + 3, 4, sh - 6, busy ? Pal.c(0x00, 0x00, 0x66) : XPal.floppyDark)   // slot
    }

    /// Small blue mouse pointer, drawn pixel by pixel.
    private func drawPointer(_ x: CGFloat, _ y: CGFloat) {
        let shape = [
            "11.........",
            "1221.......",
            ".12221.....",
            ".1222221...",
            "..12222221.",
            "..1222221..",
            "...122221..",
            "...1221221.",
            "....11.1221",
            ".......1221",
            "........11.",
        ]
        let x = floor(x), y = floor(y)
        for (r, row) in shape.enumerated() {
            for (c, ch) in row.enumerated() {
                if ch == "1" { fill(x + CGFloat(c) * 2, y + CGFloat(r) * 2, 2, 2, Pal.c(0x00, 0x22, 0x88)) }
                if ch == "2" { fill(x + CGFloat(c) * 2, y + CGFloat(r) * 2, 2, 2, XPal.arrowBlue) }
            }
        }
    }

    // MARK: Track grids

    private func drawGrid(x: CGFloat, title: String, head: Int, sim: CopySimulator, time: Double) {
        let top: CGFloat = 170
        embossCentered(title, x + 100, top)
        fill(x - 2, top + 15, 186, 2, XPal.lineBlue)
        let cell: CGFloat = 16
        let gx = x + 18, gy: CGFloat = 202
        for c in 0..<10 { emboss("\(c)", gx + CGFloat(c) * cell + 4, 188, font: font) }
        for r in 0..<9 { emboss("\(r)", x + 4, gy + CGFloat(r) * cell + 2, font: font) }

        let blink = Int(time * 10) % 2 == 0
        for r in 0..<9 {
            for c in 0..<10 {
                let cyl = r * 10 + c
                guard cyl < CopySimulator.cylinders else { continue }
                let t = cyl * 2 + head
                let state = sim.tracks[t]
                let code = sim.errorCodes[t]
                let cx = gx + CGFloat(c) * cell, cy = gy + CGFloat(r) * cell
                var ch = "", fg = Pal.white, bg: CGColor? = nil
                switch state {
                case .empty: break
                case .reading: ch = "R"; fg = Pal.black; bg = blink ? Pal.yellow : Pal.white
                case .read: ch = "R"; fg = Pal.yellow
                case .writing: ch = "W"; fg = Pal.black; bg = blink ? XPal.orange : Pal.white
                case .written: ch = "W"; fg = XPal.orange
                case .verifying: ch = "V"; fg = Pal.black; bg = blink ? Pal.cyan : Pal.white
                case .ok: ch = code > 0 ? "\(code)" : "0"; fg = code > 0 ? Pal.red : XPal.value
                case .error: ch = "\(code)"; fg = Pal.white; bg = blink ? Pal.red : Pal.c(0x80, 0x00, 0x00)
                }
                if state != .ok && state != .error && code > 0 { fg = Pal.red; ch = "\(code)" }
                if let bg { fill(cx + 1, cy + 1, cell - 1, cell - 1, bg) }
                if !ch.isEmpty { text(ch, cx + 5, cy + 2, fg) }
            }
        }
        // grid lines with the original's light fall-off (bright top/right, dim bottom/left)
        func shade(_ fx: Double, _ fy: Double) -> CGColor {
            let v = 0.35 + 0.65 * max(1 - fy, fx)
            let g = Int(min(1, v) * 255)
            return Pal.c(g, g, g)
        }
        for c in 0...10 {
            for r in 0..<9 {
                fill(gx + CGFloat(c) * cell, gy + CGFloat(r) * cell, 1, cell + 1, shade(Double(c) / 10, Double(r) / 8))
            }
        }
        for r in 0...9 {
            for c in 0..<10 {
                fill(gx + CGFloat(c) * cell, gy + CGFloat(r) * cell, cell + 1, 1, shade(Double(c) / 9, Double(r) / 9))
            }
        }
    }

    // MARK: System monitor panel (same style as the control panel)

    private func drawMonitorPanel(s: SystemSnapshot, time: Double) {
        let y: CGFloat = 364
        frame(ox + 6, y, 628, 72)
        // per-core bars in the left column (where GO/STOP sits above)
        fill(ox + 34, y + 3, 1, 66, XPal.frame)
        if !s.cores.isEmpty {
            let n = min(s.cores.count, 24)
            let cols = n > 12 ? 2 : 1
            let perCol = (n + cols - 1) / cols
            let bh: CGFloat = floor(62 / CGFloat(perCol))
            for i in 0..<n {
                let col = i / perCol, row = i % perCol
                let bx = ox + 10 + CGFloat(col) * 12
                let by = y + 5 + CGFloat(row) * bh
                fill(bx, by, 10, max(1, bh - 1), XPal.valueDim)
                fill(bx, by, max(1, CGFloat(s.cores[i]) * 10), max(1, bh - 1), loadColor(s.cores[i]))
            }
        }

        let vol = s.volumes.isEmpty ? nil : s.volumes[Int(time / 6) % s.volumes.count]
        let volIdx = s.volumes.isEmpty ? 0 : Int(time / 6) % s.volumes.count
        struct Col { let cap: String; let val: String; let color: CGColor; let frac: Double; let sub: String; var unit: String = "" }
        func t(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "--.-" }
        func tc(_ v: Double?) -> CGColor { v.map { tempColor($0) } ?? XPal.valueDim }
        func tf(_ v: Double?) -> Double { v.map { ($0 - 20) / 80 } ?? 0 }
        func ts(_ v: Double?) -> String { guard let v else { return "N/A" }; return v > 85 ? "HOT" : (v > 65 ? "WARM" : "COOL") }
        func num(_ v: Double) -> String { v >= 1000 ? String(format: "%.0f", v) : (v >= 100 ? String(format: "%.0f", v) : String(format: "%.1f", v)) }
        let memFrac = s.memTotal > 0 ? Double(s.memUsed) / Double(s.memTotal) : 0
        let fan = s.fans.first
        let cols: [Col] = [
            Col(cap: "CPU", val: String(format: "%d%%", Int(s.cpuTotal * 100)), color: loadColor(s.cpuTotal), frac: s.cpuTotal,
                sub: String(s.cpuName.prefix(10)), unit: ""),
            Col(cap: "CPU", val: t(s.cpuTemp), color: tc(s.cpuTemp), frac: tf(s.cpuTemp), sub: ts(s.cpuTemp), unit: "\u{00B0}C"),
            Col(cap: "GPU", val: t(s.gpuTemp), color: tc(s.gpuTemp), frac: tf(s.gpuTemp), sub: ts(s.gpuTemp), unit: "\u{00B0}C"),
            Col(cap: "SSD", val: t(s.ssdTemp), color: tc(s.ssdTemp), frac: tf(s.ssdTemp), sub: ts(s.ssdTemp), unit: "\u{00B0}C"),
            Col(cap: "RAM", val: num(Double(s.memUsed) / 1e9), color: XPal.value, frac: memFrac,
                sub: "OF " + shortBytes(Int64(s.memTotal)), unit: "GB"),
            Col(cap: "FAN", val: fan.map { String(format: "%.0f", $0) } ?? "----", color: XPal.value,
                frac: fan.map { $0 / 6000 } ?? 0, sub: s.fans.count > 1 ? String(format: "%.0f RPM", s.fans[1]) : "RPM", unit: ""),
            Col(cap: "DH\(volIdx):", val: vol.map { num(Double($0.free) / 1e9) } ?? "---", color: XPal.value,
                frac: vol.map { $0.total > 0 ? 1 - Double($0.free) / Double($0.total) : 0 } ?? 0,
                sub: String((vol?.name ?? "").prefix(10)), unit: "GB"),
            Col(cap: "NET", val: num(s.netIn / 1e3), color: XPal.value, frac: min(1, s.netIn / 10_000_000),
                sub: "UP " + shortRate(s.netOut), unit: "KB"),
        ]
        let colW: CGFloat = 74
        for (i, c) in cols.enumerated() {
            let cx = ox + 40 + CGFloat(i) * colW
            bullet(cx, y + 7)
            emboss(c.cap, cx + 12, y + 3)
            text(c.val, cx, y + 27, c.color, font: valueFont)
            if !c.unit.isEmpty { text(c.unit, cx + CGFloat(c.val.count) * vw + 2, y + 33, XPal.label) }
            fill(cx, y + 50, colW - 10, 3, Pal.c(0x00, 0x11, 0x33))
            fill(cx, y + 50, (colW - 10) * CGFloat(max(0, min(1, c.frac))), 3, XPal.arrowBlue)
            text(c.sub, cx, y + 55, XPal.label)
        }
        fill(ox + 38, y + 21, 592, 2, XPal.lineBlue)
    }

    private func shortBytes(_ b: Int64) -> String {
        let d = Double(b)
        if d >= 1e12 { return String(format: "%.1fT", d / 1e12) }
        if d >= 1e9 { return String(format: d >= 1e11 ? "%.0fG" : "%.1fG", d / 1e9) }
        return String(format: "%.0fM", d / 1e6)
    }

    private func shortRate(_ r: Double) -> String {
        if r >= 1e6 { return String(format: "%.1fM", r / 1e6) }
        return String(format: r >= 1e5 ? "%.0fK" : "%.1fK", r / 1e3)
    }

    private func loadColor(_ v: Double) -> CGColor { v > 0.85 ? Pal.red : (v > 0.6 ? XPal.orange : (v > 0.3 ? Pal.yellow : XPal.value)) }
    private func tempColor(_ t: Double) -> CGColor { t > 85 ? Pal.red : (t > 70 ? XPal.orange : (t > 55 ? Pal.yellow : XPal.value)) }

    // MARK: Message box

    private let marqueeText =
        "   *** AMI-COPY SCREEN SAVER ***   Copying everything that does not run away fast enough since 1988 ...   "
        + "Always write-protect your source disks!   "
        + "Greetings to all Amiga fans, trackers and pixel artists out there ...   "
        + "Move the mouse to return to the 21st century.   "

    private func drawMessageBox(sim: CopySimulator, time: Double) {
        let y: CGFloat = 440
        frame(ox + 2, y, 636, 38)
        fill(ox + 5, y + 3, 630, 32, XPal.bg)
        // line 1: copier message + current file
        let blink = Int(time * 2) % 2 == 0
        var msg = sim.message
        if sim.phase == .insertDisk && !blink { msg = "" }
        text(String(msg.prefix(56)), ox + 10, y + 4, XPal.value)
        if let f = sim.currentFile, sim.phase == .writing || sim.phase == .verifying || sim.phase == .reading {
            let name = String(f.name.suffix(20))
            text(name, ox + 630 - 21 * cw - 54, y + 4, XPal.label)
            fill(ox + 630 - 50, y + 8, 44, 6, Pal.c(0x00, 0x11, 0x33))
            fill(ox + 630 - 50, y + 8, 44 * CGFloat(sim.currentFileProgress), 6, XPal.arrowBlue)
        } else if sim.phase == .done {
            text("Disks copied: \(sim.disksCopied)", ox + 630 - 17 * cw, y + 4, XPal.orange)
        }
        // line 2: scroller (clipped to the box)
        ctx!.saveGState()
        ctx!.clip(to: CGRect(x: ox + 6, y: y + 18, width: 628, height: 16))
        let chars = Array(marqueeText)
        let total = CGFloat(chars.count) * cw
        let offset = CGFloat((time * 60).truncatingRemainder(dividingBy: Double(total)))
        var x = ox + 6 - offset
        var idx = 0
        while x < ox + 636 {
            if x > ox + 6 - cw {
                let wave = sin(Double(x) / 30 + time * 4) * 1.5
                let c = (idx / 4) % 2 == 0 ? XPal.orange : Pal.yellow
                text(String(chars[idx % chars.count]), x, y + 19 + CGFloat(wave), c)
            }
            x += cw
            idx += 1
        }
        ctx!.restoreGState()
    }
}

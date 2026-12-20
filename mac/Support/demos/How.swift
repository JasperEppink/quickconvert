import AppKit

/// "How it works", on a small desktop: drag a file from Finder to the side of the screen and
/// drop it on an action; or on "More options…", for the panel; or click ⇄ and choose a file.
enum How {
    static var size = CGSize(width: 760, height: 560) // the tour has a wider desktop, and a dark one
    static var dark = false
    static let length = 13.6
    static let ui: CGFloat = 0.8 // size of the app's screens here

    struct File { var thumb: String; var name: String; var symbol = "" }
    static let files = [File(thumb: "sunset", name: "sunset.jpg"), File(thumb: "page1", name: "scan.pdf"),
                        File(thumb: "", name: "interview.m4a", symbol: "waveform")]

    // MARK: The Finder window
    static let window = CGRect(x: 26, y: 74, width: 408, height: 322)
    static func spot(_ i: Int) -> CGPoint { CGPoint(x: window.minX + 54 + CGFloat(i % 4) * 100, y: window.minY + 92 + CGFloat(i / 4) * 130) }

    static func icon(_ f: File, at p: CGPoint, alpha: Double = 1, grow: CGFloat = 1) {
        let i = sprite("icon " + f.thumb + f.symbol, CGSize(width: 76, height: 76), pad: 10, scale: 4) { r in
            cg.saveGState(); shadow(1.5, 5, NSColor(white: 0, alpha: 0.3)); NSColor.white.setFill()
            if f.thumb.isEmpty {
                let d = CGRect(x: r.midX - 25, y: r.midY - 33, width: 50, height: 66)
                rounded(d, 5).fill(); cg.restoreGState(); symbol(f.symbol, CGPoint(x: d.midX, y: d.midY), size: 22, color: rgb(0x8A8FA8))
            } else {
                let i = image("thumbs/" + f.thumb), k = 66 / max(i.size.width, i.size.height)
                let d = CGRect(x: r.midX - i.size.width * k / 2, y: r.midY - i.size.height * k / 2, width: i.size.width * k, height: i.size.height * k)
                rounded(d.insetBy(dx: -2, dy: -2), 2.5).fill(); cg.restoreGState(); paint(i, d)
            }
        }
        put(i, p, scale: grow, alpha: alpha)
    }
    static func file(_ f: File, at p: CGPoint, alpha: Double = 1, grow: CGFloat = 1, selected: Bool = false) {
        faded(alpha) {
            if selected { NSColor(white: 0, alpha: 0.09).setFill(); rounded(CGRect(x: p.x - 40, y: p.y - 40, width: 80, height: 80), 7).fill() }
            icon(f, at: p, grow: grow)
            // A long name takes two lines, as in Finder.
            func width(_ s: String) -> CGFloat { styled(s, 11, .medium, ink).size().width }
            let lines = width(f.name) > 88 ? f.name.split(separator: " ", maxSplits: 1).map { String($0) } : [f.name]
            for (i, line) in lines.enumerated() {
                let c = CGPoint(x: p.x, y: p.y + 51 + 14 * CGFloat(i)), w = width(line)
                if selected { blue.setFill(); rounded(CGRect(x: c.x - w / 2 - 5, y: c.y - 8, width: w + 10, height: 16), 4).fill() }
                text(line, center: c, size: 11, color: selected ? .white : ink)
            }
        }
    }
    static func lights(_ r: CGRect) {
        for (i, c) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
            rgb(c).setFill(); NSBezierPath(ovalIn: CGRect(x: r.minX + 14 + CGFloat(i) * 18, y: r.minY + 13, width: 11, height: 11)).fill()
        }
    }

    // MARK: The panel
    static let panelX = size.width - 364 * ui - 14, panelY: CGFloat = 30
    static let menuIcon = CGPoint(x: size.width - 78, y: 12)
    static func inPanel(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: panelX + x * ui, y: panelY + y * ui) }
    /// Each screen fades in over the one before it.
    static func panel(_ t: Double, _ screens: [(at: Double, name: String)], appear: Double) {
        guard appear > 0, let now = screens.lastIndex(where: { $0.at <= t }) else { return }
        let k = ui / 2, cur = image("shots/" + screens[now].name), v = now == 0 ? 1 : ramp(t, screens[now].at, 0.12)
        let prev = now > 0 ? image("shots/" + screens[now - 1].name) : cur
        let w = cur.size.width * k, h = mix(prev.size.height * k, cur.size.height * k, v)
        faded(appear) {
            let r = CGRect(x: panelX, y: panelY - 10 * CGFloat(1 - appear), width: w, height: h)
            plate(r, 24 * ui)
            cg.saveGState(); rounded(r, 24 * ui).addClip()
            if v < 1 { paint(prev, CGRect(x: r.minX, y: r.minY, width: w, height: prev.size.height * k), 1 - v) }
            paint(cur, CGRect(x: r.minX, y: r.minY, width: w, height: cur.size.height * k), v)
            cg.restoreGState()
        }
    }

    // MARK: Choosing a file
    static let chooser = CGRect(x: 92, y: 150, width: 300, height: 189)
    static func row(_ i: Int) -> CGRect { CGRect(x: chooser.minX + 12, y: chooser.minY + 44 + CGFloat(i) * 29, width: chooser.width - 24, height: 27) }
    static let open = CGRect(x: chooser.maxX - 78, y: chooser.maxY - 40, width: 64, height: 26)
    static func choose(_ appear: Double, selected: Bool) {
        faded(appear) {
            cg.translateBy(x: 0, y: -12 * CGFloat(1 - appear))
            plate(chooser, 14)
            text("Choose a file", center: CGPoint(x: chooser.midX, y: chooser.minY + 22), size: 12.5, weight: .semibold)
            for (i, f) in files.enumerated() {
                let r = row(i), on = selected && i == 1
                if on { blue.setFill(); rounded(r, 6).fill() } else if i % 2 == 0 { NSColor(white: 0, alpha: 0.03).setFill(); rounded(r, 6).fill() }
                icon(f, at: CGPoint(x: r.minX + 18, y: r.midY), grow: 0.3)
                text(f.name, left: CGPoint(x: r.minX + 36, y: r.midY), color: on ? .white : ink)
            }
            (selected ? blue : blue.withAlphaComponent(0.35)).setFill(); rounded(open, 13).fill()
            text("Open", center: CGPoint(x: open.midX, y: open.midY), size: 12.5, weight: .semibold, color: .white)
        }
    }

    static func caption(_ s: String, _ alpha: Double) {
        guard alpha > 0 else { return }
        let w = styled(s, 15, .semibold, .white).size().width + 40, r = CGRect(x: (size.width - w) / 2, y: size.height - 47, width: w, height: 33)
        faded(alpha) { rgb(0x1B1E3C, 0.82).setFill(); rounded(r, 16.5).fill(); text(s, center: CGPoint(x: r.midX, y: r.midY), size: 15, weight: .semibold, color: .white) }
    }

    // MARK: The story
    static func draw(_ t: Double) {
        story(t)
        // The last moment fades into the first, so the loop has no jump.
        let again = ramp(t, length - 0.45, 0.45)
        if again > 0 { faded(again) { story(0) } }
    }

    static let photo = spot(0)
    static let more = 3.15, click = 7.25 // when the second and third way start
    static let shelfAt = CGPoint(x: size.width - 244 + 30, y: 150)
    static let shrink = CGPoint(x: shelfAt.x + 172, y: shelfAt.y + 66), options = CGPoint(x: shelfAt.x + 172, y: shelfAt.y + 166)
    /// Both drags: picked up at `grab`, over the target at `over`, let go at `drop`.
    static let drags: [(grab: Double, over: Double, drop: Double, hot: String)] = [(0.4, 1.25, 1.5, "shelf-hot"), (more + 0.5, more + 1.3, more + 1.55, "shelf-more")]
    static let clicks = [2.1, 2.55, 3.05].map { more + $0 } + [0.45, 1.0, 1.5, 1.95, 2.55, 3.05, 3.55, 4.1].map { click + $0 }
    static let stops: [Stop] = {
        let way = CGPoint(x: 580, y: 250), list = CGPoint(x: row(1).midX - 20, y: row(1).midY), icon = CGPoint(x: menuIcon.x, y: menuIcon.y + 2)
        var s: [Stop] = [(0, CGPoint(x: 190, y: 250)), (0.35, photo), (0.45, photo), (1.0, way), (1.3, shrink), (1.65, shrink), (2.2, CGPoint(x: 500, y: 330)), (more, CGPoint(x: 500, y: 330))]
        s += [(0.45, photo), (0.55, photo), (1.05, way), (1.35, options), (1.65, options)].map { (more + $0.0, $0.1) }
        // Every click: be there a moment before, and stay a moment after.
        for (i, p) in [inPanel(296, 144), inPanel(230, 184), inPanel(200, 500), icon, inPanel(186, 177), list, CGPoint(x: open.midX, y: open.midY),
                       inPanel(225, 186), inPanel(232, 262), inPanel(66, 375), inPanel(200, 558)].enumerated() {
            s += [(clicks[i] - 0.08, p), (clicks[i] + 0.1, p)]
        }
        return s + [(click + 4.8, CGPoint(x: 470, y: 470))]
    }()
    /// What's in the panel, and the moments it opens and closes.
    static let screens: [(at: Double, name: String)] = [(more + 1.55, "convert"), (clicks[0] + 0.04, "crop"), (clicks[1] + 0.04, "crop-wide"), (clicks[2] + 0.1, "crop-done"), (click, "home"),
        (clicks[6] + 0.1, "pages"), (clicks[7] + 0.04, "split"), (clicks[8] + 0.04, "split-1"), (clicks[9] + 0.04, "split-2"), (clicks[10] + 0.1, "split-done")]
    static let toasts = progress("toast", from: 1.7, 0.5)
    /// What comes out, and when.
    static let results: [(at: Double, file: File)] = [(2.2, File(thumb: "sunset", name: "sunset (small).jpg")), (clicks[2] + 0.15, File(thumb: "sunset-cropped", name: "sunset (cropped).jpg"))]
        + [("page1", "scan (p. 1-2).pdf"), ("page3", "scan (p. 3-4).pdf"), ("page5", "scan (p. 5-6).pdf")].enumerated().map { (clicks[10] + 0.2 + 0.1 * Double($0.offset), File(thumb: $0.element.0, name: $0.element.1)) }

    // MARK: Parts of the desktop, for the tour as well
    /// `arrive` brings it in, 0 → 1; `glyph` shows the app's ⇄ in the menu bar, `opened` lights it.
    static func desktop(_ arrive: Double, glyph: Double, opened: Double) {
        if !dark {
            paint(sprite("desktop", size, scale: pixels) { r in NSGradient(colors: [rgb(0xB5D1FA), rgb(0xE3D4F7)])!.draw(in: r, angle: 50) }, CGRect(origin: .zero, size: size))
        }
        let bar = dark ? NSColor.white : ink, down = -26 * CGFloat(1 - arrive)
        NSColor(white: 1, alpha: dark ? 0.12 : 0.5).setFill(); CGRect(x: 0, y: down, width: size.width, height: 24).fill()
        text("10:24", center: CGPoint(x: size.width - 30, y: 12 + down), size: 11.5, color: bar)
        if opened > 0 { NSColor(white: dark ? 1 : 0, alpha: (dark ? 0.25 : 0.12) * opened).setFill(); rounded(CGRect(x: menuIcon.x - 16, y: 2.5, width: 32, height: 19), 6).fill() }
        faded(glyph) { text("⇄", center: CGPoint(x: menuIcon.x, y: 11.5), size: 15, weight: .semibold, color: bar) }
    }
    static func finder(_ arrive: Double, _ files: () -> Void) {
        cg.saveGState(); cg.translateBy(x: 0, y: 180 * CGFloat(1 - arrive))
        faded(clamp(1.5 * arrive)) {
            plate(window, 13); lights(window)
            text("Documents", center: CGPoint(x: window.midX, y: window.minY + 19), size: 12.5, weight: .semibold)
            NSColor(white: 0, alpha: 0.07).setFill(); CGRect(x: window.minX, y: window.minY + 37, width: window.width, height: 0.75).fill()
            files()
        }
        cg.restoreGState()
    }
    /// The shelf slides in while a file comes closer, and out after the drop.
    /// `steps`: which action lights up, and when; the first has none.
    static func shelf(_ t: Double, over: Double, drop: Double, _ steps: [(at: Double, name: String)], y: CGFloat) {
        let inn = ramp(t, over - 0.5, 0.25) * (1 - ramp(t, drop + 0.08, 0.25))
        guard inn > 0 else { return }
        let s = image("shots/" + steps[0].name), r = CGRect(x: mix(size.width + 20, shelfAt.x, inn), y: y, width: s.size.width / 2, height: s.size.height / 2)
        plate(r, 24)
        let now = steps.lastIndex { $0.at <= t } ?? 0, v = now == 0 ? 1 : ramp(t, steps[now].at, 0.1)
        if v < 1 { paint(image("shots/" + steps[now - 1].name), r, 1 - v) }
        paint(image("shots/" + steps[now].name), r, v)
    }
    /// The app's notice: progress, then the result.
    static func notice(_ t: Double, _ steps: [(at: Double, name: String)], from a: Double, to b: Double) {
        guard t > a, t < b + 0.3, let now = steps.lastIndex(where: { $0.at <= t }) else { return }
        let w = 356 * ui, h = 71 * ui, v = ramp(t, a, 0.22) * (1 - ramp(t, b, 0.22))
        let r = CGRect(x: mix(size.width + 20, size.width - w - 12, v), y: 34, width: w, height: h)
        plate(r, 20)
        let f = now == steps.count - 1 ? ramp(t, steps[now].at, 0.1) : 1
        func show(_ i: NSImage, _ a: Double) { paint(i, CGRect(x: r.minX, y: r.minY + (h - i.size.height * ui / 2) / 2, width: i.size.width * ui / 2, height: i.size.height * ui / 2), a) }
        if f < 1 { show(image("shots/" + steps[now - 1].name), 1 - f) }
        show(image("shots/" + steps[now].name), f)
    }
    static func progress(_ name: String, from a: Double, _ d: Double) -> [(at: Double, name: String)] {
        ["00", "10", "20", "30", "40", "50", "60", "70", "80", "90", "99"].enumerated().map { (a + d * Double($0.offset) / 11, "\(name)-busy-\($0.element)") } + [(a + d, name + "-done")]
    }
    /// The file that hangs on the pointer.
    static func carried(_ f: File, _ p: CGPoint, _ t: Double, grab: Double, drop: Double) {
        guard t > grab, t < drop + 0.16 else { return }
        let v = ramp(t, drop, 0.16)
        icon(f, at: CGPoint(x: p.x + 8, y: p.y + 8), alpha: 0.88 * (1 - v), grow: mix(0.95, 0.4, v))
    }

    static func story(_ t: Double, arrive: Double = 1, glyph: Double = 1) {
        let p = along(stops, t), drag = drags.first { t > $0.grab && t < $0.drop }
        let opened = ramp(t, more + 1.55, 0.15) * (1 - ramp(t, click - 0.15, 0.15)) + ramp(t, clicks[3] + 0.03, 0.15)
        desktop(arrive, glyph: glyph, opened: opened)
        finder(arrive) {
            for (i, f) in files.enumerated() {
                file(f, at: spot(i), alpha: i == 0 && drag != nil ? 0.45 : 1, selected: i == 0 && drags.contains { t > $0.grab - 0.06 && t < $0.drop + 0.4 })
            }
            for (i, r) in results.enumerated() { file(r.file, at: spot(files.count + i), alpha: ramp(t, r.at, 0.12), grow: CGFloat(pop(t, r.at, 0.35))) }
        }
        for d in drags { shelf(t, over: d.over, drop: d.drop, [(0, "shelf"), (d.over - 0.06, d.hot)], y: shelfAt.y) }
        notice(t, toasts, from: 1.6, to: more - 0.15)
        panel(t, screens, appear: opened * arrive)
        choose(ramp(t, clicks[4] + 0.04, 0.14) * (1 - ramp(t, clicks[6] + 0.04, 0.12)), selected: t > clicks[5])
        for d in drags { carried(files[0], p, t, grab: d.grab, drop: d.drop) }
        if !dark {
            caption("Drag a file to the side of your screen", 1 - ramp(t, more - 0.1, 0.15))
            caption("More options? Drop it there", ramp(t, more + 0.05, 0.15) * (1 - ramp(t, click - 0.1, 0.15)))
            caption("Or click ⇄ and choose a file", ramp(t, click + 0.05, 0.15))
        }
        faded(arrive) { pointer(p, t, clicks: clicks, held: drag != nil) }
    }
}

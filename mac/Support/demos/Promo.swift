import AppKit

/// The promo: big words, quick moves, and the app's real shelf coming in from the side.
enum Promo {
    static let size = CGSize(width: 1920, height: 1080), length = 19.2
    static let middle = CGPoint(x: 960, y: 540)
    static let white = NSColor.white, soft = rgb(0xB9C0E6), green = rgb(0x3DD68C)
    static let tones = [rgb(0x3D8BFF), rgb(0xFF9A3D), rgb(0x3DD68C)]

    // MARK: Pieces
    static func backdrop() {
        paint(sprite("backdrop", size, scale: pixels) { r in
            NSGradient(colors: [rgb(0x0E1230), rgb(0x0A0B1C)])!.draw(in: r, angle: 90)
            for (x, y, radius, c) in [(330.0, 120.0, 1050.0, rgb(0x2B62FF, 0.42)), (1680.0, 1000.0, 1100.0, rgb(0x8A3DFF, 0.38))] {
                let g = NSGradient(starting: c, ending: c.withAlphaComponent(0))!
                g.draw(fromCenter: CGPoint(x: x, y: y), radius: 0, toCenter: CGPoint(x: x, y: y), radius: radius, options: [])
            }
            // A little grain, or the soft glow shows bands.
            var seed: UInt64 = 11; let side = 512; var noise = [UInt8](repeating: 0, count: side * side * 4)
            for i in stride(from: 0, to: noise.count, by: 4) {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let a = UInt8((seed >> 40) & 7), v: UInt8 = (seed >> 50) & 1 == 0 ? 0 : a
                (noise[i], noise[i + 1], noise[i + 2], noise[i + 3]) = (v, v, v, a)
            }
            let c = CGContext(data: &noise, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            cg.draw(c.makeImage()!, in: CGRect(x: 0, y: 0, width: CGFloat(side) / pixels, height: CGFloat(side) / pixels), byTiling: true)
        }, CGRect(origin: .zero, size: size))
    }
    /// Words that rise into place one after the other, and leave upwards.
    static func title(_ s: String, _ t: Double, from a: Double, to b: Double, at p: CGPoint, size: CGFloat = 112, color: NSColor = white, gap: Double = 0.08, left: Bool = false) {
        guard t > a, t < b + 0.3 else { return }
        let words = s.split(separator: " ").map { String($0) }
        let drawn = words.map { w in sprite("word \(w) \(size) \(color)", { let z = styled(w, size, .bold, color, tight: -size * 0.025).size(); return CGSize(width: ceil(z.width), height: ceil(z.height)) }()) { r in
            styled(w, size, .bold, color, tight: -size * 0.025).draw(at: r.origin)
        } }
        let space = size * 0.24, width = drawn.reduce(0) { $0 + $1.size.width } + space * CGFloat(words.count - 1)
        var x = left ? p.x : p.x - width / 2; let leave = ramp(t, b, 0.28)
        for (i, w) in drawn.enumerated() {
            let v = glide(t, a + gap * Double(i), 0.6)
            put(w, CGPoint(x: x + w.size.width / 2, y: p.y + 70 * CGFloat(1 - v) - 46 * CGFloat(leave)), alpha: clamp(v * 1.4) * (1 - leave))
            x += w.size.width + space
        }
    }
    static func card(_ key: String, _ z: CGSize, _ body: @escaping (CGRect) -> Void) -> NSImage {
        sprite("card " + key, z, pad: 90) { r in
            cg.saveGState(); shadow(26, 60, NSColor(white: 0, alpha: 0.55)); NSColor.white.setFill(); rounded(r, 26).fill(); cg.restoreGState()
            cg.saveGState(); rounded(r, 26).addClip(); body(r); cg.restoreGState()
        }
    }
    static func pill(_ s: String, _ size: CGFloat, _ fill: NSColor, _ color: NSColor = white) -> NSImage {
        let w = styled(s, size, .bold, color).size()
        return sprite("pill \(s) \(size)", CGSize(width: ceil(w.width + size * 1.1), height: ceil(w.height + size * 0.4))) { r in
            fill.setFill(); rounded(r, r.height / 2).fill(); text(s, center: CGPoint(x: r.midX, y: r.midY), size: size, weight: .bold, color: color)
        }
    }
    static var photo: NSImage { card("photo", CGSize(width: 560, height: 420)) { paint(image("thumbs/sunset-large"), $0.insetBy(dx: 10, dy: 10)) } }
    static var heic: NSImage { card("heic", CGSize(width: 400, height: 500)) { r in
        NSGradient(colors: [rgb(0xF4F5FC), rgb(0xE3E6F6)])!.draw(in: r, angle: 90)
        symbol("photo", CGPoint(x: r.midX, y: r.midY - 60), size: 120, color: rgb(0x9AA3D0), weight: .light)
        text("HEIC", center: CGPoint(x: r.midX, y: r.midY + 120), size: 76, weight: .heavy, color: rgb(0x39406B), tight: -1)
    } }
    static func page(_ i: Int) -> NSImage {
        sprite("page \(i)", CGSize(width: 240, height: 340), pad: 40) { r in
            cg.saveGState(); shadow(12, 30, NSColor(white: 0, alpha: 0.5)); NSColor.white.setFill(); rounded(r, 12).fill(); cg.restoreGState()
            cg.saveGState(); rounded(r, 12).addClip(); paint(image("thumbs/large\(i)"), r); cg.restoreGState()
        }
    }

    // MARK: Scenes
    /// Too big. Wrong format. Stuck in one PDF.
    static func troubles(_ t: Double) {
        let out = glide(t, 3.45, 0.7)
        for k in 0..<3 {
            let born = [0.1, 1.2, 2.3][k], v = glide(t, born, 0.75)
            guard t > born, out < 1 else { continue }
            // Each newer card pushes the older ones aside.
            let older = (k < 1 ? glide(t, 1.2, 0.75) : 0) + (k < 2 ? glide(t, 2.3, 0.75) : 0)
            let p = CGPoint(x: 960 - 520 * CGFloat(older) - 1500 * CGFloat(out), y: 440 + 640 * CGFloat(1 - v))
            let s = 1 - 0.2 * CGFloat(older), a = 1 - 0.36 * older
            faded(a) {
            if k == 2 {
                for i in stride(from: 6, through: 1, by: -1) {
                    let f = CGFloat(i - 1) * CGFloat(glide(t, born + 0.15, 0.8))
                    put(page(i), CGPoint(x: p.x + (f * 20 - 50) * s, y: p.y - f * 4), scale: 1.28 * s, angle: f * 3.2 - 6)
                }
            } else {
                put(k == 0 ? photo : heic, p, scale: (k == 0 ? 1 : 0.9) * s, angle: CGFloat(10 * (1 - v)) + [-3, 2][k])
            }
            if k == 0 { put(pill("3.1 MB", 46, rgb(0xFF5A5F)), CGPoint(x: p.x + 220 * s, y: p.y + 185 * s), scale: s * CGFloat(pop(t, born + 0.35, 0.4))) }
            if k == 2 { put(pill("6 pages", 46, rgb(0xFF5A5F)), CGPoint(x: p.x + 190, y: p.y + 225), scale: CGFloat(pop(t, born + 0.4, 0.4))) }
            }
        }
        title("Too big.", t, from: 0.2, to: 1.1, at: CGPoint(x: 960, y: 850))
        title("Wrong format.", t, from: 1.3, to: 2.2, at: CGPoint(x: 960, y: 850))
        title("Stuck in one PDF.", t, from: 2.4, to: 3.4, at: CGPoint(x: 960, y: 850))
    }

    /// The photo goes to the side, where the app's real shelf slides in.
    static let grow: CGFloat = 1.5 // the shelf's pixels, enlarged
    static func side(_ t: Double) {
        guard t > 3.5, t < 6.6 else { return }
        title("Drag it to the side.", t, from: 3.7, to: 5.75, at: CGPoint(x: 730, y: 250), size: 118)
        let shelf = image("shots/shelf"), w = shelf.size.width * grow, h = shelf.size.height * grow
        let inn = glide(t, 4.55, 0.55) * (1 - ramp(t, 5.85, 0.3))
        let rest = size.width - w + 60 * grow, r = CGRect(x: mix(size.width + 60, rest, inn), y: 330, width: w, height: h)
        if inn > 0 {
            cg.saveGState(); shadow(20, 80, rgb(0x000000, 0.6)); NSColor(white: 0.985, alpha: 1).setFill(); rounded(r, 48 * grow).fill(); cg.restoreGState()
            let hot = ramp(t, 5.0, 0.1); paint(shelf, r, 1 - hot); paint(image("shots/shelf-hot"), r, hot)
        }
        let target = CGPoint(x: rest + 200 * grow, y: 330 + 132 * grow), start = CGPoint(x: 520, y: 660)
        let move = ease((t - 4.25) / 0.85), p = t < 4.25 ? start : mix(start, target, move)
        let arrive = glide(t, 3.6, 0.7), gone = ramp(t, 5.4, 0.25), speed = sin(.pi * move)
        put(photo, CGPoint(x: p.x - 1100 * CGFloat(1 - arrive), y: p.y - 60 * CGFloat(speed)), scale: mix(mix(0.86, 0.5, move), 0.04, gone), angle: CGFloat(-9 * speed), alpha: clamp(1.6 * (1 - gone)))
        if gone > 0, t < 6.1 { // it lands
            let v = glide(t, 5.5, 0.6), q = r.offsetBy(dx: 0, dy: 0), b = CGRect(x: q.minX + 18 * grow, y: q.minY + 90 * grow, width: 392 * grow, height: 86 * grow).insetBy(dx: -50 * CGFloat(v), dy: -36 * CGFloat(v))
            blue.withAlphaComponent(0.7 * (1 - v)).setStroke(); let o = rounded(b, 54); o.lineWidth = 8; o.stroke()
        }
        let hand = along([(3.7, CGPoint(x: 960, y: 1150)), (4.15, CGPoint(x: 560, y: 690))], t)
        let grip = t < 4.25 ? hand : CGPoint(x: mix(560, target.x + 20, move), y: mix(690, target.y + 15, move) - 60 * CGFloat(speed))
        faded(ramp(t, 3.7, 0.2) * (1 - ramp(t, 5.85, 0.2))) { pointer(grip, t, held: t > 4.2 && t < 5.4, size: 3) }
    }

    /// 3.1 MB runs down to what really came out.
    static func number(_ t: Double) {
        guard t > 6.0, t < 9.2 else { return }
        let step = (t * 30).rounded(.down) / 30 // whole numbers, not a smear of them
        let a = Double(bytes("sunset.jpg")), b = Double(bytes("sunset (small).jpg")), v = ease((step - 6.5) / 0.95)
        let inn = glide(t, 6.1, 0.5), leave = ramp(t, 8.8, 0.28), y = 440 + 90 * CGFloat(1 - inn) - 46 * CGFloat(leave)
        faded(clamp(inn * 1.4) * (1 - leave)) {
            let s = readable(a * pow(b / a, v)), f = NSFont.monospacedDigitSystemFont(ofSize: 300, weight: .heavy)
            let n = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: white, .kern: -9]), z = n.size()
            n.draw(at: CGPoint(x: 960 - z.width / 2, y: y - z.height / 2))
        }
        put(pill("−\(Int((100 * (a - b) / a).rounded()))%", 76, green, rgb(0x06281A)), CGPoint(x: 960, y: 680 - 46 * CGFloat(leave)), scale: CGFloat(pop(t, 7.4, 0.45)), alpha: 1 - leave)
        title("Ready to email.", t, from: 7.5, to: 8.8, at: CGPoint(x: 960, y: 860), size: 76, color: soft)
    }

    /// Six pages become three files.
    static func split(_ t: Double) {
        guard t > 8.3, t < 11.9 else { return }
        let leave = ramp(t, 11.4, 0.3)
        title("Split a PDF.", t, from: 8.4, to: 11.35, at: CGPoint(x: 960, y: 190))
        let apart = glide(t, 9.95, 0.8)
        for i in stride(from: 5, through: 0, by: -1) {
            let v = glide(t, 8.5 + 0.05 * Double(i), 0.75), g = i / 2, second = i % 2 == 1
            let row = CGPoint(x: mix(960, 960 + (CGFloat(i) - 2.5) * 272, v), y: 570 + 620 * CGFloat(1 - glide(t, 8.45, 0.6)))
            let pile = CGPoint(x: 960 + CGFloat(g - 1) * 540 + (second ? 34 : -14), y: 560 + (second ? -8 : 0))
            let p = mix(row, pile, apart)
            let k = mix(1, 1.22, apart), angle = mix(CGFloat(1 - v) * CGFloat(i * 5 - 12), second ? 6 : -3, apart)
            put(page(i + 1), CGPoint(x: p.x, y: p.y - 46 * CGFloat(leave)), scale: k, angle: angle, alpha: 1 - leave)
        }
        for (n, x) in [(0, 960.0 - 272), (1, 960.0 + 272)] { // the two cuts
            let a = 9.3 + 0.28 * Double(n), v = ramp(t, a, 0.28), off = 1 - ramp(t, 9.95, 0.2)
            guard v > 0, off > 0 else { continue }
            faded(off) {
                let line = NSBezierPath(); line.move(to: CGPoint(x: x, y: 365)); line.line(to: CGPoint(x: x, y: 365 + 410 * v))
                white.setStroke(); line.lineWidth = 5; line.setLineDash([16, 12], count: 2, phase: 0); line.stroke()
                let c = CGPoint(x: x, y: 365 + 410 * v); white.setFill(); NSBezierPath(ovalIn: CGRect(x: c.x - 36, y: c.y - 36, width: 72, height: 72)).fill()
                cg.saveGState(); cg.translateBy(x: c.x, y: c.y); cg.rotate(by: .pi / 2); symbol("scissors", .zero, size: 36, color: rgb(0x12152F), weight: .semibold); cg.restoreGState()
            }
        }
        for g in 0..<3 {
            let s = pill(["scan (p. 1-2).pdf", "scan (p. 3-4).pdf", "scan (p. 5-6).pdf"][g], 34, tones[g], rgb(0x0B0E22))
            put(s, CGPoint(x: 970 + CGFloat(g - 1) * 540, y: 850 - 46 * CGFloat(leave)), scale: CGFloat(pop(t, 10.35 + 0.1 * Double(g), 0.4)), alpha: 1 - leave)
        }
    }

    /// Convert. Merge. Extract.
    static func more(_ t: Double) {
        guard t > 11.6, t < 14.5 else { return }
        title("Convert. Merge. Extract.", t, from: 11.75, to: 14.05, at: CGPoint(x: 960, y: 270), gap: 0.3)
        let leave = ramp(t, 14.05, 0.3)
        for (i, c) in [("HEIC", "JPG"), ("MOV", "MP4"), ("WAV", "MP3"), ("3 PDFs", "1 PDF"), ("PNG", "WebP"), ("RAR", "Folder")].enumerated() {
            let a = 12.0 + 0.11 * Double(i), v = glide(t, a, 0.6); guard t > a else { continue }
            let p = CGPoint(x: 960 + CGFloat(i % 3 - 1) * 540, y: 540 + CGFloat(i / 3) * 190 + 160 * CGFloat(1 - v) - 46 * CGFloat(leave))
            let plain = sprite("chip \(c.0)", CGSize(width: 500, height: 150)) { r in
                NSColor(white: 1, alpha: 0.09).setFill(); rounded(r, 40).fill()
                NSColor(white: 1, alpha: 0.16).setStroke(); let o = rounded(r.insetBy(dx: 1, dy: 1), 39); o.lineWidth = 2; o.stroke()
                text(c.0, center: CGPoint(x: r.minX + 128, y: r.midY), size: 50, weight: .semibold, color: soft)
            }
            put(plain, p, alpha: clamp(v * 1.4) * (1 - leave))
            let arrow = glide(t, a + 0.3, 0.45)
            symbol_(arrow, CGPoint(x: p.x - 4 - 26 * CGFloat(1 - arrow), y: p.y), leave)
            let to = sprite("to \(c.1)", CGSize(width: 190, height: 96)) { r in
                blue.setFill(); rounded(r, 28).fill(); text(c.1, center: CGPoint(x: r.midX, y: r.midY), size: 46, weight: .bold, color: white)
            }
            put(to, CGPoint(x: p.x + 132, y: p.y), scale: CGFloat(pop(t, a + 0.42, 0.4)), alpha: 1 - leave)
        }
    }
    private static func symbol_(_ v: Double, _ p: CGPoint, _ leave: Double) {
        put(sprite("arrow", CGSize(width: 70, height: 70)) { r in symbol("arrow.right", CGPoint(x: r.midX, y: r.midY), size: 34, color: white, weight: .bold) }, p, alpha: v * (1 - leave))
    }

    /// Your files never leave your Mac; then the icon and the name.
    static func end(_ t: Double) {
        title("Your files never leave your Mac.", t, from: 14.35, to: 15.75, at: CGPoint(x: 960, y: 600))
        if t > 14.3, t < 16.1 {
            let leave = ramp(t, 15.75, 0.28)
            put(sprite("lock", CGSize(width: 200, height: 200)) { r in symbol("lock.fill", CGPoint(x: r.midX, y: r.midY), size: 88, color: green, weight: .semibold) },
                CGPoint(x: 960, y: 420 - 46 * CGFloat(leave)), scale: CGFloat(pop(t, 14.45, 0.45)), alpha: 1 - leave)
        }
        guard t > 15.95 else { return }
        glow(ramp(t, 16.05, 0.8)); put(image("thumbs/icon"), home, scale: iconScale * CGFloat(pop(t, 16.05, 0.6)))
        name(t, from: 16.3)
    }
    /// The last picture: the tour starts and ends with it.
    static let home = CGPoint(x: 960, y: 390)
    static var iconScale: CGFloat { 340 / image("thumbs/icon").size.width }
    static func glow(_ v: Double) {
        let c = CGPoint(x: 960, y: 400)
        NSGradient(starting: rgb(0x4B7DFF, 0.5 * CGFloat(v)), ending: rgb(0x4B7DFF, 0))!.draw(fromCenter: c, radius: 0, toCenter: c, radius: 560, options: [])
    }
    static func name(_ t: Double, from a: Double, to b: Double = 99) {
        title("QuickConvert", t, from: a, to: b, at: CGPoint(x: 960, y: 680), size: 140)
        title("Free for Mac", t, from: a + 0.25, to: b, at: CGPoint(x: 960, y: 800), size: 56, color: soft)
        title("github.com/JasperEppink/quickconvert", t, from: a + 0.5, to: b, at: CGPoint(x: 960, y: 950), size: 34, color: soft.withAlphaComponent(0.75))
    }

    static func draw(_ t: Double) {
        backdrop()
        faded(1 - ramp(t, length - 0.5, 0.45)) { 
            troubles(t); side(t); number(t)
            let later = t - 0.65; split(later); more(later); end(later)
        }
    }
}

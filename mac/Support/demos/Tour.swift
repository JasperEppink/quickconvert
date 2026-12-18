import AppKit

/// Starts with the promo's last picture: the icon flies to the menu bar, and the camera
/// follows three files being helped. Then the icon comes back, so it loops, and it can also
/// follow the promo.
enum Tour {
    static let size = Promo.size
    static let start = 2.8, end = start + Everyday.length, length = end + 2.3 // when the story starts, and is over
    static let unit: CGFloat = 1080 / 560            // a point of the small desktop

    typealias View = (t: Double, at: CGPoint, zoom: CGFloat)
    /// Where the camera looks, in the story's own time.
    static let camera = Everyday.camera
    static func look(_ t: Double) -> (CGPoint, CGFloat) {
        guard let i = camera.lastIndex(where: { $0.t <= t }) else { return (camera[0].at, camera[0].zoom) }
        guard i + 1 < camera.count else { return (camera[i].at, camera[i].zoom) }
        let (a, b) = (camera[i], camera[i + 1]), v = ramp(t, a.t, b.t - a.t)
        return (mix(a.at, b.at, v), a.zoom * pow(b.zoom / a.zoom, CGFloat(v)))
    }

    // MARK: For the README
    /// The same, but it starts with the files, as the name is right above it there: they stand
    /// still for a moment, and the app's icon only comes at the end.
    static let first = 2.9, still = 1.0, skip = 0.5
    static let loopLength: Double = Tour.length + still - skip
    static func loop(_ u: Double) {
        let t = first + max(0, u - still)
        draw(t < length ? t : t - length + skip)
    }

    static func draw(_ t: Double) {
        Promo.backdrop()
        let tale = max(0, t - start)
        let there = ramp(t, 1.05, 0.85), back = ramp(t, end, 0.85), away = there * (1 - back) // the icon, to the menu bar and back
        Promo.glow(1 - away)
        let arrive = glide(t, 1.3, 0.95) * (1 - ramp(t, end - 0.1, 0.45))
        if arrive > 0 {
            var (at, zoom) = look(tale); let k = unit * zoom
            let half = CGSize(width: How.size.width / zoom / 2, height: How.size.height / zoom / 2)
            at.x = min(max(at.x, half.width), How.size.width - half.width); at.y = min(max(at.y, half.height), How.size.height - half.height)
            let before = pixels; pixels *= k
            cg.saveGState(); cg.scaleBy(x: k, y: k); cg.translateBy(x: half.width - at.x, y: half.height - at.y)
            Everyday.story(tale, arrive: arrive, glyph: ramp(t, 1.82, 0.1) * (1 - ramp(t, end, 0.08)))
            cg.restoreGState(); pixels = before
        }
        // The icon: from the middle into the menu bar, in a curve.
        let bar = CGPoint(x: How.menuIcon.x * unit, y: How.menuIcon.y * unit), p = mix(Promo.home, bar, away)
        let shown = 1 - ramp(t, 1.82, 0.1) * (1 - ramp(t, end - 0.02, 0.06))
        put(image("thumbs/icon"), CGPoint(x: p.x + 150 * CGFloat(sin(.pi * away)), y: p.y), scale: Promo.iconScale * mix(1, 0.1, away), angle: CGFloat(14 * sin(.pi * away)), alpha: shown)
        if t > 1.85, t < 2.45 { // it lands
            let v = glide(t, 1.85, 0.6), r = 24 + 70 * CGFloat(v)
            rgb(0x7FB0FF, CGFloat(0.8 * (1 - v))).setStroke(); let o = NSBezierPath(ovalIn: CGRect(x: bar.x - r, y: bar.y - r, width: 2 * r, height: 2 * r)); o.lineWidth = 5; o.stroke()
        }
        // The words of the promo's end, going and coming.
        Promo.name(t, from: -5, to: 1)
        Promo.name(t, from: end + 0.55)

        for (words, a, b) in Everyday.captions { Promo.title(words, t, from: start + a, to: start + b, at: CGPoint(x: 100, y: 958), size: 88, left: true) }
    }
}

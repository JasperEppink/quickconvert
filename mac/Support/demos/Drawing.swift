import AppKit

// What both animations draw with. The origin is at the top left.

// MARK: Timing
func clamp(_ v: Double) -> Double { min(1, max(0, v)) }
func ease(_ v: Double) -> Double { let x = clamp(v); return x * x * (3 - 2 * x) }
/// 0 → 1 between `a` and `a + d`.
func ramp(_ t: Double, _ a: Double, _ d: Double) -> Double { ease((t - a) / d) }
/// Fast at first, then settling gently: for things that fly in.
func glide(_ t: Double, _ a: Double, _ d: Double) -> Double { 1 - pow(1 - clamp((t - a) / d), 4) }
/// Overshoots a little: for things that pop up.
func pop(_ t: Double, _ a: Double, _ d: Double) -> Double {
    let x = clamp((t - a) / d); return x == 0 ? 0 : 1 + 2.2 * pow(x - 1, 3) + 1.2 * pow(x - 1, 2)
}
func mix(_ a: CGFloat, _ b: CGFloat, _ v: Double) -> CGFloat { a + (b - a) * CGFloat(v) }
func mix(_ a: CGPoint, _ b: CGPoint, _ v: Double) -> CGPoint { CGPoint(x: mix(a.x, b.x, v), y: mix(a.y, b.y, v)) }

typealias Stop = (t: Double, p: CGPoint)
/// Where the pointer is at `t`, easing from stop to stop.
func along(_ stops: [Stop], _ t: Double) -> CGPoint {
    guard let i = stops.lastIndex(where: { $0.t <= t }) else { return stops[0].p }
    guard i + 1 < stops.count else { return stops[i].p }
    return mix(stops[i].p, stops[i + 1].p, ramp(t, stops[i].t, stops[i + 1].t - stops[i].t))
}

// MARK: Pictures
var dir = ""                // where make.sh puts shots/, thumbs/ and files/
var pixels: CGFloat = 1     // pixels per point: shadows don't scale by themselves
private var cache: [String: NSImage] = [:]
/// `size` is in pixels; for the app's screens, which are extra sharp, two to a point.
func image(_ name: String) -> NSImage {
    if let i = cache[name] { return i }
    guard let i = NSImage(contentsOfFile: "\(dir)/\(name).png") else { fatalError("no \(name)") }
    let k: CGFloat = name.hasPrefix("shots/") ? 0.5 : 1
    i.size = NSSize(width: k * CGFloat(i.representations[0].pixelsWide), height: k * CGFloat(i.representations[0].pixelsHigh))
    cache[name] = i; return i
}
/// Draws once and keeps the result: shadows are slow. `pad` leaves room around `size`.
func sprite(_ key: String, _ size: CGSize, pad: CGFloat = 0, scale: CGFloat = 2, _ body: (CGRect) -> Void) -> NSImage {
    if let i = cache["sprite " + key] { return i }
    let full = CGSize(width: size.width + 2 * pad, height: size.height + 2 * pad), before = (NSGraphicsContext.current, pixels)
    let c = CGContext(data: nil, width: Int(full.width * scale), height: Int(full.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: CGFloat(c.height)); c.scaleBy(x: scale, y: -scale)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true); pixels = scale
    body(CGRect(x: pad, y: pad, width: size.width, height: size.height))
    (NSGraphicsContext.current, pixels) = before
    let i = NSImage(cgImage: c.makeImage()!, size: full)
    cache["sprite " + key] = i; return i
}

// MARK: Drawing
var cg: CGContext { NSGraphicsContext.current!.cgContext }
func faded(_ alpha: Double, _ body: () -> Void) {
    guard alpha > 0.003 else { return }
    if alpha > 0.997 { body(); return }
    cg.saveGState(); cg.setAlpha(CGFloat(alpha)); cg.beginTransparencyLayer(auxiliaryInfo: nil); body(); cg.endTransparencyLayer(); cg.restoreGState()
}
func draw(_ i: NSImage, in r: CGRect, alpha: Double = 1) {
    guard alpha > 0.003 else { return }
    i.draw(in: r, from: .zero, operation: .sourceOver, fraction: CGFloat(min(1, alpha)), respectFlipped: true,
           hints: [.interpolation: NSImageInterpolation.high.rawValue])
}
func paint(_ i: NSImage, _ r: CGRect, _ alpha: Double = 1) { draw(i, in: r, alpha: alpha) }
/// A sprite with its middle at `p`, turned by `angle` degrees.
func put(_ i: NSImage, _ p: CGPoint, scale: CGFloat = 1, angle: CGFloat = 0, alpha: Double = 1) {
    guard alpha > 0.003, scale > 0.003 else { return }
    cg.saveGState(); cg.translateBy(x: p.x, y: p.y); cg.rotate(by: angle * .pi / 180); cg.scaleBy(x: scale, y: scale)
    draw(i, in: CGRect(x: -i.size.width / 2, y: -i.size.height / 2, width: i.size.width, height: i.size.height), alpha: alpha)
    cg.restoreGState()
}
func rounded(_ r: CGRect, _ radius: CGFloat) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius) }
func shadow(_ y: CGFloat, _ blur: CGFloat, _ color: NSColor) {
    cg.setShadow(offset: CGSize(width: 0, height: -y * pixels), blur: blur * pixels, color: color.cgColor)
}
func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
let ink = NSColor(white: 0.16, alpha: 1), blue = rgb(0x3375F6)

func styled(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, tight: CGFloat = 0) -> NSAttributedString {
    NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .kern: tight])
}
func text(_ s: String, center: CGPoint, size: CGFloat = 12, weight: NSFont.Weight = .medium, color: NSColor = ink, tight: CGFloat = 0) {
    let a = styled(s, size, weight, color, tight: tight), z = a.size()
    a.draw(at: CGPoint(x: center.x - z.width / 2, y: center.y - z.height / 2))
}
func text(_ s: String, left: CGPoint, size: CGFloat = 12, weight: NSFont.Weight = .medium, color: NSColor = ink) {
    let a = styled(s, size, weight, color); a.draw(at: CGPoint(x: left.x, y: left.y - a.size().height / 2))
}
func symbol(_ name: String, _ p: CGPoint, size: CGFloat, color: NSColor, weight: NSFont.Weight = .medium) {
    let i = sprite("\(name) \(size) \(color) \(weight.rawValue)", CGSize(width: size * 2, height: size * 2), scale: 3) { r in
        let c = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: [color]))
        let s = NSImage(systemSymbolName: name, accessibilityDescription: nil)!.withSymbolConfiguration(c)!
        draw(s, in: CGRect(x: r.midX - s.size.width / 2, y: r.midY - s.size.height / 2, width: s.size.width, height: s.size.height))
    }
    put(i, p)
}
/// A light window or panel, with its shadow.
func plate(_ r: CGRect, _ radius: CGFloat, color: NSColor = NSColor(white: 0.985, alpha: 1)) {
    cg.saveGState(); shadow(10, 34, rgb(0x292B5C, 0.28)); color.setFill(); rounded(r, radius).fill(); cg.restoreGState()
    NSColor(white: 0, alpha: 0.08).setStroke(); let p = rounded(r.insetBy(dx: 0.25, dy: 0.25), radius); p.lineWidth = 0.5; p.stroke()
}
/// The mouse pointer; `clicks` are the moments it clicks.
func pointer(_ p: CGPoint, _ t: Double, clicks: [Double] = [], held: Bool = false, size: CGFloat = 1) {
    for c in clicks where t >= c && t < c + 0.45 {
        let v = (t - c) / 0.45, r = (6 + 20 * CGFloat(1 - pow(1 - v, 2))) * size
        blue.withAlphaComponent(0.5 * (1 - v)).setStroke()
        let ring = NSBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)); ring.lineWidth = 2.5 * size; ring.stroke()
    }
    let pressed = held || clicks.contains { t >= $0 - 0.06 && t < $0 + 0.12 }, s = (pressed ? 1.12 : 1.3) * size
    let a = NSBezierPath(); a.move(to: p)
    for q in [(0, 16.5), (3.9, 12.9), (6.5, 18.8), (9.2, 17.6), (6.7, 11.9), (12, 11.6)] as [(CGFloat, CGFloat)] { a.line(to: CGPoint(x: p.x + q.0 * s, y: p.y + q.1 * s)) }
    a.close(); a.lineJoinStyle = .round
    cg.saveGState(); shadow(1.5, 3, NSColor(white: 0, alpha: 0.35)); NSColor.white.setStroke(); a.lineWidth = 2.6 * size; a.stroke(); cg.restoreGState()
    NSColor(white: 0.08, alpha: 1).setFill(); a.fill()
}

// MARK: Files
func bytes(_ name: String) -> Int {
    (try? FileManager.default.attributesOfItem(atPath: "\(dir)/files/\(name)")[.size] as? Int) ?? 0
}
func readable(_ n: Double) -> String { n >= 1_000_000 ? String(format: "%.1f MB", n / 1e6) : "\(Int((n / 1000).rounded())) kB" }

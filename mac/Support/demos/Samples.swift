import AppKit

/// Draws the photo (with grain, as a camera's) and the six pages of the scan.
func samples(_ dir: String) {
    func context(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    }
    func save(_ c: CGContext, _ name: String, _ quality: Double) {
        let jpg = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: quality])!
        try! jpg.write(to: URL(fileURLWithPath: "\(dir)/\(name)"))
    }
    func rgb(_ r: Double, _ g: Double, _ b: Double) -> CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    let (w, h) = (4032, 3024), c = context(w, h)
    c.drawLinearGradient(CGGradient(colorsSpace: c.colorSpace!, colors: [rgb(0.98, 0.62, 0.38), rgb(0.55, 0.45, 0.85)] as CFArray, locations: [0, 1])!,
                         start: .zero, end: CGPoint(x: 0, y: h), options: [])
    c.setFillColor(rgb(1, 0.88, 0.55)); c.fillEllipse(in: CGRect(x: 2520, y: 1060, width: 650, height: 650))
    for (i, color) in [rgb(0.36, 0.30, 0.55), rgb(0.25, 0.22, 0.42), rgb(0.16, 0.15, 0.30)].enumerated() {
        let base = Double(1310 - i * 400)
        c.move(to: .zero)
        for x in stride(from: 0.0, through: Double(w), by: 48) { c.addLine(to: CGPoint(x: x, y: base + 176 * sin(x / Double(450 + i * 225) + Double(i)))) }
        c.addLine(to: CGPoint(x: w, y: 0)); c.closePath(); c.setFillColor(color); c.fillPath()
    }
    var seed: UInt64 = 7 // the same grain every time
    func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }
    for _ in 0..<400_000 {
        c.setFillColor(CGColor(gray: random(), alpha: 0.1)); c.fill(CGRect(x: random() * Double(w), y: random() * Double(h), width: 3, height: 3))
    }
    save(c, "sunset.jpg", 0.95)

    // A frame for the video: the sea by day.
    let b = context(2400, 1350)
    b.drawLinearGradient(CGGradient(colorsSpace: b.colorSpace!, colors: [rgb(0.80, 0.93, 0.99), rgb(0.25, 0.58, 0.93)] as CFArray, locations: [0, 1])!,
                         start: CGPoint(x: 0, y: 560), end: CGPoint(x: 0, y: 1350), options: [])
    b.setFillColor(rgb(1, 0.97, 0.80)); b.fillEllipse(in: CGRect(x: 1650, y: 960, width: 210, height: 210))
    for (i, color) in [rgb(0.10, 0.50, 0.72), rgb(0.13, 0.62, 0.78), rgb(0.96, 0.86, 0.66)].enumerated() {
        b.move(to: .zero)
        for x in stride(from: 0.0, through: 2400, by: 30) { b.addLine(to: CGPoint(x: x, y: [600.0, 430, 250][i] + [10.0, 26, 60][i] * sin(x / [90.0, 210, 620][i] + Double(i)))) }
        b.addLine(to: CGPoint(x: 2400, y: 0)); b.closePath(); b.setFillColor(color); b.fillPath()
    }
    b.setFillColor(rgb(0.98, 0.98, 1)); b.addLines(between: [CGPoint(x: 700, y: 610), CGPoint(x: 700, y: 860), CGPoint(x: 860, y: 640)]); b.fillPath()
    b.setFillColor(rgb(0.90, 0.33, 0.30)); b.addLines(between: [CGPoint(x: 610, y: 615), CGPoint(x: 880, y: 615), CGPoint(x: 830, y: 560), CGPoint(x: 660, y: 560)]); b.fillPath()
    save(b, "sea.jpg", 0.95)

    let docs: [(String, NSColor)] = [("Invoice", .systemBlue), ("Contract", .systemOrange), ("Floor plan", .systemGreen)]
    for page in 0..<6 {
        let (title, color) = docs[page / 2], first = page % 2 == 0, p = context(1240, 1754)
        p.scaleBy(x: 1240 / 595, y: 1240 / 595)
        p.setFillColor(.white); p.fill(CGRect(x: 0, y: 0, width: 595, height: 842))
        p.setFillColor(color.cgColor)
        p.fill(first ? CGRect(x: 0, y: 700, width: 595, height: 142) : CGRect(x: 50, y: 770, width: 150, height: 16))
        if first {
            NSGraphicsContext.current = NSGraphicsContext(cgContext: p, flipped: false)
            (title as NSString).draw(at: NSPoint(x: 50, y: 735), withAttributes: [.font: NSFont.systemFont(ofSize: 62, weight: .bold), .foregroundColor: NSColor.white])
        }
        if page == 4 {
            p.setStrokeColor(CGColor(gray: 0.35, alpha: 1)); p.setLineWidth(7); p.stroke(CGRect(x: 60, y: 190, width: 475, height: 430))
            p.addLines(between: [CGPoint(x: 300, y: 620), CGPoint(x: 300, y: 400), CGPoint(x: 535, y: 400)]); p.strokePath()
            p.addLines(between: [CGPoint(x: 60, y: 340), CGPoint(x: 220, y: 340)]); p.strokePath()
        } else {
            var y = first ? 640.0 : 720.0, i = 0
            p.setFillColor(CGColor(gray: 0.72, alpha: 1))
            while y > (first ? 110 : 330) {
                p.fill(CGRect(x: 50, y: y, width: i % 5 == 4 ? 250 : Double(495 - (i * 37) % 60), height: 13)); y -= i % 5 == 4 ? 52 : 30; i += 1
            }
        }
        save(p, "page\(page + 1).jpg", 0.85)
    }
}

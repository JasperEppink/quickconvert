// Draws the background of the DMG window: an arrow from the app to Applications, and
// what to do. Transparent, so Finder's own light or dark window shows through and the
// file names under the icons stay readable in both.
// Usage: swift make-dmg-background.swift <out-dir>  (writes background.png and background@2x.png)
// The places match dmg-settings.py.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

let width: CGFloat = 560, height: CGFloat = 340
let iconY: CGFloat = 150                    // centre of both icons, from the top
let appX: CGFloat = 150, applicationsX: CGFloat = 410

func draw(scale: CGFloat) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    // From the top, as Finder places the icons.
    context.cgContext.translateBy(x: 0, y: height)
    context.cgContext.scaleBy(x: 1, y: -1)

    // The arrow: a shaft with a rounded head, in the icon's blue-violet.
    let start = appX + 78, end = applicationsX - 78
    let arrow = NSBezierPath()
    arrow.lineWidth = 7
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.move(to: NSPoint(x: start, y: iconY))
    arrow.line(to: NSPoint(x: end - 4, y: iconY))
    arrow.move(to: NSPoint(x: end - 20, y: iconY - 16))
    arrow.line(to: NSPoint(x: end - 4, y: iconY))
    arrow.line(to: NSPoint(x: end - 20, y: iconY + 16))
    let gradient = NSGradient(colors: [
        NSColor(red: 0.35, green: 0.78, blue: 0.98, alpha: 1),
        NSColor(red: 0.23, green: 0.44, blue: 0.97, alpha: 1),
        NSColor(red: 0.42, green: 0.30, blue: 0.96, alpha: 1),
    ])!
    let stroke = arrow.cgPath
    context.cgContext.saveGState()
    context.cgContext.addPath(stroke)
    context.cgContext.setLineWidth(arrow.lineWidth)
    context.cgContext.setLineCap(.round)
    context.cgContext.setLineJoin(.round)
    context.cgContext.replacePathWithStrokedPath()
    context.cgContext.clip()
    gradient.draw(in: NSRect(x: start - 4, y: iconY - 20, width: end - start + 8, height: 40), angle: 0)
    context.cgContext.restoreGState()

    // What to do, in a grey that reads on white and on dark grey.
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let text = NSAttributedString(string: "Drag QuickConvert to Applications to install it", attributes: [
        .font: NSFont.systemFont(ofSize: 14, weight: .medium),
        .foregroundColor: NSColor(white: 0.53, alpha: 1),
        .paragraphStyle: style,
    ])
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
    text.draw(in: NSRect(x: 0, y: 262, width: width, height: 24))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try draw(scale: 1).write(to: out.appendingPathComponent("background.png"))
try draw(scale: 2).write(to: out.appendingPathComponent("background@2x.png"))

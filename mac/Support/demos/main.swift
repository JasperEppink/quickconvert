// The animations made by make.sh, for the README and for posts.
//   demos samples <dir>                  a photo and the pages of a scan
//   demos <how|promo|tour|loop> <dir> <out> [<pixels per point> <frames per second> [<part>]]
// They use the app's own screens, captured with `--snapshot` into <dir>/shots.
import AppKit

let args = CommandLine.arguments
guard args.count > 2 else { fatalError("run make.sh") }
if args[1] == "samples" { samples(args[2]); exit(0) }
guard args.count > 3 else { fatalError("run make.sh") }
dir = args[2]
let out = args[3]
if ["tour", "loop"].contains(args[1]) { How.size = CGSize(width: 560 * 16 / 9, height: 560); How.dark = true }
pixels = args.count > 4 ? CGFloat(Double(args[4])!) : 1.5
let fps = args.count > 5 ? Double(args[5])! : 25
let (size, length, frame) = ["promo": (Promo.size, Promo.length, Promo.draw), "tour": (Tour.size, Tour.length, Tour.draw), "loop": (Tour.size, Tour.loopLength, Tour.loop)][args[1]] ?? (How.size, How.length, How.draw)
// These move fast: several moments per frame, averaged, blur it as a camera would.
let moments = args[1] == "how" ? 1 : 8

try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
// "1/4": every fourth frame from the second on, to share the work; or moments in seconds.
let wanted = args.count > 6 ? args[6] : "0/1", part = wanted.split(separator: "/").compactMap { Int($0) }
let only = part.count == 2 ? Array(stride(from: part[0], to: Int(length * fps), by: part[1])) : wanted.split(separator: ",").map { Int(Double($0)! * fps) }
let (w, h) = (Int(size.width * pixels), Int(size.height * pixels))
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func canvas() -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
}
for n in only { autoreleasepool {
    let c = canvas(); var sum = [UInt16](repeating: 0, count: moments > 1 ? w * h * 4 : 0)
    c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: pixels, y: -pixels)
    for m in 0..<moments {
        let t = (Double(n) + 0.5 * Double(m) / Double(moments)) / fps
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance { c.saveGState(); frame(t); c.restoreGState() }
        if moments > 1 {
            let p = c.data!.assumingMemoryBound(to: UInt8.self)
            sum.withUnsafeMutableBufferPointer { s in for i in 0..<s.count { s[i] &+= UInt16(p[i]) } }
        }
    }
    if moments > 1 {
        let p = c.data!.assumingMemoryBound(to: UInt8.self)
        for i in 0..<sum.count { p[i] = UInt8((Int(sum[i]) + moments / 2) / moments) }
    }
    let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
    try! png.write(to: URL(fileURLWithPath: "\(out)/\(String(format: "%04d", n)).png"))
} }

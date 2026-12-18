import AppKit

/// The tour's story: an iPhone photo that won't open everywhere, a video that's too
/// big to email, and a PDF that should be three. Each is dragged to the side, where the
/// shelf shows what fits that file.
enum Everyday {
    static let files = [How.File(thumb: "sunset", name: "IMG_2041.heic"), How.File(thumb: "sea", name: "holiday.mov"), How.File(thumb: "page1", name: "scan.pdf")]
    static let shelves: [(name: String, actions: [String])] = [("heic", ["jpg", "email", "png"]), ("mov", ["email"]), ("pdf", ["email", "split"])]
    /// Where each file goes over the shelf: which action, from when until when, counted from
    /// picking it up. The photo looks around first, to show there's a choice. It's let go at the end.
    static let visits: [[(action: Int, from: Double, to: Double)]] = [[(0, 1.05, 1.35), (1, 1.7, 1.85), (2, 2.2, 2.4), (0, 2.85, 3.1)], [(0, 1.05, 1.4)], [(0, 1.05, 1.3), (1, 1.65, 1.95)]]
    static let over = 1.05, hold = visits.map { $0.last!.to }
    static let grabs: [Double] = { let a = 0.75, b = a + hold[0] + 2.9; return [a, b, b + hold[1] + 3.5] }()
    static let drops = zip(grabs, hold).map { $0 + $1 }
    static func shelfY(_ i: Int) -> CGFloat { 250 - image("shots/" + shelves[i].name).size.height / 4 }
    static func target(_ i: Int, _ action: Int) -> CGPoint { CGPoint(x: How.shelfAt.x + 172, y: shelfY(i) + 67 + 50 * CGFloat(action)) }
    /// An action lights up when the pointer is halfway to it.
    static func lit(_ i: Int) -> [(at: Double, name: String)] {
        let (name, actions) = shelves[i]
        var steps: [(at: Double, name: String)] = [(0, name)], left: Double?
        for v in visits[i] {
            let at = left.map { ($0 + v.from) / 2 } ?? v.from - 0.06
            steps.append((grabs[i] + at, "\(name)-\(actions[v.action])"))
            left = v.to
        }
        return steps
    }

    static let clicks = [1.35, 2.2, 3.1].map { drops[2] + $0 }
    static let stops: [Stop] = {
        var s: [Stop] = [(0, CGPoint(x: 250, y: 320)), (0.1, CGPoint(x: 250, y: 320))]
        for (i, g) in grabs.enumerated() {
            s += [(g - 0.08, How.spot(i)), (g + 0.08, How.spot(i))]
            for v in visits[i] { s += [(g + v.from, target(i, v.action)), (g + v.to, target(i, v.action))] }
            s.append((drops[i] + 0.1, target(i, visits[i].last!.action)))
            if i < 2 { s += [(drops[i] + 0.7, CGPoint(x: 560, y: 350)), (drops[i] + [2.2, 2.8][i], CGPoint(x: 560, y: 350))] }
        }
        for (c, p) in zip(clicks, [How.inPanel(232, 262), How.inPanel(66, 375), How.inPanel(200, 558)]) { s += [(c - 0.1, p), (c + 0.12, p)] }
        return s + [(clicks[2] + 0.8, CGPoint(x: 560, y: 470))]
    }()
    static let screens: [(at: Double, name: String)] = [(drops[2] + 0.1, "split"), (clicks[0] + 0.04, "split-1"), (clicks[1] + 0.04, "split-2"), (clicks[2] + 0.12, "split-done")]
    static let results: [(at: Double, file: How.File)] = [(drops[0] + 0.8, How.File(thumb: "sunset", name: "IMG_2041.jpg")), (drops[1] + 1.35, How.File(thumb: "sea", name: "holiday (small).mp4"))]
        + [("page1", "scan (p. 1-2).pdf"), ("page3", "scan (p. 3-4).pdf"), ("page5", "scan (p. 5-6).pdf")].enumerated().map { (clicks[2] + 0.25 + 0.13 * Double($0.offset), How.File(thumb: $0.element.0, name: $0.element.1)) }
    static let length = clicks[2] + 2.1

    static let camera: [Tour.View] = {
        let all = CGPoint(x: 498, y: 280), side = CGPoint(x: 800, y: 250), panel = CGPoint(x: 840, y: 250)
        var v: [Tour.View] = []
        for (i, g) in grabs.enumerated() {
            v += [(g + 0.1, all, 1), (g + 0.95, side, 1.78), (drops[i] + (i < 2 ? 0.12 : -0.02), side, 1.78)]
            v += i < 2 ? [(drops[i] + 0.75, all, 1)] : [(drops[i] + 0.6, panel, 1.1), (clicks[2] + 0.15, panel, 1.1), (clicks[2] + 0.85, all, 1)]
        }
        return v
    }()
    static let captions: [(String, Double, Double)] = {
        let (a, b) = (drops[0], drops[1]), next = grabs
        func size(_ name: String) -> String { "\(Int((Double(bytes(name)) / 1e6).rounded())) MB" }
        return [("Drag it to the side.", -0.7, a + 0.6), ("HEIC is now a JPG.", a + 0.85, next[1] - 0.7), ("Video too big to email?", next[1] - 0.5, b + 1.1), ("\(size("holiday.mov")) is now \(size("holiday (small).mp4")).", b + 1.35, next[2] - 0.7),
                ("All in one PDF?", next[2] - 0.5, clicks[2] + 0.1), ("Now it's three.", clicks[2] + 0.35, length)]
    }()

    static func story(_ t: Double, arrive: Double, glyph: Double) {
        let p = along(stops, t), busy = grabs.indices.first { t > grabs[$0] && t < drops[$0] }, opened = ramp(t, screens[0].at, 0.18)
        How.desktop(arrive, glyph: glyph, opened: opened)
        How.finder(arrive) {
            for (i, f) in files.enumerated() { How.file(f, at: How.spot(i), alpha: busy == i ? 0.45 : 1, selected: t > grabs[i] - 0.06 && t < drops[i] + 0.4) }
            for (i, r) in results.enumerated() { How.file(r.file, at: How.spot(files.count + i), alpha: ramp(t, r.at, 0.12), grow: CGFloat(pop(t, r.at, 0.38))) }
        }
        for (i, g) in grabs.enumerated() { How.shelf(t, over: g + over, drop: drops[i], lit(i), y: shelfY(i)) }
        How.notice(t, How.progress("toast-heic", from: drops[0] + 0.25, 0.5), from: drops[0] + 0.1, to: grabs[1] - 0.6)
        How.notice(t, How.progress("toast-mov", from: drops[1] + 0.25, 1.05), from: drops[1] + 0.1, to: grabs[2] - 0.6)
        How.panel(t, screens, appear: opened * arrive)
        for (i, g) in grabs.enumerated() { How.carried(files[i], p, t, grab: g, drop: drops[i]) }
        faded(arrive) { pointer(p, t, clicks: clicks, held: busy != nil) }
    }
}

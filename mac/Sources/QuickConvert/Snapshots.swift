import AppKit
import SwiftUI

// Not in the app people use (build.sh --install and --release): it lets any program
// operate QuickConvert, with the access to files that QuickConvert has.
#if DEBUG || QC_SNAPSHOTS

/// Development aid: renders the app's screens to PNG files without showing
/// anything on screen, so they can be checked without screen-recording rights.
///
///   QuickConvert --snapshot <out-dir> "open:/a.heic; shot:convert; tab:1; shot:shrink; run; shot:done"
///
/// Steps: open:<paths, comma-separated> (load: without waiting) · tab:<n> · set:<key>=<value> · run ·
/// wait:<seconds> · shot:<name> · dark · light · home · shelf:<paths>[|<hot action>|<name>] ·
/// toast[:<name>|<title>|<detail>[|<progress>]]
///
/// With `QC_SNAPSHOT_CLEAR=1` the screens come without a backdrop, on a transparent
/// background, and without your own recent files (for Support/demos, the animations in the README).
@MainActor
enum Snapshots {
    static func run(outDir: URL, script: String) {
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let steps = script.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // Run from the real app, this shares its settings (recent files, choices, …):
        // put them back as they were when done.
        let domain = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        let saved = UserDefaults.standard.persistentDomain(forName: domain) ?? [:]
        Task {
            let model = AppModel.shared
            // The animations are public: none of your own files in them.
            if ProcessInfo.processInfo.environment["QC_SNAPSHOT_CLEAR"] != nil { model.recents = [] }
            var appearance = NSAppearance(named: .aqua)
            for step in steps {
                let (cmd, arg) = split(step)
                switch cmd {
                case "open", "load":
                    // open: waits for previews; load: doesn't (to see what shows up first).
                    model.open(arg.split(separator: ",").map { URL(fileURLWithPath: String($0)) })
                    if cmd == "open" { try? await Task.sleep(for: .seconds(2.5)) }
                case "quick":
                    // quick:<action id>:<path> — as if dropped on the shelf.
                    let parts = arg.split(separator: ":", maxSplits: 1).map(String.init)
                    if parts.count == 2, let action = QuickAction.find(parts[0]) {
                        model.runQuick(action, on: [URL(fileURLWithPath: parts[1])])
                    }
                    try? await Task.sleep(for: .seconds(2.5))
                case "home":
                    model.clear()
                case "tab":
                    model.tab = Int(arg) ?? 0
                    try? await Task.sleep(for: .milliseconds(300))
                case "set":
                    set(model, arg)
                case "run":
                    model.run()
                    while model.isBusy { try? await Task.sleep(for: .milliseconds(100)) }
                case "start":
                    model.run()
                case "finish":
                    while model.isBusy { try? await Task.sleep(for: .milliseconds(100)) }
                case "wait":
                    try? await Task.sleep(for: .seconds(Double(arg) ?? 1))
                case "dark":
                    appearance = NSAppearance(named: .darkAqua)
                    NSApp.appearance = appearance
                case "light":
                    appearance = NSAppearance(named: .aqua)
                    NSApp.appearance = appearance
                case "shot":
                    render(PanelView(model: model), name: arg, outDir: outDir, appearance: appearance)
                case "shelf":
                    let parts = arg.components(separatedBy: "|")
                    let urls = parts[0].split(separator: ",").map { URL(fileURLWithPath: String($0)) }
                    let shelf = Shelf.shared
                    shelf.urls = urls
                    shelf.kind = urls.first.flatMap(Kind.of)
                    shelf.hot = parts.count > 1 ? parts[1] : shelf.kind?.quickActions.first?.id
                    render(ShelfPreview(shelf: shelf), name: parts.count > 2 ? parts[2] : "shelf", outDir: outDir, appearance: appearance)
                    for (id, f) in shelf.targetFrames.sorted(by: { $0.value.minY < $1.value.minY }) {
                        print("target \(id): \(f.integral)  hit middle → \(shelf.target(at: CGPoint(x: f.midX, y: f.midY)) ?? "-")")
                    }
                case "welcome":
                    render(WelcomeView(welcome: Welcome.shared), name: arg.isEmpty ? "welcome" : arg, outDir: outDir, appearance: appearance)
                case "updatecheck":
                    #if canImport(Sparkle)
                    print("updates: \(await Updates.probe())")
                    #else
                    print("updates: Sparkle is not in this build")
                    #endif
                case "updateinstall":
                    #if canImport(Sparkle)
                    print("updates: \(await Updates.downloadForTest())")
                    #endif
                case "access":
                    Welcome.shared.hasAccess = arg == "yes"
                case "toast" where !arg.isEmpty:
                    let parts = arg.components(separatedBy: "|")
                    guard parts.count > 2 else { continue }
                    Toast.shared.content = parts.count > 3
                        ? .busy(title: parts[1], detail: parts[2], progress: Double(parts[3]) ?? 0)
                        : .done(title: parts[1], detail: parts[2], outputs: [])
                    render(ToastPreview(), name: parts[0], outDir: outDir, appearance: appearance)
                case "toast":
                    Toast.shared.content = .busy(title: L("Shrink for Email"), detail: "IMG_2041.HEIC", progress: 0.42)
                    render(ToastPreview(), name: "toast-busy", outDir: outDir, appearance: appearance)
                    Toast.shared.content = .done(title: L("\("IMG_2041 (small).jpg") is done"), detail: "820 kB · −75%", outputs: [])
                    render(ToastPreview(), name: "toast-done", outDir: outDir, appearance: appearance)
                default:
                    print("unknown step: \(step)")
                }
            }
            UserDefaults.standard.setPersistentDomain(saved, forName: domain)
            UserDefaults.standard.synchronize()
            NSApp.terminate(nil)
        }
    }

    private static func split(_ step: String) -> (String, String) {
        guard let i = step.firstIndex(of: ":") else { return (step, "") }
        return (String(step[..<i]), String(step[step.index(after: i)...]))
    }

    private static func set(_ model: AppModel, _ assignment: String) {
        let parts = assignment.split(separator: "=", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        let (key, value) = (parts[0], parts[1])
        switch key {
        case "format": if let k = model.kind { model.formats[k] = value }
        case "dropHot": model.dropHot = value == "yes"
        case "busy": model.phase = .busy(Double(value) ?? 0)
        case "preset": model.presetIndex = Int(value) ?? 0
        case "ratio": model.setRatio(value)
        case "pdfMode": model.pdfMode = Int(value) ?? 0
        case "password": model.password = value
        case "rotate": for p in value.split(separator: ",").compactMap({ Int($0) }) { model.turn(p - 1) }
        case "cuts": model.cuts = Set(value.split(separator: ",").compactMap { Int($0) }.map { $0 - 1 })
        case "pages": model.pages = Set(value.split(separator: ",").compactMap { Int($0) }.map { $0 - 1 })
        case "trim":
            let ab = value.split(separator: "-").compactMap { Double($0) }
            if ab.count == 2 { (model.trimA, model.trimB) = (ab[0], ab[1]) }
        case "quality": model.quality = Double(value) ?? 0.8
        case "location": model.location = OutputLocation(rawValue: value) ?? .beside
        default: print("unknown setting: \(key)")
        }
    }

    /// Draws `view` over a desktop-like backdrop into `<outDir>/<name>.png`.
    private static func render<V: View>(_ view: V, name: String, outDir: URL, appearance: NSAppearance?) {
        let dark = appearance?.name == .darkAqua
        let clear = ProcessInfo.processInfo.environment["QC_SNAPSHOT_CLEAR"] != nil
        let backdrop = ZStack {
            if !clear {
                LinearGradient(colors: dark ? [Color(white: 0.12), Color(red: 0.1, green: 0.12, blue: 0.2)]
                                            : [Color(red: 0.78, green: 0.86, blue: 0.98), Color(red: 0.93, green: 0.88, blue: 0.97)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            view.padding(clear ? 0 : 24)
        }
        .fixedSize()
        .environment(\.colorScheme, dark ? .dark : .light)
        let host = NSHostingView(rootView: backdrop)
        host.appearance = appearance
        let window = (clear ? SharpWindow.self : NSWindow.self).init(contentRect: NSRect(x: -10000, y: -10000, width: 500, height: 900),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = appearance
        if clear { (window.isOpaque, window.backgroundColor) = (false, .clear) }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        window.setContentSize(size)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        host.display()
        // Clear screens get enlarged in the animations: twice as sharp as a Retina display.
        let rep = clear
            ? NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 4), pixelsHigh: Int(size.height * 4), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            : host.bitmapImageRepForCachingDisplay(in: host.bounds)
        guard let rep else { return }
        rep.size = size
        (appearance ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
            host.cacheDisplay(in: host.bounds, to: rep)
        }
        let url = outDir.appendingPathComponent("\(name).png")
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print("wrote \(url.path)")
    }
}

/// Draws text four pixels to a point, for screens that get enlarged.
private final class SharpWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 4 }
}

/// The shelf and toast contents, for snapshots.
private struct ShelfPreview: View {
    let shelf: Shelf
    var body: some View { ShelfContent(shelf: shelf) }
}

private struct ToastPreview: View {
    var body: some View { ToastContent(toast: Toast.shared) }
}

#endif

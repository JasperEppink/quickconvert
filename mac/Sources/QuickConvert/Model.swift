import AppKit
import AVFoundation
import Observation

/// A file in the panel, with what qc and macOS tell us about it.
@MainActor @Observable
final class MediaFile: Identifiable {
    let id = UUID()
    let url: URL
    let kind: Kind
    var info: ProbeInfo?
    var problem: String?
    var thumbnail: NSImage?
    var preview: NSImage?
    var waveform: [Float] = []
    var frames: [NSImage] = []
    /// PDF page thumbnails by page index (0-based), filled in as they are made.
    var pageThumbs: [Int: NSImage] = [:]
    /// PDF pages as macOS counts them; known before `qc probe` answers.
    var pdfPageCount: Int?
    /// macOS can't draw the pages (password, damaged): no thumbnails will come.
    var pagesUnavailable = false
    @ObservationIgnored private var pageRenderer: PageRenderer?
    @ObservationIgnored private var pagesStopped = false
    @ObservationIgnored private var shownPages: [Int] = []

    init(url: URL, kind: Kind) {
        self.url = url
        self.kind = kind
    }

    var name: String { url.lastPathComponent }

    private func startPages() {
        let url = url
        let deliver: @MainActor (Int, NSImage) -> Void = { [weak self] i, image in self?.pageThumbs[i] = image }
        Task { [weak self] in
            let renderer = await Task.detached(priority: .userInitiated) {
                PageRenderer(url: url, deliver: deliver)
            }.value
            guard let self, !self.pagesStopped else {
                renderer?.stop()
                return
            }
            self.pageRenderer = renderer
            self.pdfPageCount = renderer?.pageCount
            self.pagesUnavailable = renderer == nil
        }
    }

    /// A page tile came into view: make its thumbnail now. Tiles appear in bursts
    /// (a screenful while scrolling); a burst is passed on together, top page first.
    func showPage(_ i: Int) {
        guard pageThumbs[i] == nil, pageRenderer != nil else { return }
        if shownPages.isEmpty {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.pageRenderer?.request(self.shownPages.sorted(by: >))
                self.shownPages = []
            }
        }
        shownPages.append(i)
    }

    /// No more thumbnails needed (another file was opened).
    func stopPages() {
        pagesStopped = true
        pageRenderer?.stop()
        pageRenderer = nil
    }

    /// Normalised extension: jpeg → jpg, heif → heic, …
    var ext: String {
        let e = url.pathExtension.lowercased()
        return ["jpeg": "jpg", "heif": "heic", "tif": "tiff", "m4v": "mp4", "aif": "aiff", "aifc": "aiff", "oga": "ogg"][e] ?? e
    }

    var size: Int64 {
        info?.sizeBytes ?? ((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0)
    }

    var duration: Double? { info?.durationSeconds }

    /// "HEIC · 4032 × 3024", "M4A · 52:14", "PDF · 6 pages", "MOV · 2:41 · 2940 × 1912", "ZIP · 12 files"
    var meta: String {
        // "backup.tar.gz" → "TAR.GZ"
        var parts = [kind == .archive && ["gz", "bz2", "xz"].contains(ext) ? "TAR.\(ext.uppercased())" : ext.uppercased()]
        if let n = info?.files { parts.append(n == 1 ? L("1 file") : L("\(n) files")) }
        if let d = info?.durationSeconds { parts.append(formatTime(d)) }
        if let p = info?.pages { parts.append(p == 1 ? L("1 page") : L("\(p) pages")) }
        if let w = info?.width, let h = info?.height { parts.append("\(w) × \(h)") }
        return parts.joined(separator: " · ")
    }

    /// `previews`: also the pictures the tools need (crop preview, waveform, frames,
    /// pages). Only the first file of a batch needs them.
    func load(previews: Bool = true) {
        Task {
            do {
                info = try await Engine.probe(url)
                AppModel.shared.infoLoaded(self)
            } catch EngineError.failed(let code, let message) {
                problem = errorMessage(code: code, message: message)
            } catch {
                problem = L("QuickConvert can't read this file.")
            }
        }
        Task { thumbnail = await Previews.thumbnail(url) }
        guard previews else { return }
        switch kind {
        case .image: Task { preview = await Previews.upright(url) }
        case .audio: Task { waveform = await Previews.waveform(url) }
        case .video: Task { frames = await Previews.frames(url) }
        case .pdf: startPages()
        case .archive: break
        }
    }
}

enum Phase {
    case edit
    case busy(Double)
    case done(RunResult)
    case failed(String)
}

struct RunResult {
    let outputs: [URL]
    let bytesBefore: Int64
    let bytesAfter: Int64
    let problems: [String]
}

struct Recent: Codable, Identifiable {
    var id: String { path }
    let path: String
    let bytes: Int64
    let date: Date
    var url: URL { URL(fileURLWithPath: path) }
}

/// A drag on the crop picture: what it does, where it began, and the frame at that moment.
struct CropDrag {
    enum Mode: Equatable {
        case move, draw, none
        /// Which sides follow the mouse: one for a side, two for a corner.
        case resize(left: Bool, right: Bool, top: Bool, bottom: Bool)
    }
    let mode: Mode
    let from: CGPoint
    let start: CGRect
}

/// How a drag on the trim strip started.
struct TrimDrag {
    enum Mode { case start, end, move }
    let mode: Mode
    let x: Double
    let a: Double
    let b: Double
}

@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    // Files and where we are.
    var files: [MediaFile] = [] {
        // A file that's gone from the panel needs no more page thumbnails.
        didSet { for f in oldValue where !files.contains(where: { $0 === f }) { f.stopPages() } }
    }
    var tab = 0
    var phase: Phase = .edit
    var dropHot = false
    var notice: String?
    /// The last run moved its originals to the Trash.
    @ObservationIgnored private var replacedOriginals = false

    // Convert
    var formats: [Kind: String] = [.image: "jpg", .audio: "mp3", .video: "mp4", .pdf: "jpg"]
    var quality = 0.8
    var stripMetadata = true
    // Shrink
    var presetIndex = 0
    // Crop: rectangle as fractions of the upright picture.
    static let wholePicture = CGRect(x: 0, y: 0, width: 1, height: 1)
    var ratio = "Free"
    var crop = wholePicture
    var cropDrag: CropDrag?
    // Trim: fractions of the duration.
    var trimA = 0.0
    var trimB = 1.0
    var fade = true
    var trimDrag: TrimDrag?
    var playhead: Double?
    // Pages
    var pdfMode = 0
    var pages: Set<Int> = []
    var lastPage: Int?
    /// "Split": pages (0-based) where a new part starts.
    var cuts: Set<Int> = []
    /// "Draai": quarter turns clockwise per page (0-based), in degrees.
    var rotations: [Int: Int] = [:]
    /// PDFs and pictures opened together (only "Merge" applies).
    var mixed = false
    // Extract: a zip that turned out to have a password.
    var askPassword = false
    var password = ""
    var wrongPassword = false

    // Settings, kept between launches.
    var location: OutputLocation = OutputLocation(rawValue: UserDefaults.standard.string(forKey: "location") ?? "") ?? .beside {
        didSet { UserDefaults.standard.set(location.rawValue, forKey: "location") }
    }
    /// ⌥Space: off unless switched on in the settings menu (a shortcut for an
    /// occasional tool is easily forgotten, and it takes ⌥Space from every app).
    var hotKeyEnabled: Bool = UserDefaults.standard.object(forKey: "hotKey") as? Bool ?? false {
        didSet {
            UserDefaults.standard.set(hotKeyEnabled, forKey: "hotKey")
            onHotKeyChange?(hotKeyEnabled)
        }
    }
    var recents: [Recent] = {
        guard let data = UserDefaults.standard.data(forKey: "recents") else { return [] }
        return (try? JSONDecoder().decode([Recent].self, from: data)) ?? []
    }() {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(recents), forKey: "recents") }
    }

    @ObservationIgnored var onHotKeyChange: ((Bool) -> Void)?
    @ObservationIgnored var showPanel: (() -> Void)?
    @ObservationIgnored var hidePanel: (() -> Void)?
    @ObservationIgnored private var job: EngineJob?
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var playerObservers: [Any] = []
    @ObservationIgnored private var notificationObservers: [Any] = []
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?

    var file: MediaFile? { files.first }
    var kind: Kind? { mixed ? .pdf : files.first?.kind }
    var isBatch: Bool { files.count > 1 }
    var isBusy: Bool { if case .busy = phase { true } else { false } }

    /// Tabs for the current file(s); several files can only be converted or made smaller.
    var visibleTabs: [(title: String, tool: Tool)] {
        guard let kind else { return [] }
        if mixed { return [(L("Merge"), .merge)] }
        if !isBatch { return kind.tabs.filter { $0.tool != .merge } }
        let batch = kind.tabs.filter { [.convert, .shrink, .extract, .merge].contains($0.tool) }
        // Several PDFs: combining them is the likeliest wish.
        return kind == .pdf ? batch.filter { $0.tool == .merge } + batch.filter { $0.tool != .merge } : batch
    }

    var tool: Tool? {
        let tabs = visibleTabs
        return tabs.isEmpty ? nil : tabs[min(tab, tabs.count - 1)].tool
    }

    var recentFiles: [Recent] {
        recents.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: Opening files

    func open(_ urls: [URL], tab: Int = 0) {
        // A job is running: show it rather than throwing it away. (Cancel first to open others.)
        if isBusy {
            showPanel?()
            return
        }
        stopPlayback()
        notice = nil
        replacedOriginals = false
        let supported = urls.filter { Kind.of($0) != nil }
        guard let first = supported.first, let kind = Kind.of(first) else {
            files = []
            phase = .edit
            notice = urls.isEmpty ? nil : L("QuickConvert doesn't know this kind of file.")
            showPanel?()
            return
        }
        // PDFs and pictures together: the one thing to do with them is make one PDF.
        let kinds = Set(supported.compactMap(Kind.of))
        mixed = kinds == [.pdf, .image]
        let chosen = mixed ? supported : supported.filter { Kind.of($0) == kind }
        if chosen.count < urls.count {
            notice = L("Files of another kind were skipped.")
        }
        files = chosen.prefix(100).map { MediaFile(url: $0, kind: Kind.of($0) ?? kind) }
        self.tab = tab
        phase = .edit
        presetIndex = 0
        quality = 0.8
        ratio = "Free"
        crop = Self.wholePicture
        trimA = 0
        trimB = 1
        pdfMode = 0
        pages = []
        lastPage = nil
        cuts = []
        rotations = [:]
        askPassword = false
        password = ""
        wrongPassword = false
        // Default target: the first format that isn't the current one.
        let current = files[0].ext
        let batchKind = self.kind ?? kind
        formats[batchKind] = batchKind.tiles.first { $0.id != current }?.id
        for (i, f) in files.enumerated() { f.load(previews: i == 0) }
        showPanel?()
    }

    /// Opens a PDF straight in "Pages → Split".
    func openForCutting(_ urls: [URL]) {
        guard let pdf = urls.first(where: { Kind.of($0) == .pdf }) else { return }
        open([pdf])
        guard !isBusy else { return }
        tab = visibleTabs.firstIndex { $0.tool == .pages } ?? 0
        pdfMode = 2
    }

    /// Probe results arrived: a ratio picked before we knew the size gets applied now.
    func infoLoaded(_ f: MediaFile) {
        if f === file, ratio != "Free" { setRatio(ratio) }
    }

    /// "Another action": after replacing originals, continue with the results.
    func again() {
        if replacedOriginals, case .done(let r) = phase {
            let existing = r.outputs.filter { FileManager.default.fileExists(atPath: $0.path) }
            existing.isEmpty ? clear() : open(existing)
        } else {
            phase = .edit
        }
    }

    func clear() {
        stopPlayback()
        job?.cancel()
        files = []
        phase = .edit
        notice = nil
    }

    // MARK: Choices → qc

    var formatTile: FormatTile? {
        guard let kind else { return nil }
        return kind.tiles.first { $0.id == formats[kind] }
    }

    var selectedPreset: PresetItem? {
        guard let kind else { return nil }
        let p = kind.presets
        return p.isEmpty ? nil : p[min(presetIndex, p.count - 1)]
    }

    /// Crop rectangle in pixels of the upright picture.
    var cropPixels: (x: Int, y: Int, w: Int, h: Int)? {
        guard let w = file?.info?.width, let h = file?.info?.height else { return nil }
        let x = Int((crop.minX * Double(w)).rounded()), y = Int((crop.minY * Double(h)).rounded())
        let cw = min(w - x, max(1, Int((crop.width * Double(w)).rounded())))
        let ch = min(h - y, max(1, Int((crop.height * Double(h)).rounded())))
        return (x, y, cw, ch)
    }

    var pageCount: Int { file?.info?.pages ?? file?.pdfPageCount ?? 0 }

    /// `qc` arguments for the current choices, or nil when something is missing.
    func arguments() -> [String]? {
        guard let kind, let tool, !files.isEmpty else { return nil }
        let paths = files.map(\.url.path)
        switch tool {
        case .convert:
            guard let tile = formatTile, tile.id != files[0].ext || isBatch else { return nil }
            if tile.id == "searchable" { return ["ocr"] + paths }
            var args = ["convert"] + paths + ["--to", tile.id]
            if kind == .image && !tile.isRecognition {
                if tile.isLossy { args += ["--quality", "\(Int((quality * 100).rounded()))"] }
                if !stripMetadata { args.append("--keep-metadata") }
            }
            return args
        case .shrink:
            guard let preset = selectedPreset else { return nil }
            return ["shrink"] + paths + ["--preset", preset.id]
        case .crop:
            guard let r = cropPixels else { return nil }
            return ["crop", paths[0], "--rect", "\(r.x),\(r.y),\(r.w),\(r.h)"]
        case .trim:
            guard let d = file?.duration, d > 0 else { return nil }
            var args = ["trim", paths[0], "--start", String(format: "%.3f", trimA * d), "--end", String(format: "%.3f", trimB * d)]
            if kind == .audio && fade { args += ["--fade-in", "--fade-out"] }
            return args
        case .pages:
            let list = pages.sorted().map { String($0 + 1) }.joined(separator: ",")
            switch pdfMode {
            case 0: return pages.isEmpty ? nil : ["pages", paths[0], "--keep", list]
            case 1: return pages.isEmpty || pages.count >= pageCount ? nil : ["pages", paths[0], "--remove", list]
            case 3:
                let turns = rotations.sorted { $0.key < $1.key }.map { "\($0.key + 1)=\($0.value)" }
                return turns.isEmpty ? nil : ["pages", paths[0], "--rotate", turns.joined(separator: ",")]
            default:
                return cuts.isEmpty ? nil
                    : ["pages", paths[0], "--split-at", cuts.sorted().map { String($0 + 1) }.joined(separator: ",")]
            }
        case .extract:
            return askPassword && password.isEmpty ? nil : ["extract"] + paths
        case .merge:
            return files.count < 2 ? nil : ["merge"] + paths
        }
    }

    var actionLabel: String {
        guard let kind, let tool else { return L("Choose a file") }
        let n = files.count
        switch tool {
        case .convert:
            if formatTile?.id == "searchable" { return isBatch ? L("Make \(n) files searchable") : L("Make searchable") }
            if formatTile?.id == "txt" { return isBatch ? L("Get the text from \(n) files") : L("Get the text") }
            let to = formatTile?.label ?? ""
            return isBatch ? L("Convert \(n) files to \(to)") : L("Convert to \(to)")
        case .shrink:
            return isBatch ? L("Make \(n) files smaller") : L("Make smaller")
        case .crop:
            return L("Crop")
        case .trim:
            return kind == .audio ? L("Save clip") : L("Save trimmed version")
        case .pages:
            let c = pages.count
            switch pdfMode {
            case 0: return c == 0 ? L("Choose pages first") : c == 1 ? L("Extract 1 page") : L("Extract \(c) pages")
            case 1:
                if c == 0 { return L("Choose pages first") }
                if c >= pageCount { return L("Leave at least one page") }
                return c == 1 ? L("Delete 1 page") : L("Delete \(c) pages")
            case 3:
                let t = rotations.count
                return t == 0 ? L("Click a page to rotate it") : t == 1 ? L("Save 1 rotated page") : L("Save \(t) rotated pages")
            default: return cuts.isEmpty ? L("Click where you want to cut") : L("Split into \(cuts.count + 1) parts")
            }
        case .extract:
            if askPassword && password.isEmpty { return L("Enter the password") }
            return isBatch ? L("Extract \(n) archives") : L("Extract")
        case .merge:
            if n < 2 { return L("Choose at least two files") }
            return files.allSatisfy { $0.kind == .image } ? L("Make one PDF of \(n) pictures") : L("Merge \(n) files")
        }
    }

    var canRun: Bool { !isBusy && arguments() != nil }

    // MARK: Running

    func run() {
        guard let args = arguments() else { return }
        var destination: URL?
        if location == .ask {
            guard let folder = Placement.chooseFolder() else { return }
            destination = folder
        }
        stopPlayback()
        phase = .busy(0)
        replacedOriginals = location == .replace
        // The password goes to qc in its environment: other users can read command lines (ps).
        let environment = askPassword ? ["QC_PASSWORD": password] : [:]
        start(args, originals: files.map(\.url), destination: destination, environment: environment) { [weak self] result, lock in
            guard let self else { return }
            if let lock, self.canAskPassword {
                self.askPassword = true
                self.wrongPassword = lock == "wrong_password"
                self.phase = .edit
            } else {
                self.phase = result
            }
        } progress: { [weak self] p in
            self?.phase = .busy(p)
        }
    }

    func cancel() {
        job?.cancel()
    }

    /// One zip open: a password can be typed in (libarchive can't open RAR or 7z with one).
    var canAskPassword: Bool {
        !isBatch && file?.url.pathExtension.lowercased() == "zip"
    }

    /// One-click action from Finder, the shelf or a favourite: runs in the background
    /// and reports in a notification.
    func runQuick(_ action: QuickAction, on urls: [URL]) {
        if action.opensPanel {
            openForCutting(urls)
            return
        }
        let toast = Toast.shared
        let known = urls.filter { Kind.of($0) != nil }
        guard !known.isEmpty else {
            toast.show(.failed(title: action.title, detail: L("QuickConvert doesn't know this kind of file.")))
            return
        }
        let urls = action.usable(for: known)
        guard !urls.isEmpty else {
            toast.show(.failed(title: action.title, detail: L("The file already has that format.")))
            return
        }
        let name = urls.count == 1 ? urls[0].lastPathComponent : L("\(urls.count) files")
        toast.show(.busy(title: action.title, detail: name, progress: 0))
        let args = action.command + urls.map(\.path) + action.flags
        let destination = location == .ask ? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first : nil
        start(args, originals: urls, destination: destination, quick: true) { [weak self] phase, lock in
            // A zip with a password: open it in the panel, which asks for the password.
            if lock != nil, urls.count == 1, let self, !self.isBusy {
                self.open(urls)
                if self.canAskPassword, self.file?.url == urls[0] {
                    toast.hide()
                    self.askPassword = true
                    return
                }
            }
            switch phase {
            case .done(let r):
                let title = r.outputs.count == 1 ? r.outputs[0].lastPathComponent : L("\(r.outputs.count) files")
                let change = percentChange(r.bytesAfter, from: r.bytesBefore)
                let detail = action.command == ["extract"]
                    ? L("\(formatBytes(r.bytesAfter)) extracted") : "\(formatBytes(r.bytesAfter)) · \(change.text)"
                toast.show(.done(title: L("\(title) is done"), detail: detail, outputs: r.outputs))
            case .failed(let message):
                toast.show(.failed(title: action.title, detail: message))
            default:
                toast.hide()
            }
        } progress: { p in
            toast.show(.busy(title: action.title, detail: name, progress: p))
        }
    }

    private func start(
        _ args: [String],
        originals: [URL],
        destination: URL?,
        quick: Bool = false,
        environment: [String: String] = [:],
        /// The result, and "locked" or "wrong_password" when a single archive needed a password.
        finished: @escaping @MainActor (Phase, String?) -> Void,
        progress: @escaping @MainActor (Double) -> Void
    ) {
        let job = EngineJob(arguments: args, environment: environment)
        if !quick { self.job = job }
        let total = max(1, originals.count)
        var completed = 0
        var outputs: [URL] = []
        var results: [(original: URL, outputs: [URL])] = []
        var before: Int64 = 0
        var after: Int64 = 0
        var problems: [String] = []
        var lock: String?
        // Merging: the originals stay (one result can't take the place of several).
        let location = args.first == "merge" && self.location == .replace ? OutputLocation.beside : self.location
        do {
            try job.start { event in
                switch event {
                case .started:
                    break
                case .progress(_, let f):
                    progress((Double(completed) + f) / Double(total))
                case .done(let d):
                    completed += 1
                    outputs += d.outputs
                    results.append((d.input, d.outputs))
                    before += d.bytesBefore
                    after += d.bytesAfter
                    progress(Double(completed) / Double(total))
                case .failed(let input, let code, let message):
                    completed += 1
                    Diagnostics.engineFailed(code: code, message: message, command: args, input: URL(fileURLWithPath: input))
                    if total == 1 && (code == "locked" || code == "wrong_password") { lock = code }
                    let msg = code == "locked"
                        ? lockedMessage(URL(fileURLWithPath: input)) : errorMessage(code: code, message: message)
                    problems.append(total > 1 ? "\(URL(fileURLWithPath: input).lastPathComponent): \(msg)" : msg)
                }
            } onExit: { [weak self] cancelled, abnormal in
                if !quick { self?.job = nil }
                if let abnormal {
                    Diagnostics.engineStopped(status: abnormal.status, signal: abnormal.signal, stderr: abnormal.stderr,
                                              command: args, inputs: originals)
                }
                if cancelled {
                    finished(.edit, nil)
                    return
                }
                guard !outputs.isEmpty else {
                    let stuck = abnormal != nil ? L("QuickConvert got stuck on this file. Please try again.") : L("Something went wrong.")
                    finished(.failed(problems.first ?? stuck), lock)
                    return
                }
                let placed = Placement.apply(location, results: results, destination: destination)
                self?.remember(placed)
                finished(.done(RunResult(outputs: placed, bytesBefore: before, bytesAfter: after, problems: problems)), nil)
            }
        } catch {
            if !quick { self.job = nil }
            finished(.failed(L("The engine (qc) is missing from the app.")), nil)
        }
    }

    private func remember(_ outputs: [URL]) {
        let new = outputs.map { url in
            Recent(path: url.path, bytes: diskSize(url), date: Date())
        }
        recents = Array((new.reversed() + recents.filter { r in !outputs.contains { $0.path == r.path } }).prefix(20))
    }

    // MARK: Estimate

    /// Rough size of the result, shown as "≈ 1,2 MB" before running.
    var estimate: Int64? { estimate(preset: selectedPreset?.id) }

    /// Estimate with a given preset (for the sizes next to each preset).
    func estimate(preset: String?) -> Int64? {
        guard let kind, let tool else { return nil }
        return files.reduce(Int64(0)) { sum, f in
            sum + (Estimate.size(for: f, kind: kind, tool: tool, model: self, preset: preset) ?? f.size)
        }
    }

    // MARK: Crop

    func setRatio(_ r: String) {
        ratio = r
        // Free keeps the frame as it is: it only lets go of the shape.
        guard r != "Free", let w = file?.info?.width, let h = file?.info?.height, w > 0, h > 0 else { return }
        let parts = r.split(separator: ":").compactMap { Double($0) }
        guard parts.count == 2 else { return }
        // Largest centred area with this ratio, 90% of the picture.
        let target = parts[0] / parts[1]
        let pic = Double(w) / Double(h)
        var cw = 0.9, ch = 0.9
        if target > pic { ch = 0.9 * pic / target } else { cw = 0.9 * target / pic }
        crop = CGRect(x: (1 - cw) / 2, y: (1 - ch) / 2, width: cw, height: ch)
    }

    /// Width / height of the crop in picture terms, when a ratio is fixed.
    var lockedRatio: Double? {
        guard ratio != "Free", let w = file?.info?.width, let h = file?.info?.height else { return nil }
        let p = ratio.split(separator: ":").compactMap { Double($0) }
        guard p.count == 2 else { return nil }
        // In fractions: (cw * W) / (ch * H) = p0 / p1
        return (p[0] / p[1]) * Double(h) / Double(w)
    }

    /// What a drag starting at `p` does; `frame` is where the picture is drawn.
    func cropMode(at p: CGPoint, in frame: CGRect) -> CropDrag.Mode {
        let box = CGRect(x: frame.minX + crop.minX * frame.width, y: frame.minY + crop.minY * frame.height,
                         width: crop.width * frame.width, height: crop.height * frame.height)
        // Handles reach this far; less far inwards in a small frame, so it can still be moved.
        let reach: CGFloat = 14
        let inX = min(reach, box.width / 4), inY = min(reach, box.height / 4)
        let left = p.x >= box.minX - reach && p.x <= box.minX + inX
        let right = p.x <= box.maxX + reach && p.x >= box.maxX - inX
        let top = p.y >= box.minY - reach && p.y <= box.minY + inY
        let bottom = p.y <= box.maxY + reach && p.y >= box.maxY - inY
        let free = ratio == "Free"
        if (left || right) && (top || bottom) {
            return .resize(left: left, right: right, top: top, bottom: bottom)
        }
        if free {
            if (left || right) && p.y > box.minY && p.y < box.maxY {
                return .resize(left: left, right: right, top: false, bottom: false)
            }
            if (top || bottom) && p.x > box.minX && p.x < box.maxX {
                return .resize(left: false, right: false, top: top, bottom: bottom)
            }
        }
        if box.contains(p) {
            // A frame around the whole picture has nowhere to go: draw a new one instead.
            return free && crop.width > 0.999 && crop.height > 0.999 ? .draw : .move
        }
        return free ? .draw : .none
    }

    func dragCrop(_ d: CropDrag, to p: CGPoint, in frame: CGRect) {
        let start = d.start
        let minSize = 0.05
        let dx = (p.x - d.from.x) / frame.width, dy = (p.y - d.from.y) / frame.height
        switch d.mode {
        case .none:
            break
        case .move:
            crop.origin.x = min(1 - start.width, max(0, start.minX + dx))
            crop.origin.y = min(1 - start.height, max(0, start.minY + dy))
        case .draw:
            // A click that slips a little doesn't replace the frame.
            guard hypot(p.x - d.from.x, p.y - d.from.y) >= 5 else { crop = start; return }
            func span(_ from: Double, _ to: Double) -> (Double, Double) {
                let a = min(1, max(0, from)), b = min(1, max(0, to))
                let size = max(minSize, abs(b - a))
                let low = min(1 - size, max(0, to < from ? a - size : a))
                return (low, size)
            }
            let (x, w) = span((d.from.x - frame.minX) / frame.width, (p.x - frame.minX) / frame.width)
            let (y, h) = span((d.from.y - frame.minY) / frame.height, (p.y - frame.minY) / frame.height)
            crop = CGRect(x: x, y: y, width: w, height: h)
        case let .resize(left, right, top, bottom):
            var x0 = start.minX, y0 = start.minY, x1 = start.maxX, y1 = start.maxY
            if left { x0 = min(x1 - minSize, max(0, x0 + dx)) }
            if right { x1 = max(x0 + minSize, min(1, x1 + dx)) }
            if top { y0 = min(y1 - minSize, max(0, y0 + dy)) }
            if bottom { y1 = max(y0 + minSize, min(1, y1 + dy)) }
            if let ratio = lockedRatio {
                // Keep the chosen shape: follow the width, adjust the height from the fixed corner.
                var w = x1 - x0, h = w / ratio
                let room = top ? y1 : 1 - y0
                if h > room { h = room; w = h * ratio }
                if left { x0 = x1 - w } else { x1 = x0 + w }
                if top { y0 = y1 - h } else { y1 = y0 + h }
            }
            crop = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
    }

    // MARK: Pages

    /// The parts after cutting: (first, last) page, 0-based.
    var parts: [(first: Int, last: Int)] {
        let starts = [0] + cuts.sorted()
        return starts.enumerated().map { i, first in
            (first, i + 1 < starts.count ? starts[i + 1] - 1 : max(first, pageCount - 1))
        }
    }

    /// Which part (0-based) page `i` falls in.
    func part(of i: Int) -> Int {
        cuts.filter { $0 <= i }.count
    }

    /// "Draai": page `i` a quarter further clockwise (back to upright after four clicks).
    func turn(_ i: Int) {
        let degrees = ((rotations[i] ?? 0) + 90) % 360
        rotations[i] = degrees == 0 ? nil : degrees
    }

    func turnAll() {
        for i in 0..<pageCount { turn(i) }
    }

    // MARK: Merge

    /// Merge: file `i` one place up (-1) or down (+1).
    func move(_ i: Int, by step: Int) {
        let j = i + step
        guard files.indices.contains(i), files.indices.contains(j) else { return }
        files.swapAt(i, j)
    }

    func remove(_ i: Int) {
        guard files.indices.contains(i), files.count > 1 else { return }
        files.remove(at: i)
        if Set(files.map(\.kind)).count == 1 { mixed = false }
    }

    /// A new part starts at page `i` (or no longer does).
    func toggleCut(_ i: Int) {
        guard i > 0 else { return }
        if cuts.contains(i) { cuts.remove(i) } else { cuts.insert(i) }
    }

    func togglePage(_ i: Int, range: Bool) {
        if range, let last = lastPage {
            for j in min(i, last)...max(i, last) { pages.insert(j) }
        } else if pages.contains(i) {
            pages.remove(i)
        } else {
            pages.insert(i)
        }
        lastPage = i
    }

    // MARK: Playback of the chosen part

    var isPlaying: Bool { player != nil }

    func togglePlayback() {
        if player != nil {
            stopPlayback()
            return
        }
        guard let file, let d = file.duration, d > 0 else { return }
        let player = AVPlayer(url: file.url)
        let start = CMTime(seconds: trimA * d, preferredTimescale: 600)
        let end = CMTime(seconds: trimB * d, preferredTimescale: 600)
        player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
        let periodic = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.playhead = t.seconds / d }
        }
        let boundary = player.addBoundaryTimeObserver(forTimes: [NSValue(time: end)], queue: .main) { [weak self] in
            MainActor.assumeIsolated { self?.stopPlayback() }
        }
        let center = NotificationCenter.default
        let ended = center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: player.currentItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopPlayback() }
        }
        let failed = center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: player.currentItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopPlayback() }
        }
        statusObservation = player.currentItem?.observe(\.status) { [weak self] item, _ in
            if item.status == .failed {
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.stopPlayback() } }
            }
        }
        playerObservers = [periodic, boundary]
        notificationObservers = [ended, failed]
        self.player = player
        playhead = trimA
        player.play()
    }

    func stopPlayback() {
        if let player {
            player.pause()
            playerObservers.forEach { player.removeTimeObserver($0) }
        }
        playerObservers = []
        notificationObservers.forEach(NotificationCenter.default.removeObserver)
        notificationObservers = []
        statusObservation = nil
        player = nil
        playhead = nil
    }
}

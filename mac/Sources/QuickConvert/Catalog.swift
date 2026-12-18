import Foundation

/// A text in the user's language: the English written here, or its translation from
/// `nl.lproj/Localizable.strings` (mac/Localization). Interpolated values become
/// format specifiers in the key: `L("\(n) files")` looks up "%lld files".
func L(_ text: String.LocalizationValue) -> String { String(localized: text) }

/// What kind of file this is; decides the tabs and actions. Matches `kind` in qc's JSON.
enum Kind: String, Codable {
    case image, pdf, audio, video, archive

    /// Kind by file extension, for files not probed yet (drag, Finder selection).
    static func of(_ url: URL) -> Kind? {
        let ext = url.pathExtension.lowercased()
        // "backup.tar.gz" is an archive; a lone "log.gz" is not something we open.
        if ["gz", "bz2", "xz"].contains(ext) {
            return url.deletingPathExtension().pathExtension.lowercased() == "tar" ? .archive : nil
        }
        return switch ext {
        case "jpg", "jpeg", "png", "webp", "gif", "bmp", "tif", "tiff", "heic", "heif", "avif": .image
        case "pdf": .pdf
        case "mp3", "m4a", "wav", "flac", "ogg", "oga", "aac", "aif", "aiff", "aifc": .audio
        case "mp4", "m4v", "mov", "mkv", "webm", "avi": .video
        case "zip", "rar", "7z", "tar", "tgz", "tbz", "tbz2", "txz": .archive
        default: nil
        }
    }

    var tabs: [(title: String, tool: Tool)] {
        switch self {
        case .image: [(L("Convert"), .convert), (L("Shrink"), .shrink), (L("Crop"), .crop), (L("One PDF"), .merge)]
        case .audio: [(L("Trim"), .trim), (L("Convert"), .convert), (L("Shrink"), .shrink)]
        case .pdf: [(L("Pages"), .pages), (L("Shrink"), .shrink), (L("Convert"), .convert), (L("Merge"), .merge)]
        case .video: [(L("Trim"), .trim), (L("Shrink"), .shrink), (L("Convert"), .convert)]
        case .archive: [(L("Extract"), .extract)]
        }
    }

    /// Format choices on the Convert tab.
    var tiles: [FormatTile] {
        switch self {
        case .image: [
            FormatTile("jpg", "JPG", "Opens anywhere"),
            FormatTile("png", "PNG", "Lossless"),
            FormatTile("webp", "WebP", "Small, for the web"),
            FormatTile("pdf", "PDF", "For sharing"),
            FormatTile("tiff", "TIFF", "For print"),
            FormatTile("heic", "HEIC", "Apple format"),
            FormatTile("txt", "Text", "From the picture"),
        ]
        case .audio: [
            FormatTile("mp3", "MP3", "Plays anywhere"),
            FormatTile("m4a", "M4A", "AAC, small"),
            FormatTile("wav", "WAV", "Lossless"),
            FormatTile("flac", "FLAC", "Lossless, smaller"),
            FormatTile("ogg", "OGG", "Opus, open format"),
            FormatTile("aiff", "AIFF", "For Logic"),
        ]
        case .video: [
            FormatTile("mp4", "MP4", "H.264, plays anywhere"),
            FormatTile("mov", "MOV", "HEVC, small"),
            FormatTile("gif", "GIF", "480 px, no sound"),
            FormatTile("m4a", "M4A", "Audio only"),
            FormatTile("mp3", "MP3", "Audio only"),
            FormatTile("webm", "WebM", "For the web"),
        ]
        case .pdf: [
            FormatTile("jpg", "JPG", "1 per page"),
            FormatTile("png", "PNG", "1 per page"),
            FormatTile("txt", "Text", "Also from scans"),
            FormatTile("searchable", "Searchable", "Scans you can search"),
        ]
        case .archive: []
        }
    }

    /// Choices on the Shrink tab; ids are qc presets.
    var presets: [PresetItem] {
        switch self {
        case .image: [
            PresetItem("email", "envelope", "For email", "2048 px · JPG"),
            PresetItem("messages", "message", "For messages", "1280 px · JPG"),
            PresetItem("web", "globe", "For a website", "1600 px · WebP"),
            PresetItem("smart", "sparkles", "Same size, smarter", "better compression"),
        ]
        case .audio: [
            PresetItem("speech", "mic", "Speech", "64 kbps"),
            PresetItem("speech-mono", "waveform", "Speech, mono", "32 kbps"),
            PresetItem("podcast", "headphones", "Podcast", "96 kbps"),
        ]
        case .pdf: [
            PresetItem("screen", "display", "For screens", "72 dpi"),
            PresetItem("email", "envelope", "For email", "150 dpi"),
            PresetItem("print", "printer", "For print", "300 dpi"),
        ]
        case .video: [
            PresetItem("email", "envelope", "For email", "under 25 MB"),
            PresetItem("messages", "message", "For messages", "720p"),
            PresetItem("full-hd", "tv", "Full HD", "1080p"),
            PresetItem("smart", "sparkles", "Same quality, smaller", "HEVC"),
        ]
        case .archive: []
        }
    }

    /// One-click actions: right-click in Finder, the edge shelf, favourites.
    var quickActions: [QuickAction] {
        switch self {
        case .image: [
            QuickAction("image.jpg", "photo", "Convert to JPG", ["convert"], ["--to", "jpg"]),
            QuickAction("image.email", "arrow.down.right.and.arrow.up.left", "Shrink Image", ["shrink"], ["--preset", "email"]),
            QuickAction("image.png", "doc.richtext", "Convert to PNG", ["convert"], ["--to", "png"]),
            QuickAction("image.merge", "doc.on.doc", "Combine into One PDF", ["merge"], []),
        ]
        case .audio: [
            QuickAction("audio.mp3", "music.note", "Convert to MP3", ["convert"], ["--to", "mp3"]),
            QuickAction("audio.speech", "mic", "Shrink (Speech)", ["shrink"], ["--preset", "speech"]),
        ]
        case .pdf: [
            QuickAction("pdf.email", "arrow.down.right.and.arrow.up.left", "Shrink PDF", ["shrink"], ["--preset", "email"]),
            // Where to cut is your choice: this one opens the panel instead of running.
            QuickAction("pdf.split", "scissors", "Split into Parts…", ["pages"], ["--split-at"]),
            QuickAction("pdf.merge", "doc.on.doc", "Merge", ["merge"], []),
            QuickAction("pdf.ocr", "text.viewfinder", "Make Searchable", ["ocr"], []),
            QuickAction("pdf.jpg", "photo", "Pages to JPG", ["convert"], ["--to", "jpg"]),
        ]
        case .video: [
            QuickAction("video.email", "arrow.down.right.and.arrow.up.left", "Shrink Video", ["shrink"], ["--preset", "email"]),
            QuickAction("video.mp4", "film", "Convert to MP4", ["convert"], ["--to", "mp4"]),
            QuickAction("video.m4a", "music.note", "Extract Audio", ["convert"], ["--to", "m4a"]),
        ]
        case .archive: [
            QuickAction("archive.extract", "archivebox", "Extract", ["extract"], []),
        ]
        }
    }

    var symbol: String {
        switch self {
        case .image: "photo"
        case .pdf: "doc.text"
        case .audio: "music.note"
        case .video: "film"
        case .archive: "archivebox"
        }
    }
}

enum Tool { case convert, shrink, crop, trim, pages, extract, merge }

struct FormatTile: Identifiable {
    let id: String
    let label: String
    let detail: String
    init(_ id: String, _ label: String.LocalizationValue, _ detail: String.LocalizationValue) {
        (self.id, self.label, self.detail) = (id, L(label), L(detail))
    }

    /// Lossy picture formats get a quality slider.
    var isLossy: Bool { ["jpg", "webp", "heic", "pdf", "avif"].contains(id) }

    /// The text is read from the picture (OCR), not converted.
    var isRecognition: Bool { ["txt", "searchable"].contains(id) }
}

struct PresetItem: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let detail: String
    init(_ id: String, _ symbol: String, _ title: String.LocalizationValue, _ detail: String.LocalizationValue) {
        (self.id, self.symbol, self.title, self.detail) = (id, symbol, L(title), L(detail))
    }
}

struct QuickAction: Identifiable {
    let id: String
    let symbol: String
    let title: String
    /// `qc <command…> <files…> <flags…>`
    let command: [String]
    let flags: [String]
    init(_ id: String, _ symbol: String, _ title: String.LocalizationValue, _ command: [String], _ flags: [String]) {
        (self.id, self.symbol, self.title, self.command, self.flags) = (id, symbol, L(title), command, flags)
    }

    /// Converting to the format a file already has is pointless: such files are left out.
    /// Merging needs at least two files.
    func usable(for urls: [URL]) -> [URL] {
        if command == ["merge"] { return urls.count >= 2 ? urls : [] }
        guard command == ["convert"], let to = flags.last else { return urls }
        let same: Set<String> = to == "jpg" ? ["jpg", "jpeg"] : to == "mp4" ? ["mp4", "m4v"] : [to]
        return urls.filter { !same.contains($0.pathExtension.lowercased()) }
    }

    /// What to call it for these files: a shrink names what it shrinks, "Shrink HEIC".
    func title(for urls: [URL]) -> String {
        guard id.hasSuffix(".email") else { return title }
        let types = Set(urls.map { Self.type(of: $0) })
        guard types.count == 1, let type = types.first, !type.isEmpty else { return title }
        return L("Shrink \(type)")
    }

    /// "HEIC" for IMG_2041.heic; JPEG and TIF by their usual names.
    static func type(of url: URL) -> String {
        let ext = url.pathExtension.uppercased()
        return ["JPEG": "JPG", "TIF": "TIFF"][ext] ?? ext
    }

    /// Needs choices in the panel first (where to cut a PDF).
    var opensPanel: Bool { id == "pdf.split" }

    /// The Finder service (Info.plist NSServices) that runs this action. The Finder
    /// extension runs actions through these, so the app needs no other way in.
    /// These are the services' own (English) names, also when menus show them
    /// translated (nl.lproj/ServicesMenu.strings).
    var service: String? { Self.services[id] }

    static let openService = "Open in QuickConvert…"
    private static let services = [
        "image.jpg": "QuickConvert: Convert to JPG",
        "image.email": "QuickConvert: Shrink Image",
        "image.png": "QuickConvert: Convert to PNG",
        "audio.mp3": "QuickConvert: Convert to MP3",
        "audio.speech": "QuickConvert: Shrink (Speech)",
        "pdf.email": "QuickConvert: Shrink PDF",
        "pdf.split": "QuickConvert: Split into Parts…",
        "pdf.jpg": "QuickConvert: Pages to JPG",
        "video.email": "QuickConvert: Shrink Video",
        "video.mp4": "QuickConvert: Convert to MP4",
        "video.m4a": "QuickConvert: Extract Audio",
        "archive.extract": "QuickConvert: Extract",
        "pdf.merge": "QuickConvert: Merge PDFs",
        "pdf.ocr": "QuickConvert: Make Searchable",
        "image.merge": "QuickConvert: Combine into One PDF",
    ]

    static func find(_ id: String) -> QuickAction? {
        [Kind.image, .pdf, .audio, .video, .archive].lazy.flatMap(\.quickActions).first { $0.id == id }
    }
}

/// Shortcuts on the empty panel: pick a file, run straight away.
struct Favourite: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let action: String
    let kind: Kind

    static let all = [
        Favourite(id: "heic", symbol: "photo", title: L("HEIC → JPG"), action: "image.jpg", kind: .image),
        Favourite(id: "pdf", symbol: "arrow.down.right.and.arrow.up.left", title: L("Smaller PDF"), action: "pdf.email", kind: .pdf),
        Favourite(id: "merge", symbol: "doc.on.doc", title: L("Merge PDFs"), action: "pdf.merge", kind: .pdf),
        Favourite(id: "mp3", symbol: "music.note", title: L("Audio → MP3"), action: "audio.mp3", kind: .audio),
        Favourite(id: "mail", symbol: "arrow.down.right.and.arrow.up.left", title: L("Smaller video"), action: "video.email", kind: .video),
    ]
}

/// Where results go.
enum OutputLocation: String, CaseIterable, Identifiable {
    case beside, downloads, replace, ask
    var id: String { rawValue }
    var title: String {
        switch self {
        case .beside: L("Next to the original")
        case .downloads: L("In Downloads")
        case .replace: L("Replace the original")
        case .ask: L("Ask every time…")
        }
    }

    var detail: String {
        switch self {
        case .beside: L("In the same folder")
        case .downloads: L("Always in Downloads")
        case .replace: L("Old one to the Trash")
        case .ask: L("You pick the folder")
        }
    }

    var symbol: String {
        switch self {
        case .beside: "folder"
        case .downloads: "arrow.down.circle"
        case .replace: "arrow.triangle.2.circlepath"
        case .ask: "questionmark.folder"
        }
    }
}

/// A readable message for qc's error codes.
func errorMessage(code: String, message: String) -> String {
    switch code {
    case "not_found": L("The file can't be found (anymore).")
    case "unknown_format": L("QuickConvert doesn't know this kind of file.")
    case "unsupported": L("This conversion isn't possible (yet).")
    case "same_as_input": L("The result would overwrite the original.")
    case "invalid_crop": L("The frame falls outside the picture.")
    case "invalid_pages": L("Choose pages that exist, and leave at least one.")
    case "invalid_trim": L("The chosen part falls outside the file.")
    case "invalid_option": message.contains("no sound") ? L("This file has no sound.") : L("That isn't possible with this file.")
    case "encrypted": L("This PDF is protected with a password.")
    case "locked": L("This archive has a password.")
    case "wrong_password": L("That password is wrong.")
    case "archive_failed" where message.contains("empty"): L("This archive is empty.")
    case "archive_failed": L("Extracting failed. The archive is damaged, incomplete or of a kind QuickConvert doesn't know.")
    case "too_large": L("This file is too large to open safely. It may be damaged, or made to slow down your Mac.")
    case "no_space": L("There isn't enough free space on this disk.")
    case "skipped": L("Not done: QuickConvert had to stop at another file.")
    case "pdf_failed": L("This PDF can't be read.")
    case "no_text": L("No text was found, not even with text recognition.")
    case "no_gain": L("This file is already as small as it gets.")
    case "missing_tool" where message.contains("qc-ocr"): L("Text recognition is missing from this installation of QuickConvert.")
    case "missing_tool": L("Audio and video need ffmpeg. Install it with: brew install ffmpeg")
    case "tool_failed": L("Converting failed.")
    case "encode_failed": L("The result couldn't be saved.")
    case "decode_failed": L("This file seems damaged, or can't be read.")
    case "io" where message.contains("os error 1)") || message.contains("os error 13)")
        || message.localizedCaseInsensitiveContains("not permitted") || message.localizedCaseInsensitiveContains("permission denied"):
        L("QuickConvert isn't allowed in there. Give it access under the gear → Access to files.")
    case "io": L("The file couldn't be read or written.")
    default: message
    }
}

// MARK: - Formatting

func formatBytes(_ bytes: Int64) -> String {
    let mb = Double(bytes) / 1_000_000
    if mb >= 99_950 { return "\(Int((mb / 1000).rounded())) GB" }
    if mb >= 999.5 { return "\((mb / 1000).formatted(.number.precision(.fractionLength(1)))) GB" }
    if mb >= 100 { return "\(Int(mb.rounded())) MB" }
    if mb >= 1 { return "\(mb.formatted(.number.precision(.fractionLength(1)))) MB" }
    return "\(max(1, Int((mb * 1000).rounded()))) kB"
}

/// An archive needs a password: a zip can get one in the panel, RAR and 7z can't.
func lockedMessage(_ url: URL) -> String {
    url.pathExtension.lowercased() == "zip"
        ? L("This archive has a password. Open it on its own in QuickConvert to enter it.")
        : L("This archive has a password. QuickConvert can't extract RAR and 7z archives with a password.")
}

/// Size of a file, or of everything in a folder.
func diskSize(_ url: URL) -> Int64 {
    let keys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
    guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
    guard values.isDirectory == true else { return Int64(values.fileSize ?? 0) }
    let items = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys))
    var total: Int64 = 0
    while let item = items?.nextObject() as? URL {
        total += Int64((try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }
    return total
}

func formatTime(_ seconds: Double) -> String {
    let s = max(0, Int(seconds.rounded()))
    let (h, m, r) = (s / 3600, s % 3600 / 60, s % 60)
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%d:%02d", m, r)
}

/// "−75%" (smaller, good) or "+12%" (bigger).
func percentChange(_ after: Int64, from before: Int64) -> (text: String, smaller: Bool) {
    guard before > 0 else { return ("", true) }
    let p = Int(((Double(after) / Double(before) - 1) * 100).rounded())
    let sign = p > 0 ? "+" : p < 0 ? "−" : ""
    return ("\(sign)\(abs(p))%", p <= 0)
}

func relativeTime(_ date: Date) -> String {
    let s = Date().timeIntervalSince(date)
    if s < 60 { return L("just now") }
    if s < 3600 { return L("\(Int(s / 60)) min ago") }
    let cal = Calendar.current
    let time = date.formatted(.dateTime.hour().minute())
    if cal.isDateInToday(date) { return L("today \(time)") }
    if cal.isDateInYesterday(date) { return L("yesterday") }
    return date.formatted(.dateTime.day().month(.abbreviated))
}

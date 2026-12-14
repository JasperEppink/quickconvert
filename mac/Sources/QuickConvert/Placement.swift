import AppKit

/// Puts results where the user wants them (the engine always writes next to the original).
enum Placement {
    @MainActor
    static func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = L("Save here")
        panel.message = L("Where should the result go?")
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// `results`: per original, the files it produced. Originals without results are left alone.
    static func apply(_ location: OutputLocation, results: [(original: URL, outputs: [URL])], destination: URL?) -> [URL] {
        let fm = FileManager.default
        let outputs = results.flatMap(\.outputs)
        switch location {
        case .beside:
            return outputs
        case .downloads:
            guard let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return outputs }
            return move(outputs, to: downloads)
        case .ask:
            return destination.map { move(outputs, to: $0) } ?? outputs
        case .replace:
            // Each original that produced something goes to the Trash (so it can be put
            // back); a single result of the same type takes over its name.
            return results.flatMap { original, outs -> [URL] in
                guard !outs.isEmpty, (try? fm.trashItem(at: original, resultingItemURL: nil)) != nil else { return outs }
                if outs.count == 1, outs[0].pathExtension.lowercased() == original.pathExtension.lowercased(),
                   (try? fm.moveItem(at: outs[0], to: original)) != nil {
                    return [original]
                }
                return outs
            }
        }
    }

    /// Moves files into `folder`, adding " (1)", " (2)", … when a name is taken.
    static func move(_ urls: [URL], to folder: URL) -> [URL] {
        let fm = FileManager.default
        return urls.map { url in
            guard url.deletingLastPathComponent().standardizedFileURL != folder.standardizedFileURL else { return url }
            // A folder (unpacked archive) keeps its whole name: "v1.2 (1)", not "v1 (1).2".
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            let stem = isFolder ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
            let ext = isFolder ? "" : url.pathExtension
            var target = folder.appendingPathComponent(url.lastPathComponent)
            var n = 1
            while fm.fileExists(atPath: target.path) {
                target = folder.appendingPathComponent("\(stem) (\(n))").appendingPathExtension(ext)
                n += 1
            }
            return (try? fm.moveItem(at: url, to: target)) != nil ? target : url
        }
    }
}

/// Rough output sizes for the "≈ 1,2 MB" before running. Real sizes replace them afterwards.
enum Estimate {
    @MainActor
    static func size(for f: MediaFile, kind: Kind, tool: Tool, model: AppModel, preset: String?) -> Int64? {
        let size = Double(f.size)
        let w = Double(f.info?.width ?? 0), h = Double(f.info?.height ?? 0)
        let pixels = w * h
        let longest = max(w, h)
        let d = f.duration ?? 0
        let pages = Double(max(1, f.info?.pages ?? 1))

        func jpeg(_ px: Double, _ q: Double) -> Double { px * (0.4 + 2.6 * pow(q, 2.5)) / 8 }
        func scaled(_ maxSide: Double) -> Double { longest > maxSide ? pixels * pow(maxSide / longest, 2) : pixels }
        func bitrate(_ kbps: Double) -> Double { kbps * 1000 / 8 * d }

        let result: Double?
        switch (kind, tool) {
        case (.image, .convert):
            guard pixels > 0 else { return nil }
            let q = model.quality
            switch model.formats[.image] ?? "jpg" {
            case "jpg": result = jpeg(pixels, q)
            case "webp": result = jpeg(pixels, q) * 0.7
            case "heic": result = jpeg(pixels, q) * 0.5
            case "pdf": result = jpeg(pixels, q) + 2000
            case "png": result = f.ext == "png" ? size : pixels * 1.5
            case "tiff", "bmp": result = pixels * 3
            case "gif": result = pixels * 0.6
            case "txt": result = 2000
            default: result = nil
            }
        case (.image, .shrink):
            guard pixels > 0 else { return nil }
            switch preset {
            case "email": result = min(size, jpeg(scaled(2048), 0.8))
            case "messages": result = min(size, jpeg(scaled(1280), 0.75))
            case "web": result = min(size, jpeg(scaled(1600), 0.8) * 0.7)
            default: result = min(size * 0.9, f.ext == "png" ? size * 0.85 : jpeg(pixels, 0.8))
            }
        case (.image, .crop):
            result = size * Double(model.crop.width * model.crop.height)
        case (.audio, .convert):
            let kbps: Double = ["mp3": 192, "m4a": 192, "wav": 1411, "aiff": 1411, "flac": 800, "ogg": 128][model.formats[.audio] ?? ""] ?? 192
            result = bitrate(kbps)
        case (.audio, .shrink):
            let kbps: Double = ["speech": 64, "speech-mono": 32, "podcast": 96][preset ?? ""] ?? 96
            result = bitrate(kbps)
        case (.audio, .trim), (.video, .trim):
            result = size * (model.trimB - model.trimA)
        case (.video, .shrink):
            switch preset {
            case "email": result = min(24_000_000, size)
            case "messages": result = min(size, bitrate(2500))
            case "full-hd": result = min(size, bitrate(5000))
            default: result = size * 0.5
            }
        case (.video, .convert):
            switch model.formats[.video] ?? "mp4" {
            case "mp4": result = min(size, bitrate(6000))
            case "mov": result = min(size * 0.6, bitrate(4000))
            case "gif": result = d * 400_000
            case "m4a", "mp3": result = bitrate(192)
            case "webm": result = min(size, bitrate(6000)) * 0.6
            default: result = nil
            }
        case (.pdf, .shrink):
            let factor = ["screen": 0.25, "email": 0.46, "print": 0.83][preset ?? ""] ?? 0.5
            result = size * factor
        case (.pdf, .pages):
            let c = Double(model.pages.count)
            switch model.pdfMode {
            case 0: result = size * max(c, 1) / pages
            case 1: result = size * max(pages - c, 1) / pages
            default: result = size
            }
        case (.archive, .extract):
            result = f.info?.unpackedBytes.map(Double.init)
        case (.pdf, .convert) where model.formats[.pdf] == "searchable":
            result = size // the text layer adds little
        case (.pdf, .convert):
            let per: Double = ["jpg": 250_000, "png": 900_000, "txt": 3_000][model.formats[.pdf] ?? ""] ?? 250_000
            result = per * pages
        case (_, .merge):
            result = size
        default:
            result = nil
        }
        return result.map { Int64(max(1000, $0)) }
    }
}

import AppKit
import AVFoundation
import ImageIO
import PDFKit
import QuickLookThumbnailing

/// Pictures for the panel: thumbnails, an upright preview to crop on, a sound
/// waveform, frames from a video and PDF page thumbnails. All via macOS itself.
enum Previews {
    static func thumbnail(_ url: URL, size: CGFloat = 96) async -> NSImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: size, height: size),
            scale: NSScreen.main?.backingScaleFactor ?? 2,
            representationTypes: .thumbnail
        )
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    }

    /// The picture turned upright (EXIF), at most `maxPixels` on its longest side.
    static func upright(_ url: URL, maxPixels: Int = 1400) async -> NSImage? {
        await Task.detached(priority: .userInitiated) { () -> NSImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }.value
    }

    /// Loudness in `bars` buckets, 0…1. Empty when macOS can't read the file.
    static func waveform(_ url: URL, bars: Int = 70) async -> [Float] {
        await Task.detached(priority: .utility) { () -> [Float] in
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let reader = try? AVAssetReader(asset: asset) else { return [] }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: 8000,
            ])
            reader.add(output)
            guard reader.startReading() else { return [] }
            var samples: [Int16] = []
            while let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
                let length = CMBlockBufferGetDataLength(block)
                var chunk = [Int16](repeating: 0, count: length / 2)
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: &chunk)
                samples.append(contentsOf: chunk)
            }
            guard samples.count >= bars else { return [] }
            let per = samples.count / bars
            var levels = (0..<bars).map { i -> Float in
                let slice = samples[(i * per)..<((i + 1) * per)]
                let sum = slice.reduce(Float(0)) { $0 + Float($1) * Float($1) }
                return (sum / Float(slice.count)).squareRoot()
            }
            let peak = levels.max() ?? 1
            if peak > 0 { levels = levels.map { $0 / peak } }
            return levels
        }.value
    }

    /// `count` frames spread over a video, for the trim strip.
    static func frames(_ url: URL, count: Int = 7) async -> [NSImage] {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration), duration.seconds > 0 else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 200, height: 200)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        var images: [NSImage] = []
        for i in 0..<count {
            let t = CMTime(seconds: duration.seconds * (Double(i) + 0.5) / Double(count), preferredTimescale: 600)
            if let (cg, _) = try? await generator.image(at: t) {
                images.append(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
            }
        }
        return images
    }

}

/// PDF page thumbnails, made on demand: the pages on screen first, several at a
/// time, each shown as soon as it is ready. (Making them all before showing any
/// took long for scanned PDFs, so the page grid looked broken.)
final class PageRenderer: @unchecked Sendable {
    let pageCount: Int
    private let url: URL
    private let deliver: @MainActor (Int, NSImage) -> Void
    private let lock = NSLock()
    /// Requested pages; the last one is made first (what just scrolled into view).
    private var wanted: [Int] = []
    private var known = Set<Int>()
    private var running = 0
    private var idle: [PDFDocument] = []
    private var stopped = false
    private let workers = max(2, min(6, ProcessInfo.processInfo.activeProcessorCount - 2))

    /// Background work stops at this page; later pages are made when they scroll into view.
    static let prefetch = 200

    init?(url: URL, deliver: @escaping @MainActor (Int, NSImage) -> Void) {
        guard let doc = PDFDocument(url: url), !doc.isLocked, doc.pageCount > 0 else { return nil }
        self.url = url
        self.deliver = deliver
        pageCount = doc.pageCount
        idle = [doc]
        // Everything up to `prefetch`, page 1 first; pages asked for later jump the queue.
        request(Array((0..<min(pageCount, Self.prefetch)).reversed()))
    }

    func request(_ pages: [Int]) {
        lock.lock()
        for i in pages where i >= 0 && i < pageCount {
            if known.contains(i) {
                guard let at = wanted.lastIndex(of: i) else { continue } // already made or being made
                wanted.remove(at: at)
            }
            known.insert(i)
            wanted.append(i)
        }
        var start = 0
        while running < workers && running < wanted.count {
            running += 1
            start += 1
        }
        lock.unlock()
        for _ in 0..<start {
            DispatchQueue.global(qos: .userInitiated).async { self.work() }
        }
    }

    /// The panel closed or another file was opened.
    func stop() {
        lock.lock()
        stopped = true
        wanted = []
        lock.unlock()
    }

    private func work() {
        // PDFKit documents are not safe to share between threads: each worker has its own.
        let doc = take() ?? PDFDocument(url: url)
        while let i = next() {
            guard let image = doc?.page(at: i)?.thumbnail(of: CGSize(width: 140, height: 198), for: .cropBox) else { continue }
            let deliver = self.deliver
            DispatchQueue.main.async { MainActor.assumeIsolated { deliver(i, image) } }
        }
        if let doc { give(doc) }
    }

    private func take() -> PDFDocument? {
        lock.lock()
        defer { lock.unlock() }
        return idle.popLast()
    }

    private func give(_ doc: PDFDocument) {
        lock.lock()
        idle.append(doc)
        lock.unlock()
    }

    /// The next page to make, or nil, in which case this worker stops (counted in the same lock,
    /// so a request arriving now starts a new worker).
    private func next() -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, let i = wanted.popLast() else {
            running -= 1
            return nil
        }
        return i
    }
}

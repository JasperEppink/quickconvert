// qc-ocr: text recognition for qc, with macOS's own Vision framework (on this Mac,
// nothing goes online).
//
//   qc-ocr text <pdf|image> <out.txt>   the text, page by page
//   qc-ocr pdf  <pdf|image> <out.pdf>   a searchable PDF: every page looks as before,
//                                       with the recognised text invisibly on top, so
//                                       it can be searched, selected and copied
//
// Prints "progress <0…1>" lines on stdout and errors on stderr.
// Exit status: 0 done, 2 no text found, 1 failed, 64 wrong use.
import AppKit
import CoreText
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

struct Line {
    let text: String
    /// Fractions of the page, origin bottom-left (as Vision gives them).
    let box: CGRect
}

/// One page to read: how it looks (for the searchable PDF) and a picture to read from.
struct Page {
    let size: CGSize
    let draw: (CGContext) -> Void
    let picture: () -> CGImage?
    /// Already has real text (a PDF page that isn't a scan): leave it as it is.
    let hasText: Bool
}

func fail(_ message: String, _ status: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(status)
}

func report(_ fraction: Double) {
    FileHandle.standardOutput.write(Data(String(format: "progress %.3f\n", fraction).utf8))
}

let languages: [String] = {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    let supported = (try? request.supportedRecognitionLanguages()) ?? []
    // The Mac's own languages first, then common ones; each as Vision spells it.
    let wanted = Locale.preferredLanguages + ["en-US", "nl-NL", "de-DE", "fr-FR", "es-ES", "it-IT", "pt-BR"]
    var seen = Set<String>()
    return wanted
        .compactMap { lang in supported.first { $0 == lang } ?? supported.first { $0.hasPrefix(lang.prefix(2)) } }
        .filter { seen.insert($0).inserted }
}()

func recognize(_ image: CGImage) -> [Line] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    request.recognitionLanguages = languages
    do {
        try VNImageRequestHandler(cgImage: image).perform([request])
    } catch {
        fail("text recognition failed: \(error.localizedDescription)")
    }
    return (request.results ?? []).compactMap { observation in
        guard let best = observation.topCandidates(1).first else { return nil }
        return Line(text: best.string, box: observation.boundingBox)
    }
}

/// A picture of `size` points at about 300 dpi (at most 4000 pixels), white behind.
func render(size: CGSize, _ draw: (CGContext) -> Void) -> CGImage? {
    let scale = min(300.0 / 72.0, 4000.0 / max(size.width, size.height))
    let (w, h) = (Int(size.width * scale), Int(size.height * scale))
    guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    ctx.setFillColor(.white)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    ctx.scaleBy(x: scale, y: scale)
    draw(ctx)
    return ctx.makeImage()
}

/// Pages only point weakly at their document: keep it for the whole run.
var openDocument: PDFDocument?

func pdfPages(_ url: URL) -> [Page] {
    guard let doc = PDFDocument(url: url) else { fail("can't open the PDF") }
    openDocument = doc
    if doc.isLocked { fail("the PDF is protected with a password") }
    return (0..<doc.pageCount).compactMap { i in
        guard let page = doc.page(at: i) else { return nil }
        let box = page.bounds(for: .mediaBox)
        let turned = page.rotation % 180 != 0
        let size = turned ? CGSize(width: box.height, height: box.width) : box.size
        let draw: (CGContext) -> Void = { ctx in
            ctx.saveGState()
            page.transform(ctx, for: .mediaBox) // includes the page's rotation
            page.draw(with: .mediaBox, to: ctx)
            ctx.restoreGState()
        }
        let text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Page(size: size, draw: draw, picture: { render(size: size, draw) }, hasText: text.count > 20)
    }
}

func imagePage(_ url: URL) -> Page {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
              kCGImageSourceCreateThumbnailFromImageAlways: true,
              kCGImageSourceCreateThumbnailWithTransform: true, // upright, as the photo app shows it
              kCGImageSourceThumbnailMaxPixelSize: 6000,
          ] as CFDictionary) else { fail("can't read the picture") }
    // About A4 on the longest side, like qc's image → PDF.
    let scale = 842.0 / Double(max(image.width, image.height))
    let size = CGSize(width: Double(image.width) * scale, height: Double(image.height) * scale)
    // In the PDF as JPEG, so a photo doesn't become a huge uncompressed picture.
    let data = NSMutableData()
    var embedded = image
    if let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) {
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        if CGImageDestinationFinalize(dest), let provider = CGDataProvider(data: data),
           let jpeg = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) {
            embedded = jpeg
        }
    }
    return Page(size: size, draw: { $0.draw(embedded, in: CGRect(origin: .zero, size: size)) },
                picture: { image }, hasText: false)
}

/// The recognised text, invisible but searchable, where it is on the page.
func drawInvisible(_ lines: [Line], size: CGSize, in ctx: CGContext) {
    ctx.saveGState()
    ctx.setTextDrawingMode(.invisible)
    for line in lines {
        let rect = CGRect(x: line.box.minX * size.width, y: line.box.minY * size.height,
                          width: line.box.width * size.width, height: line.box.height * size.height)
        let font = CTFontCreateWithName("Helvetica" as CFString, max(1, rect.height * 0.8), nil)
        let text = CTLineCreateWithAttributedString(NSAttributedString(string: line.text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
        ]))
        let width = CTLineGetTypographicBounds(text, nil, nil, nil)
        // Stretch or squeeze the line to the width the words take on the page.
        ctx.textMatrix = CGAffineTransform(scaleX: width > 0 ? rect.width / width : 1, y: 1)
        ctx.textPosition = CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.2)
        CTLineDraw(text, ctx)
    }
    ctx.restoreGState()
}

// MARK: - Main

let args = CommandLine.arguments
guard args.count == 4, ["text", "pdf"].contains(args[1]) else {
    fail("usage: qc-ocr text|pdf <pdf or picture> <output>", 64)
}
let (mode, input, output) = (args[1], URL(fileURLWithPath: args[2]), URL(fileURLWithPath: args[3]))
let pages = input.pathExtension.lowercased() == "pdf" ? pdfPages(input) : [imagePage(input)]
if pages.isEmpty { fail("no pages", 2) }

if mode == "text" {
    var parts: [String] = []
    for (i, page) in pages.enumerated() {
        autoreleasepool {
            if let picture = page.picture() {
                parts.append(recognize(picture).map(\.text).joined(separator: "\n"))
            }
        }
        report(Double(i + 1) / Double(pages.count))
    }
    let text = parts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty { fail("no text found", 2) }
    do {
        try (text + "\n").write(to: output, atomically: false, encoding: .utf8)
    } catch {
        fail("can't write: \(error.localizedDescription)")
    }
} else {
    var first = CGRect(origin: .zero, size: pages[0].size)
    guard let pdf = CGContext(output as CFURL, mediaBox: &first, nil) else { fail("can't make the PDF") }
    var found = false
    for (i, page) in pages.enumerated() {
        autoreleasepool {
            let box = CGRect(origin: .zero, size: page.size)
            pdf.beginPDFPage([kCGPDFContextMediaBox as String: box] as CFDictionary)
            page.draw(pdf)
            if page.hasText {
                found = true
            } else if let picture = page.picture() {
                let lines = recognize(picture)
                found = found || !lines.isEmpty
                drawInvisible(lines, size: page.size, in: pdf)
            }
            pdf.endPDFPage()
        }
        report(Double(i + 1) / Double(pages.count))
    }
    pdf.closePDF()
    if !found { fail("no text found", 2) }
}

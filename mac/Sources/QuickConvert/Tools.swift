import SwiftUI

/// What's under the tabs: depends on the tool.
struct ToolBody: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.tool {
            case .convert: ConvertTool(model: model)
            case .shrink: PresetList(model: model)
            case .crop: CropTool(model: model)
            case .trim: TrimTool(model: model)
            case .pages: PagesTool(model: model)
            case .extract: ExtractTool(model: model)
            case .merge: MergeTool(model: model)
            case nil: EmptyView()
            }
        }
        .disabled(model.isBusy)
    }
}

// MARK: - Convert

private struct ConvertTool: View {
    let model: AppModel

    var body: some View {
        let kind = model.kind ?? .image
        let current = model.isBatch ? "" : (model.file?.ext ?? "")
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(kind.tiles) { tile in
                if tile.id == current {
                    TileLabel(title: tile.label, detail: L("Current format"), selected: false).opacity(0.45)
                } else {
                    Button { model.formats[kind] = tile.id } label: {
                        TileLabel(title: tile.label, detail: tile.detail, selected: model.formats[kind] == tile.id)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        if let tile = model.formatTile, tile.isRecognition {
            Text(tile.id == "searchable"
                 ? L("The pages look the same; the text in them gets recognized, so you can search and copy it. On your own Mac.")
                 : L("The text gets recognized, also in scans and photos. On your own Mac: nothing goes to the internet."))
                .font(.system(size: 11.5))
                .foregroundStyle(Color.secondaryText)
                .padding(.horizontal, 2)
                .fixedSize(horizontal: false, vertical: true)
        } else if kind == .image, let tile = model.formatTile {
            if tile.isLossy {
                QualitySlider(model: model)
            } else {
                Text("\(tile.label) is lossless: you lose nothing, but the file gets bigger.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                    .padding(.horizontal, 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ToggleRow(title: L("Remove location and camera info"),
                      isOn: Binding(get: { model.stripMetadata }, set: { model.stripMetadata = $0 }))
        }
    }
}

private struct TileLabel: View {
    let title: String
    let detail: String
    let selected: Bool

    var body: some View {
        VStack(spacing: 1) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(selected ? Color.accentColor : Color.primary)
            Text(detail)
                .font(.system(size: 10.5))
                .foregroundStyle(Color.secondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 9)
        .padding(.bottom, 8)
        .padding(.horizontal, 6)
        .card(14, selected: selected)
        .contentShape(RoundedRectangle(cornerRadius: 14))
    }
}

private struct QualitySlider: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text("Quality").foregroundStyle(Color.secondaryText)
                Spacer()
                Text(verbatim: "\(Int((model.quality * 100).rounded()))").fontWeight(.semibold).monospacedDigit()
            }
            .font(.system(size: 12))
            Slider(value: Binding(get: { model.quality }, set: { model.quality = $0 }), in: 0.3...1)
                .controlSize(.small)
            HStack {
                Text("Smaller file")
                Spacer()
                Text("Better quality")
            }
            .font(.system(size: 10.5))
            .foregroundStyle(Color.tertiaryText)
        }
        .padding(.horizontal, 2)
        .padding(.top, 2)
    }
}

struct ToggleRow: View {
    let title: String
    let isOn: Binding<Bool>

    var body: some View {
        HStack {
            Text(title).font(.system(size: 12.5))
            Spacer()
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 2)
    }
}

// MARK: - Shrink

private struct PresetList: View {
    let model: AppModel

    var body: some View {
        let kind = model.kind ?? .image
        VStack(spacing: 6) {
            ForEach(Array(kind.presets.enumerated()), id: \.element.id) { i, preset in
                let on = i == model.presetIndex
                Button { model.presetIndex = i } label: {
                    HStack(spacing: 10) {
                        Image(systemName: preset.symbol)
                            .font(.system(size: 14))
                            .foregroundStyle(on ? Color.white : Color.secondaryText)
                            .frame(width: 28, height: 28)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? Color.accentColor : Color.fill2))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(preset.title).font(.system(size: 12.5, weight: .semibold))
                            Text(preset.detail).font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                        }
                        Spacer(minLength: 0)
                        if let size = model.estimate(preset: preset.id) {
                            Text("≈ \(formatBytes(size))")
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundStyle(Color.secondaryText)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .card(14, selected: on)
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
            }
        }
    }

}

// MARK: - Crop

private struct CropTool: View {
    let model: AppModel
    private let ratios = ["Free", "1:1", "4:3", "3:2", "16:9", "9:16"]

    var body: some View {
        HStack(spacing: 5) {
            ForEach(ratios, id: \.self) { r in
                Chip(title: r == "Free" ? L("Free") : r, selected: model.ratio == r) { model.setRatio(r) }
            }
        }
        CropCanvas(model: model)
            .frame(height: 206)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        if let r = model.cropPixels {
            Text(verbatim: "\(r.w) × \(r.h) px")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Color.secondaryText)
                .frame(maxWidth: .infinity)
        }
    }
}

private struct CropCanvas: View {
    let model: AppModel

    var body: some View {
        GeometryReader { geo in
            let image = model.file?.preview
            let frame = fitted(image?.size ?? CGSize(width: 4, height: 3), in: geo.size)
            ZStack(alignment: .topLeading) {
                Color.black
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                let box = CGRect(
                    x: frame.minX + model.crop.minX * frame.width,
                    y: frame.minY + model.crop.minY * frame.height,
                    width: model.crop.width * frame.width,
                    height: model.crop.height * frame.height
                )
                // Darken everything outside the box.
                Path { p in
                    p.addRect(CGRect(origin: .zero, size: geo.size))
                    p.addRect(box)
                }
                .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
                CropBox(model: model, box: box, frame: frame)
            }
        }
    }

    private func fitted(_ size: CGSize, in area: CGSize) -> CGRect {
        let scale = min(area.width / max(size.width, 1), area.height / max(size.height, 1))
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: (area.width - w) / 2, y: (area.height - h) / 2, width: w, height: h)
    }
}

/// The white frame with rule-of-thirds lines and corner handles.
private struct CropBox: View {
    let model: AppModel
    let box: CGRect
    let frame: CGRect

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .strokeBorder(Color.white, lineWidth: 1.5)
                .background(thirds)
                .frame(width: box.width, height: box.height)
                .contentShape(Rectangle())
                .offset(x: box.minX, y: box.minY)
                .gesture(move)
            ForEach(0..<4, id: \.self) { corner in
                handle(corner)
            }
        }
    }

    private var thirds: some View {
        Path { p in
            for i in 1...2 {
                let x = box.width * CGFloat(i) / 3, y = box.height * CGFloat(i) / 3
                p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: box.height))
                p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: box.width, y: y))
            }
        }
        .stroke(Color.white.opacity(0.45), lineWidth: 1)
    }

    private var move: some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { v in
                let start = model.cropDragStart ?? model.crop
                model.cropDragStart = start
                var r = start
                r.origin.x = min(1 - r.width, max(0, start.minX + v.translation.width / frame.width))
                r.origin.y = min(1 - r.height, max(0, start.minY + v.translation.height / frame.height))
                model.crop = r
            }
            .onEnded { _ in model.cropDragStart = nil }
    }

    /// Corners: 0 top-left, 1 top-right, 2 bottom-left, 3 bottom-right.
    private func handle(_ corner: Int) -> some View {
        let left = corner % 2 == 0, top = corner < 2
        let x = left ? box.minX : box.maxX, y = top ? box.minY : box.maxY
        return CornerShape(left: left, top: top)
            .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .square))
            .frame(width: 14, height: 14)
            .padding(8)
            .contentShape(Rectangle())
            .position(x: x + (left ? 4 : -4), y: y + (top ? 4 : -4))
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { v in resize(corner: corner, by: v.translation) }
                    .onEnded { _ in model.cropDragStart = nil }
            )
    }

    private func resize(corner: Int, by t: CGSize) {
        let start = model.cropDragStart ?? model.crop
        model.cropDragStart = start
        let left = corner % 2 == 0, top = corner < 2
        let minSize = 0.05
        var x0 = start.minX, y0 = start.minY, x1 = start.maxX, y1 = start.maxY
        let dx = t.width / frame.width, dy = t.height / frame.height
        if left { x0 = min(x1 - minSize, max(0, x0 + dx)) } else { x1 = max(x0 + minSize, min(1, x1 + dx)) }
        if top { y0 = min(y1 - minSize, max(0, y0 + dy)) } else { y1 = max(y0 + minSize, min(1, y1 + dy)) }
        if let ratio = model.lockedRatio {
            // Keep the chosen shape: follow the width, adjust the height from the fixed corner.
            var w = x1 - x0, h = w / ratio
            let room = top ? y1 : 1 - y0
            if h > room { h = room; w = h * ratio }
            if left { x0 = x1 - w } else { x1 = x0 + w }
            if top { y0 = y1 - h } else { y1 = y0 + h }
        }
        model.crop = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

private struct CornerShape: Shape {
    let left: Bool
    let top: Bool

    func path(in r: CGRect) -> Path {
        var p = Path()
        let cx = left ? r.minX : r.maxX, cy = top ? r.minY : r.maxY
        p.move(to: CGPoint(x: cx, y: top ? r.maxY : r.minY))
        p.addLine(to: CGPoint(x: cx, y: cy))
        p.addLine(to: CGPoint(x: left ? r.maxX : r.minX, y: cy))
        return p
    }
}

// MARK: - Trim

private struct TrimTool: View {
    let model: AppModel

    var body: some View {
        TrimStrip(model: model).frame(height: 60)
        let d = model.file?.duration ?? 0
        HStack {
            Text(formatTime(d * model.trimA))
            Spacer()
            HStack(spacing: 8) {
                Button { model.togglePlayback() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 12))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.fill2))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(model.isPlaying ? L("Stop") : L("Play the chosen part"))
                .keyboardShortcut(.space, modifiers: [])
                Text(formatTime(d * (model.trimB - model.trimA))).fontWeight(.semibold).foregroundStyle(Color.primary)
            }
            Spacer()
            Text(formatTime(d * model.trimB))
        }
        .font(.system(size: 11.5))
        .monospacedDigit()
        .foregroundStyle(Color.secondaryText)
        if model.kind == .audio {
            ToggleRow(title: L("Fade in and out"), isOn: Binding(get: { model.fade }, set: { model.fade = $0 }))
        }
    }
}

private struct TrimStrip: View {
    let model: AppModel

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let a = model.trimA * w, b = model.trimB * w
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.fill2)
                strip(geo.size)
                Rectangle().fill(Color.black.opacity(0.42)).frame(width: max(0, a))
                Rectangle().fill(Color.black.opacity(0.42)).frame(width: max(0, w - b)).offset(x: b)
                // The yellow window with thick side handles.
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(red: 1, green: 0.8, blue: 0), lineWidth: 3)
                    .overlay(alignment: .leading) { handleBar }
                    .overlay(alignment: .trailing) { handleBar }
                    .frame(width: b - a + 24, height: geo.size.height)
                    .offset(x: a - 12)
                    .allowsHitTesting(false)
                if let ph = model.playhead {
                    Rectangle().fill(Color.white).frame(width: 2, height: geo.size.height + 4)
                        .shadow(color: .black.opacity(0.5), radius: 1.5)
                        .offset(x: ph * w - 1, y: -2)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .gesture(drag(width: w))
        }
    }

    private var handleBar: some View {
        Rectangle()
            .fill(Color(red: 1, green: 0.8, blue: 0))
            .frame(width: 12)
            .overlay(Capsule().fill(Color.black.opacity(0.55)).frame(width: 2, height: 16))
    }

    @ViewBuilder
    private func strip(_ size: CGSize) -> some View {
        if model.kind == .video, let frames = model.file?.frames, !frames.isEmpty {
            HStack(spacing: 0) {
                ForEach(Array(frames.enumerated()), id: \.offset) { _, img in
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: size.width / CGFloat(frames.count), height: size.height)
                        .clipped()
                }
            }
        } else {
            let levels = model.file?.waveform ?? []
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<70, id: \.self) { i in
                    let level = levels.isEmpty ? 0.15 : CGFloat(levels[min(i, levels.count - 1)])
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color.secondaryText)
                        .frame(height: max(4, min(48, 6 + level * 42)))
                }
            }
            .frame(width: size.width - 8, height: size.height)
            .offset(x: 4)
        }
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { v in
                let x = min(1, max(0, v.location.x / width))
                if model.trimDrag == nil {
                    let sx = v.startLocation.x
                    let da = abs(sx - model.trimA * width), db = abs(sx - model.trimB * width)
                    let start = sx / width
                    let mode: TrimDrag.Mode = min(da, db) < 16 ? (da <= db ? .start : .end)
                        : (start > model.trimA && start < model.trimB) ? .move : (start < model.trimA ? .start : .end)
                    model.trimDrag = TrimDrag(mode: mode, x: start, a: model.trimA, b: model.trimB)
                    model.stopPlayback()
                }
                guard let d = model.trimDrag else { return }
                let gap = 0.02
                switch d.mode {
                case .start: model.trimA = min(x, model.trimB - gap)
                case .end: model.trimB = max(x, model.trimA + gap)
                case .move:
                    let delta = min(1 - d.b, max(-d.a, x - d.x))
                    model.trimA = d.a + delta
                    model.trimB = d.b + delta
                }
            }
            .onEnded { _ in model.trimDrag = nil }
    }
}

// MARK: - Pages

private struct PagesTool: View {
    let model: AppModel

    var body: some View {
        Segmented(items: [String(localized: "pages.extract", defaultValue: "Extract"), L("Delete"), L("Split"), L("Rotate")], selected: model.pdfMode) { model.pdfMode = $0 }
        let file = model.file
        let thumbs = file?.pageThumbs ?? [:]
        let loading = !(file?.pagesUnavailable ?? true)
        let cutting = model.pdfMode == 2
        let turning = model.pdfMode == 3
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(0..<model.pageCount, id: \.self) { i in
                    PageTile(
                        index: i,
                        image: thumbs[i],
                        loading: loading,
                        selected: !cutting && !turning && model.pages.contains(i),
                        part: cutting && !model.cuts.isEmpty ? model.part(of: i) : nil,
                        cutBefore: cutting && model.cuts.contains(i),
                        rotation: turning ? model.rotations[i] ?? 0 : 0
                    ) {
                        if cutting {
                            model.toggleCut(i)
                        } else if turning {
                            model.turn(i)
                        } else {
                            model.togglePage(i, range: NSEvent.modifierFlags.contains(.shift))
                        }
                    }
                    .onAppear { file?.showPage(i) }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .frame(maxHeight: model.pageCount > 8 ? 272 : nil)
        .fixedSize(horizontal: false, vertical: model.pageCount <= 8)
        if cutting {
            CutSummary(model: model)
        } else if turning {
            VStack(alignment: .leading, spacing: 6) {
                Text("Click a page to turn it a quarter turn.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                HStack(spacing: 6) {
                    SmallButton(title: L("Rotate all"), symbol: "rotate.right") { model.turnAll() }
                    if !model.rotations.isEmpty {
                        SmallButton(title: L("Clear")) { model.rotations = [:] }
                    }
                }
            }
            .padding(.horizontal, 2)
        } else {
            (Text("Click pages to select them. ") + Text("⇧").fontWeight(.semibold) + Text("-click selects a range."))
                .font(.system(size: 11.5))
                .foregroundStyle(Color.secondaryText)
                .padding(.horizontal, 2)
        }
    }
}

/// Under the pages while cutting: what the parts will be, and shortcuts.
private struct CutSummary: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.cuts.isEmpty {
                Text("Click the page where a new part should start.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
            } else {
                FlowRow(spacing: 5) {
                    ForEach(Array(model.parts.enumerated()), id: \.offset) { i, part in
                        Text(verbatim: part.first == part.last ? "p. \(part.first + 1)" : "p. \(part.first + 1)–\(part.last + 1)")
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(partColor(i).opacity(0.18)))
                            .foregroundStyle(partColor(i))
                    }
                }
            }
            HStack(spacing: 6) {
                if model.pageCount > 2 {
                    SmallButton(title: L("Every page separately")) { model.cuts = Set(1..<model.pageCount) }
                }
                if !model.cuts.isEmpty {
                    SmallButton(title: L("Clear cuts")) { model.cuts = [] }
                }
            }
        }
        .padding(.horizontal, 2)
    }
}

/// Colours that tell the parts apart.
func partColor(_ i: Int) -> Color {
    let colors: [NSColor] = [.systemBlue, .systemOrange, .systemGreen, .systemPurple, .systemPink, .systemTeal, .systemBrown, .systemIndigo]
    return Color(nsColor: colors[i % colors.count])
}

private struct PageTile: View {
    let index: Int
    let image: NSImage?
    /// No picture yet, but one is on its way.
    let loading: Bool
    let selected: Bool
    /// While cutting: the part this page belongs to.
    let part: Int?
    /// While cutting: a new part starts here.
    let cutBefore: Bool
    /// While turning: how far this page will be turned, in degrees clockwise.
    var rotation = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                ZStack(alignment: .bottom) {
                    Color.white
                    if let image {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                            .rotationEffect(.degrees(Double(rotation)))
                            // On its side, a portrait page has to shrink to fit the tile.
                            .scaleEffect(rotation % 180 == 0 ? 1 : 0.71)
                            .animation(.easeOut(duration: 0.18), value: rotation)
                    } else if loading {
                        ProgressView()
                            .controlSize(.small)
                            .colorScheme(.light)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    Text(verbatim: "\(index + 1)")
                        .font(.system(size: 9))
                        .foregroundStyle(Color(white: 0.45))
                        .padding(.horizontal, 4)
                        .background(Capsule().fill(Color.white.opacity(0.85)))
                        .padding(.bottom, 3)
                }
                if rotation != 0 {
                    Image(systemName: "rotate.right.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(Color.accentColor))
                        .padding(4)
                } else if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(Color.accentColor))
                        .padding(4)
                } else if let part {
                    Text(verbatim: "\(part + 1)")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(partColor(part)))
                        .padding(4)
                }
            }
            .aspectRatio(210 / 297, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(border, lineWidth: selected || part != nil || rotation != 0 ? 2.5 : 0.5)
            )
            .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
            .overlay(alignment: .leading) {
                if cutBefore {
                    // The cut, in the gap before this page.
                    ZStack {
                        Capsule().fill(Color.primary.opacity(0.75)).frame(width: 2)
                        Image(systemName: "scissors")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(Color.primary.opacity(0.85)))
                    }
                    .offset(x: -6)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(part != nil || cutBefore ? (index == 0 ? "" : cutBefore ? L("Don't cut here") : L("Start a new part here")) : "")
    }

    private var border: Color {
        if selected || rotation != 0 { return .accentColor }
        if let part { return partColor(part) }
        return .black.opacity(0.15)
    }
}

// MARK: - Extract

/// What's in the archive, and what comes out.
private struct ExtractTool: View {
    let model: AppModel
    private let shown = 6

    var body: some View {
        if model.askPassword {
            PasswordBox(model: model)
        }
        if model.isBatch {
            note(L("Each archive is extracted next to itself: into a folder of its own, or as a single file when there's only one thing inside."))
        } else if let file = model.file, let contents = file.info?.contents {
            VStack(spacing: 0) {
                ForEach(contents.prefix(shown), id: \.self) { entry in
                    EntryRow(entry: entry)
                }
                if contents.count > shown {
                    Text(contents.count >= 50 ? L("and many more") : L("and \(contents.count - shown) more"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 39)
                        .padding(.vertical, 5)
                }
            }
            .padding(.vertical, 4)
            .card(14)
            HStack(spacing: 6) {
                Image(systemName: "arrow.turn.down.right")
                Text(outcome(file: file, contents: contents))
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Color.secondaryText)
            .padding(.horizontal, 4)
        } else {
            note(L("Looking inside…"))
        }
        if !ExtractCheck.warnings(for: model.files).isEmpty {
            // Looks again every few seconds: the user may be making room.
            TimelineView(.periodic(from: .now, by: 3)) { _ in
                VStack(spacing: 8) {
                    ForEach(ExtractCheck.warnings(for: model.files), id: \.self) { warning($0) }
                }
            }
        }
    }

    private func warning(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.warn)
                .accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .card(14)
    }

    /// Mirrors the engine: one thing inside comes out as itself, more go in a folder.
    private func outcome(file: MediaFile, contents: [String]) -> String {
        if contents.count == 1, let only = contents.first {
            return only.hasSuffix("/") ? L("Comes out as the folder ‘\(String(only.dropLast()))’") : L("Comes out as ‘\(only)’")
        }
        return L("Goes into a new folder ‘\(archiveBaseName(file.url))’")
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Color.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .card(14)
    }
}

/// A zip that turned out to be locked: type the password, Return unpacks.
private struct PasswordBox: View {
    let model: AppModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "lock.fill").foregroundStyle(Color.warn)
                Text("This archive has a password").font(.system(size: 12.5, weight: .semibold))
            }
            SecureField("Password", text: Binding(get: { model.password }, set: {
                model.password = $0
                model.wrongPassword = false
            }))
            .textFieldStyle(.roundedBorder)
            .focused($focused)
            .onSubmit { if model.canRun { model.run() } }
            if model.wrongPassword {
                Text("That password is wrong. Please try again.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.warn)
            }
        }
        .padding(12)
        .card(14)
        .onAppear { focused = true }
    }
}

private struct EntryRow: View {
    let entry: String

    var body: some View {
        let folder = entry.hasSuffix("/")
        let name = folder ? String(entry.dropLast()) : entry
        HStack(spacing: 9) {
            Image(systemName: folder ? "folder.fill" : Kind.of(URL(fileURLWithPath: name))?.symbol ?? "doc")
                .font(.system(size: 12.5))
                .foregroundStyle(folder ? Color.accentColor : Color.secondaryText)
                .frame(width: 20)
            Text(name)
                .font(.system(size: 12.5))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }
}

/// "Foto's.zip" → "Foto's", "backup.tar.gz" → "backup" (as the engine names the folder).
func archiveBaseName(_ url: URL) -> String {
    let name = url.lastPathComponent
    let lower = name.lowercased()
    for suffix in [".tar.gz", ".tar.bz2", ".tar.xz", ".tgz", ".tbz2", ".tbz", ".txz", ".zip", ".rar", ".7z", ".tar"]
    where lower.hasSuffix(suffix) {
        let stem = String(name.dropLast(suffix.count))
        return stem.trimmingCharacters(in: .whitespaces).isEmpty ? L("Archive") : stem
    }
    return name
}

// MARK: - Merge

/// The files in the order they'll be in the PDF; arrows move them.
private struct MergeTool: View {
    let model: AppModel

    var body: some View {
        let files = model.files
        VStack(spacing: 0) {
            ForEach(Array(files.enumerated()), id: \.element.id) { i, file in
                HStack(spacing: 9) {
                    Text(verbatim: "\(i + 1)")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.secondaryText)
                        .frame(width: 16)
                    Thumb(image: file.thumbnail, kind: file.kind, size: 26)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(file.name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                        Text(file.kind == .pdf ? file.info?.pages.map { $0 == 1 ? L("1 page") : L("\($0) pages") } ?? "PDF" : L("Picture, 1 page"))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                    }
                    Spacer(minLength: 0)
                    IconButton(symbol: "chevron.up", help: L("Move up")) { model.move(i, by: -1) }
                        .opacity(i == 0 ? 0.25 : 1)
                        .disabled(i == 0)
                    IconButton(symbol: "chevron.down", help: L("Move down")) { model.move(i, by: 1) }
                        .opacity(i == files.count - 1 ? 0.25 : 1)
                        .disabled(i == files.count - 1)
                    if files.count > 2 {
                        IconButton(symbol: "xmark", help: L("Leave out")) { model.remove(i) }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            }
        }
        .padding(.vertical, 4)
        .card(14)
        Text(files.count < 2
             ? L("Drop another PDF or picture here.")
             : L("Goes next to ‘\(files[0].name)’ as ‘\(files[0].url.deletingPathExtension().lastPathComponent) (merged).pdf’."))
            .font(.system(size: 11.5))
            .foregroundStyle(Color.secondaryText)
            .padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
    }
}

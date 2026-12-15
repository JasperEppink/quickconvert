import SwiftUI
import UniformTypeIdentifiers

/// The panel under the menu-bar icon.
struct PanelView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Header(model: model)
            if let file = model.file {
                FileCard(model: model, file: file)
                if let notice = model.notice {
                    Text(notice).font(.system(size: 11.5)).foregroundStyle(Color.warn).padding(.horizontal, 2)
                }
                content(file)
            } else {
                HomeView(model: model)
            }
        }
        .padding(14)
        .frame(width: 364)
        .foregroundStyle(Color.primary)
        .glass(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .dropDestination(for: URL.self) { urls, _ in
            model.open(urls)
            return true
        } isTargeted: { model.dropHot = $0 }
    }

    @ViewBuilder
    private func content(_ file: MediaFile) -> some View {
        switch model.phase {
        case .done(let result):
            DoneView(model: model, result: result)
        case .failed(let message):
            FailedView(model: model, message: message)
        case .edit, .busy:
            if let problem = file.problem, !model.isBatch {
                Text(problem)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(10)
            } else {
                if model.visibleTabs.count > 1 {
                    Segmented(items: model.visibleTabs.map(\.title), selected: model.tab) { i in
                        model.stopPlayback()
                        model.tab = i
                        model.presetIndex = 0
                    }
                }
                ToolBody(model: model)
                Footer(model: model)
            }
        }
    }
}

private struct Header: View {
    let model: AppModel

    var body: some View {
        HStack {
            HStack(spacing: 8) {
                AppIcon()
                Text("QuickConvert").font(.system(size: 13, weight: .semibold))
            }
            Spacer()
            HStack(spacing: 2) {
                if model.file != nil {
                    IconButton(symbol: "arrow.uturn.backward", help: L("Other file")) { model.clear() }
                }
                SettingsMenu(model: model)
            }
        }
        .padding(.horizontal, 2)
    }
}

private struct SettingsMenu: View {
    let model: AppModel

    var body: some View {
        Menu {
            Toggle("Open with ⌥Space", isOn: Binding(get: { model.hotKeyEnabled }, set: { model.hotKeyEnabled = $0 }))
            Toggle("Open at login", isOn: Binding(get: { LoginItem.isEnabled }, set: { LoginItem.set($0) }))
            Picker("Save results", selection: Binding(get: { model.location }, set: { model.location = $0 })) {
                ForEach(OutputLocation.allCases) { Text($0.title).tag($0) }
            }
            Button(DiskAccess.granted ? L("Access to files ✓") : L("Access to files…")) {
                PanelController.shared.hide()
                Welcome.shared.show()
            }
            Button(FinderMenu.isEnabled ? L("Finder menu ✓") : L("Turn on Finder menu…")) {
                PanelController.shared.hide()
                FinderMenu.manage()
            }
            Divider()
            if Updates.available {
                Button("Check for updates…") {
                    PanelController.shared.hide()
                    Updates.check()
                }
            }
            Button("Support QuickConvert…") {
                PanelController.shared.hide()
                Support.open()
            }
            Button("About QuickConvert") {
                PanelController.shared.hide()
                About.show()
            }
            Button("Quit QuickConvert") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.secondaryText)
                .frame(width: 26, height: 26)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Settings")
    }
}

// MARK: - Empty panel

private struct HomeView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DropZone(model: model)
            if let notice = model.notice {
                Text(notice).font(.system(size: 11.5)).foregroundStyle(Color.warn).padding(.horizontal, 2)
            }
            SectionTitle(text: L("Favorite actions"))
            FlowRow(spacing: 6) {
                ForEach(Favourite.all) { fav in
                    Button { pickAndRun(fav) } label: {
                        HStack(spacing: 5) {
                            Image(systemName: fav.symbol)
                            Text(fav.title)
                        }
                        .font(.system(size: 12))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .card(999)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            let recents = model.recentFiles.prefix(3)
            if !recents.isEmpty {
                SectionTitle(text: L("Recent"))
                VStack(spacing: 0) {
                    ForEach(Array(recents)) { RecentRow(recent: $0) }
                }
            }
        }
    }

    private func pickAndRun(_ fav: Favourite) {
        guard let action = QuickAction.find(fav.action) else { return }
        let urls = FilePicker.pick(kind: fav.kind)
        guard !urls.isEmpty else { return }
        model.open(urls)
        if let i = model.visibleTabs.firstIndex(where: { tab in
            switch (tab.tool, action.command.first) {
            case (.convert, "convert"), (.shrink, "shrink"), (.pages, "pages"), (.merge, "merge"): true
            default: false
            }
        }) {
            model.tab = i
        }
        // Mirror the action's choice in the panel, then run it.
        if action.flags.first == "--to", let to = action.flags.last { model.formats[fav.kind] = to }
        if action.flags.first == "--preset", let p = action.flags.last,
           let i = fav.kind.presets.firstIndex(where: { $0.id == p }) { model.presetIndex = i }
        model.run()
    }
}

private struct DropZone: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "square.and.arrow.down")
                .font(.system(size: 22))
                .foregroundStyle(model.dropHot ? Color.accentColor : Color.secondaryText)
                .frame(width: 46, height: 46)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.fill2))
                .padding(.bottom, 4)
            Text("Drop files here").font(.system(size: 14, weight: .semibold))
            Text("or onto the screen edge, or right-click in Finder")
                .font(.system(size: 12))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.secondaryText)
            SmallButton(title: L("Choose files…")) {
                let urls = FilePicker.pick(kind: nil)
                if !urls.isEmpty { model.open(urls) }
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 26)
        .padding(.bottom, 18)
        .padding(.horizontal, 16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(model.dropHot ? Color.accentColor.opacity(0.12) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(model.dropHot ? Color.accentColor : Color.tertiaryText,
                              style: StrokeStyle(lineWidth: 1.5, dash: model.dropHot ? [] : [5, 4]))
        )
        .animation(.easeOut(duration: 0.12), value: model.dropHot)
    }
}

private struct RecentRow: View {
    let recent: Recent
    @StateObject private var thumb = ThumbLoader()

    var body: some View {
        HStack(spacing: 10) {
            Thumb(image: thumb.image, kind: Kind.of(recent.url) ?? .image, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(recent.url.lastPathComponent)
                    .font(.system(size: 12.5))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(formatBytes(recent.bytes)) · \(relativeTime(recent.date))")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
            }
            Spacer(minLength: 0)
            IconButton(symbol: "folder", help: L("Show in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([recent.url])
            }
        }
        .padding(6)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { NSWorkspace.shared.open(recent.url) }
        .task { await thumb.load(recent.url) }
    }
}

@MainActor
final class ThumbLoader: ObservableObject {
    @Published var image: NSImage?
    func load(_ url: URL) async {
        if image == nil { image = await Previews.thumbnail(url, size: 56) }
    }
}

// MARK: - The file

private struct FileCard: View {
    let model: AppModel
    let file: MediaFile

    var body: some View {
        HStack(spacing: 12) {
            Thumb(image: file.thumbnail, kind: file.kind, size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.isBatch ? L("\(file.name) and \(model.files.count - 1) more") : file.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(model.isBatch
                     ? L("\(model.files.count) files · \(formatBytes(model.files.reduce(0) { $0 + $1.size }))")
                     : "\(file.meta) · \(formatBytes(file.size))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            IconButton(symbol: "xmark", help: L("Close this file")) { model.clear() }
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .card(16)
    }
}

// MARK: - Footer, done, failed

private struct Footer: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 10) {
            Divider().opacity(0.6)
            HStack {
                sizes
                Spacer()
                Menu {
                    ForEach(OutputLocation.allCases) { loc in
                        Button {
                            model.location = loc
                        } label: {
                            if loc == model.location { Label(loc.title, systemImage: "checkmark") } else { Text(loc.title) }
                        }
                    }
                } label: {
                    Text(model.location.title).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.horizontal, 2)
            switch model.phase {
            case .busy(let p):
                ProgressCapsule(fraction: p) { model.cancel() }
            default:
                PrimaryButton(title: model.actionLabel, enabled: model.canRun) { model.run() }
            }
        }
    }

    @ViewBuilder private var sizes: some View {
        let before = model.files.reduce(Int64(0)) { $0 + $1.size }
        HStack(spacing: 6) {
            Text(formatBytes(before))
            Image(systemName: "arrow.right").font(.system(size: 10))
            if let after = model.estimate, model.kind == .archive {
                // Unpacking always makes it bigger: that's the point, so no red percentage.
                Text(formatBytes(after)).fontWeight(.semibold).foregroundStyle(Color.primary)
                Text("extracted")
            } else if let after = model.estimate {
                Text("≈ \(formatBytes(after))").fontWeight(.semibold).foregroundStyle(Color.primary)
                let change = percentChange(after, from: before)
                Pill(text: change.text, good: change.smaller)
            } else {
                Text("…")
            }
        }
        .font(.system(size: 12.5))
        .monospacedDigit()
        .foregroundStyle(Color.secondaryText)
    }
}

private struct DoneView: View {
    let model: AppModel
    let result: RunResult

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "checkmark")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(Circle().fill(Color(nsColor: .systemGreen)))
            Text("Done").font(.system(size: 15, weight: .semibold)).padding(.top, 4)
            Text(result.outputs.count == 1 ? result.outputs[0].lastPathComponent : L("\(result.outputs.count) files"))
                .font(.system(size: 12))
                .foregroundStyle(Color.secondaryText)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            HStack(spacing: 6) {
                if model.kind == .archive {
                    Text("\(formatBytes(result.bytesAfter)) extracted")
                } else {
                    Text(formatBytes(result.bytesAfter))
                    let change = percentChange(result.bytesAfter, from: result.bytesBefore)
                    Pill(text: change.text, good: change.smaller)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(Color.secondaryText)
            ForEach(result.problems, id: \.self) { p in
                Text(p).font(.system(size: 11)).foregroundStyle(Color.warn).multilineTextAlignment(.center)
            }
            HStack(spacing: 8) {
                SmallButton(title: L("Show in Finder"), symbol: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting(result.outputs)
                }
                SmallButton(title: L("Another action")) { model.again() }
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 14)
        .padding(.bottom, 4)
    }
}

private struct FailedView: View {
    let model: AppModel
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 26))
                .foregroundStyle(Color.warn)
            Text(message)
                .font(.system(size: 12.5))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            SmallButton(title: L("Back")) { model.phase = .edit }
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }
}

/// Lays out children in rows, wrapping like CSS flex-wrap.
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 336
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += row + spacing
                row = 0
            }
            x += size.width + spacing
            row = max(row, size.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += row + spacing
                row = 0
            }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

enum FilePicker {
    static let archives: [UTType] = ["zip", "rar", "7z", "tar", "tgz", "gz", "bz2", "xz"]
        .compactMap { UTType(filenameExtension: $0) }

    @MainActor
    static func pick(kind: Kind?) -> [URL] {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        switch kind {
        case .image: panel.allowedContentTypes = [.image]
        case .pdf: panel.allowedContentTypes = [.pdf]
        case .audio: panel.allowedContentTypes = [.audio]
        case .video: panel.allowedContentTypes = [.movie]
        case .archive: panel.allowedContentTypes = archives
        case nil: panel.allowedContentTypes = [.image, .pdf, .audio, .movie] + archives
        }
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.urls : []
    }
}

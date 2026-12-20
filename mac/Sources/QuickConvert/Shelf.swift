import AppKit
import Observation
import SwiftUI

/// The shelf at the right edge of the screen: it peeks out as soon as a file is
/// being dragged anywhere, slides open near the edge, and runs the action you drop on.
@MainActor @Observable
final class Shelf {
    static let shared = Shelf()

    enum State { case hidden, peek, open }

    var urls: [URL] = []
    var kind: Kind?
    var hot: String?
    /// Where each drop target sits in the shelf window (top-left origin), from SwiftUI.
    @ObservationIgnored var targetFrames: [String: CGRect] = [:]
    @ObservationIgnored private(set) var state: State = .hidden
    @ObservationIgnored private var window: NSPanel?
    @ObservationIgnored private var screen: NSScreen?

    // Drag tracking (global mouse events; no special permission needed).
    @ObservationIgnored private var dragCountAtMouseDown = 0
    @ObservationIgnored private var dragging = false
    @ObservationIgnored private var monitors: [Any] = []

    static let width: CGFloat = 214
    static let overhang: CGFloat = 30

    func startWatching() {
        let drag = NSPasteboard(name: .drag)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.dragCountAtMouseDown = drag.changeCount
                self?.dragging = false
            }
        } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in
            MainActor.assumeIsolated { self?.dragged() }
        } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            MainActor.assumeIsolated { self?.ended() }
        } as Any)
    }

    private func dragged() {
        let pasteboard = NSPasteboard(name: .drag)
        if !dragging {
            guard pasteboard.changeCount != dragCountAtMouseDown,
                  let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
                  let first = urls.first(where: { Kind.of($0) != nil }), let kind = Kind.of(first) else { return }
            dragging = true
            self.urls = urls.filter { Kind.of($0) == kind }
            self.kind = kind
            hot = nil
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        self.screen = screen
        guard let screen else { return }
        set(screen.frame.maxX - mouse.x < 300 ? .open : .peek)
    }

    private func ended() {
        guard dragging else { return }
        dragging = false
        // A drop on the shelf arrives around the same moment: give it time first.
        let wait = hot == nil ? 300 : 1500
        Task {
            try? await Task.sleep(for: .milliseconds(wait))
            if !self.dragging { set(.hidden) }
        }
    }

    /// The drop target at `point` (shelf window coordinates, top-left origin).
    func target(at point: CGPoint) -> String? {
        targetFrames.first { $0.value.insetBy(dx: -4, dy: -3).contains(point) }?.key
    }

    func drop(_ target: String, urls dropped: [URL]) {
        let urls = (dropped.isEmpty ? self.urls : dropped).filter { Kind.of($0) == kind }
        NSLog("QuickConvert shelf: drop on \(target), \(urls.count) file(s)")
        hot = nil
        dragging = false
        set(.hidden)
        if target == "open" {
            AppModel.shared.open(urls)
        } else if let action = QuickAction.find(target) {
            AppModel.shared.runQuick(action, on: urls)
        }
    }

    private func set(_ new: State) {
        // Only animate on a change; drag events arrive many times a second.
        guard new != state else { return }
        let window = self.window ?? makeWindow()
        self.window = window
        let wasHidden = state == .hidden
        state = new
        let target = frame(for: new, window: window)
        if wasHidden && new != .hidden {
            window.setFrame(frame(for: .hidden, window: window), display: false)
            window.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.1)
            window.animator().setFrame(target, display: true)
        }, completionHandler: {
            Task { @MainActor in
                if self.state == .hidden { window.orderOut(nil) }
            }
        })
    }

    private func frame(for state: State, window: NSWindow) -> NSRect {
        let screen = self.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let height = max(120, window.contentView?.fittingSize.height ?? 220)
        let y = screen.frame.midY - height / 2
        let x: CGFloat = switch state {
        case .hidden: screen.frame.maxX + 10
        case .peek: screen.frame.maxX - 22
        case .open: screen.frame.maxX - Self.width
        }
        return NSRect(x: x, y: y, width: Self.width + Self.overhang, height: height)
    }

    private func makeWindow() -> NSPanel {
        let host = ShelfHost(rootView: ShelfContent(shelf: self))
        host.shelf = self
        host.registerForDraggedTypes([.fileURL])
        host.sizingOptions = [.intrinsicContentSize]
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width + Self.overhang, height: 220),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.level = .statusBar
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        // Mostly see-through glass: without this, drags fall through to what's behind.
        w.ignoresMouseEvents = false
        w.contentView = host
        return w
    }
}

/// Receives the dragged files itself (AppKit), so a drop is handled on the spot:
/// highlight the target under the pointer, read the files from the pasteboard on release.
final class ShelfHost: NSHostingView<ShelfContent> {
    weak var shelf: Shelf?

    private func targetID(_ sender: NSDraggingInfo) -> String? {
        shelf?.target(at: convert(sender.draggingLocation, from: nil))
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        NSLog("QuickConvert shelf: drag entered")
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let id = targetID(sender)
        if shelf?.hot != id { shelf?.hot = id }
        return id == nil ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        shelf?.hot = nil
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        targetID(sender) != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let shelf, let id = targetID(sender) ?? shelf.hot else { return false }
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        shelf.drop(id, urls: urls)
        return true
    }
}

/// Collects the drop targets' frames.
private struct TargetFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

struct ShelfContent: View {
    let shelf: Shelf

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                AppIcon()
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 4)
            ForEach((shelf.kind?.quickActions ?? []).filter { !$0.usable(for: shelf.urls).isEmpty }) { action in
                Target(shelf: shelf, id: action.id, symbol: action.symbol, title: action.title(for: shelf.urls))
            }
            Target(shelf: shelf, id: "open", symbol: "slider.horizontal.3", title: L("More options…"))
        }
        .padding(12)
        .frame(width: Shelf.width, alignment: .leading)
        // Round on all sides; the right edge sits past the screen edge, so only
        // the left corners show.
        .padding(.trailing, Shelf.overhang)
        .foregroundStyle(Color.primary)
        .glass(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .coordinateSpace(name: "shelf")
        .onPreferenceChange(TargetFrames.self) { frames in
            MainActor.assumeIsolated { shelf.targetFrames = frames }
        }
    }

    private var title: String {
        let urls = shelf.urls
        guard let first = urls.first else { return "" }
        return urls.count == 1 ? first.lastPathComponent : L("\(urls.count) files")
    }
}

private struct Target: View {
    let shelf: Shelf
    let id: String
    let symbol: String
    let title: String

    var body: some View {
        let hot = shelf.hot == id
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(hot ? Color.accentColor : Color.secondaryText)
                .frame(width: 22)
            Text(title).font(.system(size: 12.5, weight: .medium))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(hot ? Color.accentColor.opacity(0.14) : Color.clear))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(hot ? Color.accentColor : Color.tertiaryText, style: StrokeStyle(lineWidth: 1.5, dash: hot ? [] : [5, 4]))
        )
        .background(GeometryReader { geo in
            Color.clear.preference(key: TargetFrames.self, value: [id: geo.frame(in: .named("shelf"))])
        })
        .scaleEffect(hot ? 1.03 : 1)
        .animation(.easeOut(duration: 0.1), value: hot)
    }
}

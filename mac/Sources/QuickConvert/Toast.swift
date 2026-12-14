import AppKit
import Observation
import SwiftUI

/// The notification in the top-right corner for one-click actions: shows live
/// progress (which system notifications can't), then the result.
@MainActor @Observable
final class Toast {
    static let shared = Toast()

    enum Content {
        case busy(title: String, detail: String, progress: Double)
        case done(title: String, detail: String, outputs: [URL])
        case failed(title: String, detail: String)
    }

    var content: Content?
    @ObservationIgnored private var window: NSPanel?
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    func show(_ content: Content) {
        self.content = content
        hideTask?.cancel()
        let window = self.window ?? makeWindow()
        self.window = window
        if !window.isVisible {
            place(window, offscreen: true)
            window.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.3
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.05)
                window.animator().setFrame(frame(for: window, offscreen: false), display: true)
            }
        }
        switch content {
        case .busy: break
        case .done, .failed:
            hideTask = Task {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { hide() }
            }
        }
    }

    func hide() {
        guard let window, window.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            window.animator().setFrame(frame(for: window, offscreen: true), display: true)
        }, completionHandler: {
            Task { @MainActor in window.orderOut(nil) }
        })
    }

    func clicked() {
        if case .done(_, _, let outputs) = content {
            NSWorkspace.shared.activateFileViewerSelecting(outputs)
        }
        hide()
    }

    private func makeWindow() -> NSPanel {
        let host = NSHostingView(rootView: ToastContent(toast: self))
        host.sizingOptions = [.intrinsicContentSize]
        host.setFrameSize(host.fittingSize)
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 356, height: 80),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.level = .statusBar
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        w.ignoresMouseEvents = false
        w.contentView = host
        return w
    }

    private func frame(for window: NSWindow, offscreen: Bool) -> NSRect {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let size = window.contentView?.fittingSize ?? NSSize(width: 356, height: 80)
        let x = offscreen ? screen.frame.maxX + 20 : screen.visibleFrame.maxX - size.width - 10
        return NSRect(x: x, y: screen.visibleFrame.maxY - size.height - 6, width: size.width, height: size.height)
    }

    private func place(_ window: NSWindow, offscreen: Bool) {
        window.setFrame(frame(for: window, offscreen: offscreen), display: false)
    }
}

struct ToastContent: View {
    let toast: Toast

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            AppIcon(size: 38)
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text("QuickConvert").font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Text(isBusy ? L("working") : L("now")).font(.system(size: 11.5)).foregroundStyle(Color.secondaryText)
                }
                switch toast.content {
                case .busy(let title, let detail, let progress):
                    Text("\(title)…").font(.system(size: 12.5))
                    Text(detail).font(.system(size: 12)).foregroundStyle(Color.secondaryText).lineLimit(1)
                    GeometryReader { geo in
                        Capsule().fill(Color.fill2)
                        Capsule().fill(Color.accentColor).frame(width: max(4, geo.size.width * progress))
                    }
                    .frame(height: 4)
                    .padding(.top, 7)
                case .done(let title, let detail, _):
                    Text(title).font(.system(size: 12.5)).lineLimit(2)
                    Text(detail).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                case .failed(let title, let detail):
                    Text(title).font(.system(size: 12.5))
                    Text(detail).font(.system(size: 12)).foregroundStyle(Color.warn).lineLimit(3)
                case nil:
                    EmptyView()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 356, alignment: .leading)
        .foregroundStyle(Color.primary)
        .glass(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { toast.clicked() }
    }

    private var isBusy: Bool {
        if case .busy = toast.content { true } else { false }
    }
}

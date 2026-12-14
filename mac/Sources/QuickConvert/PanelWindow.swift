import AppKit
import SwiftUI

/// Borderless, transparent panel that can take keyboard focus without
/// activating the app (like Spotlight), and keeps its top edge in place while
/// its content grows or shrinks.
final class FloatingPanel: NSPanel {
    var topLeft: NSPoint?
    var onEscape: (() -> Void)?

    init(content: NSViewController) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 364, height: 400),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        // Mostly see-through glass: without this, clicks and drops fall through.
        ignoresMouseEvents = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        contentViewController = content
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        var r = frameRect
        if let topLeft {
            r.origin = NSPoint(x: topLeft.x, y: topLeft.y - r.height)
        }
        super.setFrame(r, display: flag)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

/// Shows and hides the panel under the menu-bar icon.
@MainActor
final class PanelController {
    static let shared = PanelController()

    private var panel: FloatingPanel?
    private var outsideClick: [Any] = []
    private var dragCountAtMouseDown = 0
    private var lastOutsideHide = Date.distantPast
    weak var statusButton: NSStatusBarButton?

    var isVisible: Bool { panel?.isVisible ?? false }

    func toggle() {
        if isVisible {
            hide()
        } else if Date().timeIntervalSince(lastOutsideHide) > 0.4 {
            // (A click on the icon also counts as a click outside the panel; don't reopen it.)
            show()
        }
    }

    func show() {
        if let panel, panel.isVisible {
            panel.makeKey()
            clickPoint = nil
            return
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        position(panel)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            panel.animator().alphaValue = 1
        }
        statusButton?.highlight(true)
        if outsideClick.isEmpty {
            // A click in another app closes the panel; dragging a file from there to the
            // panel doesn't. So decide on mouse-up: was something being dragged?
            let drag = NSPasteboard(name: .drag)
            outsideClick.append(NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
                MainActor.assumeIsolated { self?.dragCountAtMouseDown = drag.changeCount }
            } as Any)
            outsideClick.append(NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, drag.changeCount == self.dragCountAtMouseDown else { return }
                    self.hideUnlessBusy()
                }
            } as Any)
            outsideClick.append(NSEvent.addGlobalMonitorForEvents(matching: .rightMouseDown) { [weak self] _ in
                MainActor.assumeIsolated { self?.hideUnlessBusy() }
            } as Any)
        }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        AppModel.shared.stopPlayback()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: {
            Task { @MainActor in panel.orderOut(nil) }
        })
        statusButton?.highlight(false)
        outsideClick.forEach(NSEvent.removeMonitor)
        outsideClick = []
    }

    /// A click elsewhere closes the panel, but not while a job runs or a file is
    /// being dragged towards it.
    private func hideUnlessBusy() {
        if AppModel.shared.isBusy { return }
        lastOutsideHide = Date()
        hide()
    }

    private func makePanel() -> FloatingPanel {
        // The window follows the SwiftUI content's size as it changes.
        let host = NSHostingController(rootView: PanelView(model: AppModel.shared))
        host.sizingOptions = [.preferredContentSize]
        let panel = FloatingPanel(content: host)
        panel.onEscape = { [weak self] in self?.hide() }
        return panel
    }

    /// Where the menu-bar icon was clicked, if that's how the panel was opened.
    var clickPoint: NSPoint?

    /// Just under the menu-bar icon, kept on screen. macOS 26 draws menu-bar icons
    /// in Control Centre, and AppKit may report a meaningless place for them; so:
    /// 1. under the click on the icon, when opened that way;
    /// 2. under the icon, when its reported place is really at the top of a screen;
    /// 3. otherwise the top-right corner of the screen with the mouse.
    private func position(_ panel: FloatingPanel) {
        let width: CGFloat = 364
        let mouse = NSEvent.mouseLocation
        var screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        var x = screen.visibleFrame.maxX - width - 10
        var top = screen.visibleFrame.maxY - 6

        if let click = clickPoint, let s = NSScreen.screens.first(where: { NSMouseInRect(click, $0.frame, false) }) {
            screen = s
            x = click.x - 30
            top = s.visibleFrame.maxY - 6
        } else if let button = statusButton, let window = button.window {
            let r = window.convertToScreen(button.convert(button.bounds, to: nil))
            let atTop = NSScreen.screens.first { s in
                r.midX > s.frame.minX && r.midX < s.frame.maxX && r.maxY >= s.visibleFrame.maxY - 1 && r.maxY <= s.frame.maxY + 1
            }
            if let s = atTop {
                screen = s
                x = r.minX - 14
                top = s.visibleFrame.maxY - 6
            } else {
                NSLog("QuickConvert: menu-bar icon reported at \(NSStringFromRect(r)); using the corner")
            }
        }
        clickPoint = nil
        x = max(screen.visibleFrame.minX + 8, min(x, screen.visibleFrame.maxX - width - 8))
        panel.topLeft = NSPoint(x: x, y: top)
        panel.setFrame(NSRect(x: x, y: top - panel.frame.height, width: width, height: panel.frame.height), display: true)
    }
}

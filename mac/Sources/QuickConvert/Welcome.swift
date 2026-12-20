import AppKit
import Observation
import SwiftUI

/// Access to files goes per folder: the first time QuickConvert (or the qc, ffmpeg
/// and sips it starts) works in Desktop, Documents, Downloads, iCloud Drive or on
/// another disk, macOS asks once (Info.plist says why). No Full Disk Access: since
/// macOS 27.3 Apple discourages it, and there's no reliable way to check for it.
enum FolderAccess {
    /// Privacy & Security, where Files & Folders is: for a folder once refused.
    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// The welcome window: how to use the app, and getting file access sorted.
/// Shows on first launch; later via the gear menu.
@MainActor @Observable
final class Welcome {
    static let shared = Welcome()

    var finderMenu = FinderMenu.isEnabled
    @ObservationIgnored private var window: NSWindow?
    @ObservationIgnored private var host: NSHostingView<AnyView>?
    @ObservationIgnored private var timer: Timer?

    private static let seenKey = "welcomeSeen"

    func showOnFirstLaunch() {
        if !UserDefaults.standard.bool(forKey: Self.seenKey) {
            show(activate: false)
        }
    }

    /// `activate`: bring the app forward (when asked for from the menu). At launch the
    /// window just appears, without taking the keyboard from what you're doing.
    func show(activate: Bool = true) {
        let window = self.window ?? makeWindow()
        self.window = window
        fitWindow()
        window.center()
        if activate {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderFrontRegardless()
        }
        // Notice when the Finder menu is switched on in System Settings.
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.finderMenu = FinderMenu.isEnabled
            }
        }
    }

    func done() {
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        // Left by older versions, when Full Disk Access could be skipped.
        UserDefaults.standard.removeObject(forKey: "accessSkipped")
        timer?.invalidate()
        timer = nil
        window?.orderOut(nil)
    }

    /// A fixed size from the content, set only when the content changes. (Letting the
    /// window follow SwiftUI's size continuously loops with the title bar's safe area.)
    private func fitWindow() {
        guard let window, host != nil else { return }
        // The size SwiftUI wants for this content at its 460-point width.
        let size = NSHostingController(rootView: WelcomeView(welcome: self).ignoresSafeArea())
            .sizeThatFits(in: NSSize(width: 460, height: 2000))
        guard size.width > 0, size.height > 0, window.contentLayoutRect.size != size else { return }
        let top = window.frame.maxY
        window.setContentSize(size)
        if window.isVisible { window.setFrameTopLeftPoint(NSPoint(x: window.frame.minX, y: top)) }
    }

    private func makeWindow() -> NSWindow {
        let host = NSHostingView(rootView: AnyView(WelcomeView(welcome: self).ignoresSafeArea()))
        host.sizingOptions = []
        self.host = host
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 600),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.contentView = host
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        // An ordinary window: System Settings and Finder must be able to come in front of it.
        w.level = .normal
        w.isReleasedWhenClosed = false
        // The zoom-in animation stays stuck at 90% when the window appears without
        // activating the app (as it does at launch).
        w.animationBehavior = .none
        w.title = L("Welcome to QuickConvert")
        return w
    }
}

struct WelcomeView: View {
    let welcome: Welcome

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                AppIcon(size: 52)
                Text("Welcome to QuickConvert").font(.system(size: 20, weight: .semibold))
                Text("Convert, shrink, merge and more.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
            }

            VStack(alignment: .leading, spacing: 7) {
                HowRow(symbol: "menubar.rectangle", text: L("Click ⇄ in the menu bar and drop a file in it."))
                HowRow(symbol: "arrow.right.to.line", text: L("Or drag a file to the right edge of your screen."))
                HowRow(symbol: "contextualmenu.and.cursorarrow", text: L("Or right-click a file in Finder → QuickConvert."))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            AccessCard()

            LocationChoice(model: AppModel.shared)

            VStack(spacing: 8) {
                ToggleRow(title: L("Open QuickConvert at login"),
                          isOn: Binding(get: { LoginItem.isEnabled }, set: { LoginItem.set($0) }))
                FinderMenuRow(welcome: welcome)
            }

            PrimaryButton(title: L("Get started"), enabled: true) { welcome.done() }
        }
        .padding(.horizontal, 28)
        .padding(.top, 30) // room for the window's close button
        .padding(.bottom, 18)
        .frame(width: 460)
        .foregroundStyle(Color.primary)
    }
}

/// QuickConvert in Finder's right-click menu: switched on by the user in System Settings.
private struct FinderMenuRow: View {
    let welcome: Welcome

    var body: some View {
        HStack {
            Text("QuickConvert in Finder's right-click menu").font(.system(size: 12.5))
            Spacer()
            if welcome.finderMenu {
                Label("On", systemImage: "checkmark").font(.system(size: 12)).foregroundStyle(Color.good)
            } else {
                SmallButton(title: L("Turn on…")) { FinderMenu.manage() }
            }
        }
        .padding(.horizontal, 2)
    }
}

private struct HowRow: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundStyle(Color.accentColor)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.accentColor.opacity(0.12)))
            Text(text).font(.system(size: 13))
        }
    }
}

/// What to expect from macOS the first time QuickConvert works in a folder.
private struct AccessCard: View {
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield")
                .font(.system(size: 20))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 4) {
                Text("Your files, your say").font(.system(size: 13.5, weight: .semibold))
                Text("The first time QuickConvert works in a folder like Desktop, Documents or Downloads, macOS asks if that's OK. Click Allow: it asks once per folder.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Text("Clicked Don't Allow? Turn it on under Files & Folders.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    SmallButton(title: L("Settings…")) { FolderAccess.openSettings() }
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(16, selected: false)
    }
}

/// "Save results", chosen once up front (also under the gear and in the panel).
private struct LocationChoice: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Where should results go?").font(.system(size: 13.5, weight: .semibold))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(OutputLocation.allCases) { loc in
                    let on = model.location == loc
                    Button { model.location = loc } label: {
                        HStack(spacing: 10) {
                            Image(systemName: loc.symbol)
                                .font(.system(size: 15))
                                .foregroundStyle(on ? Color.white : Color.secondaryText)
                                .frame(width: 28, height: 28)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? Color.accentColor : Color.fill2))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(loc.title.replacingOccurrences(of: "…", with: ""))
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(loc.detail).font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .card(14, selected: on)
                        .contentShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("You can always change this under the gear or at the bottom of the panel.")
                .font(.system(size: 11))
                .foregroundStyle(Color.tertiaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

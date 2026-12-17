import AppKit

/// Menu-bar app: an icon in the menu bar, no Dock icon.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private let services = ServiceProvider()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let args = CommandLine.arguments
        #if DEBUG || QC_SNAPSHOTS
        if let i = args.firstIndex(of: "--snapshot"), args.count > i + 2 {
            Snapshots.run(outDir: URL(fileURLWithPath: args[i + 1]), script: args[i + 2])
            return
        }
        #endif

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "arrow.left.arrow.right", accessibilityDescription: "QuickConvert")
            image?.isTemplate = true
            button.image = image
            button.target = self
            button.action = #selector(statusItemClicked)
            PanelController.shared.statusButton = button
        }

        let model = AppModel.shared
        model.showPanel = { PanelController.shared.show() }
        model.hidePanel = { PanelController.shared.hide() }

        let hotKey = HotKey { [weak self] in
            Task { @MainActor in self?.hotKeyPressed() }
        }
        self.hotKey = hotKey
        if model.hotKeyEnabled { hotKey.register() }
        model.onHotKeyChange = { on in on ? hotKey.register() : hotKey.unregister() }

        NSApp.servicesProvider = services
        NSUpdateDynamicServices()

        Shelf.shared.startWatching()
        Welcome.shared.showOnFirstLaunch()
        Updates.start()

        // Files passed on the command line (`open -a QuickConvert file.pdf`, development).
        let files = args.dropFirst().filter { !$0.hasPrefix("-") && FileManager.default.fileExists(atPath: $0) }
        if !files.isEmpty { model.open(files.map { URL(fileURLWithPath: $0) }) }
    }

    /// Files dropped on the app icon or opened with "Open With".
    func application(_ application: NSApplication, open urls: [URL]) {
        AppModel.shared.open(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        PanelController.shared.show()
        return false
    }

    @objc private func statusItemClicked() {
        PanelController.shared.clickPoint = NSEvent.mouseLocation
        PanelController.shared.toggle()
    }

    /// ⌥Space: with files selected in Finder, open them; otherwise toggle the panel.
    private func hotKeyPressed() {
        let panel = PanelController.shared
        if FinderSelection.isFinderFrontmost {
            let urls = FinderSelection.urls().filter { Kind.of($0) != nil }
            if !urls.isEmpty {
                let current = AppModel.shared.files.map(\.url)
                if panel.isVisible && current == urls {
                    panel.hide()
                } else {
                    AppModel.shared.open(urls)
                }
                return
            }
        }
        panel.toggle()
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}

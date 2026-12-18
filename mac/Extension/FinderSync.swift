import Cocoa
import FinderSync

/// "QuickConvert" in Finder's right-click menu, with the actions that fit the
/// selected files. A Finder extension runs in a sandbox, so it does no work itself:
/// each item calls the app's Finder service for that action (as Diensten does).
final class FinderSync: FIFinderSync {
    /// Menu item tags point into this list (Finder copies menu items; only the tag survives).
    private let ids: [String] = ["open"] + [Kind.image, .pdf, .audio, .video, .archive].flatMap(\.quickActions).map(\.id)

    override init() {
        super.init()
        // Every folder, so the menu is there for any file.
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/")]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForItems,
              let urls = FIFinderSyncController.default().selectedItemURLs(),
              let first = urls.first(where: { Kind.of($0) != nil }),
              let kind = Kind.of(first) else { return nil }
        let files = urls.filter { Kind.of($0) == kind }

        let actions = NSMenu(title: "QuickConvert")
        for action in kind.quickActions where !action.usable(for: files).isEmpty && action.service != nil {
            actions.addItem(item(action.title(for: files), symbol: action.symbol, id: action.id))
        }
        actions.addItem(.separator())
        actions.addItem(item(L("More options…"), symbol: "slider.horizontal.3", id: "open"))

        let root = NSMenuItem(title: "QuickConvert", action: nil, keyEquivalent: "")
        root.image = NSImage(systemSymbolName: "arrow.left.arrow.right", accessibilityDescription: nil)
        root.submenu = actions
        let menu = NSMenu(title: "")
        menu.addItem(root)
        return menu
    }

    private func item(_ title: String, symbol: String, id: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        item.tag = ids.firstIndex(of: id) ?? 0
        return item
    }

    @objc private func run(_ sender: NSMenuItem) {
        let urls = FIFinderSyncController.default().selectedItemURLs() ?? []
        guard !urls.isEmpty, ids.indices.contains(sender.tag) else { return }
        let id = ids[sender.tag]
        let service = id == "open" ? QuickAction.openService : QuickAction.find(id)?.service
        guard let service else { return }
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.writeObjects(urls as [NSURL])
        if !NSPerformService(service, pasteboard) {
            NSLog("QuickConvert Finder: service \(service) failed")
        }
        pasteboard.releaseGlobally()
    }
}

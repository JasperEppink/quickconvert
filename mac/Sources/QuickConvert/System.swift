import AppKit
import Carbon.HIToolbox
import FinderSync
import ServiceManagement

/// A system-wide shortcut (⌥Space by default) through Carbon's hot-key API,
/// which needs no Accessibility permission.
final class HotKey {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue().action()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func register(keyCode: Int = kVK_Space, modifiers: Int = optionKey) {
        unregister()
        let id = EventHotKeyID(signature: OSType(0x5143_4B59), id: 1) // "QCKY"
        RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &ref)
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}

/// The files selected in Finder (asks for Automation permission the first time).
enum FinderSelection {
    static var isFinderFrontmost: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
    }

    static func urls() -> [URL] {
        let source = """
        tell application "Finder"
            set out to ""
            repeat with f in (selection as alias list)
                set out to out & POSIX path of f & linefeed
            end repeat
            return out
        end tell
        """
        var error: NSDictionary?
        guard let result = NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue else { return [] }
        return result.split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
    }
}

/// "Start bij inloggen".
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("QuickConvert: login item: \(error.localizedDescription)")
        }
    }
}

/// Finder's right-click menu (Snelle acties / Diensten). Each entry in Info.plist's
/// NSServices names one of these methods.
final class ServiceProvider: NSObject {
    private func run(_ id: String, _ pasteboard: NSPasteboard) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        Task { @MainActor in
            if id == "open" {
                AppModel.shared.open(urls)
            } else if let action = QuickAction.find(id) {
                AppModel.shared.runQuick(action, on: urls)
            }
        }
    }

    @objc func openInQuickConvert(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("open", p) }
    @objc func imageToJPG(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("image.jpg", p) }
    @objc func imageForEmail(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("image.email", p) }
    @objc func imageToPNG(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("image.png", p) }
    @objc func audioToMP3(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("audio.mp3", p) }
    @objc func audioSpeech(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("audio.speech", p) }
    @objc func pdfSmaller(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("pdf.email", p) }
    @objc func pdfSplit(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("pdf.split", p) }
    @objc func pdfToJPG(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("pdf.jpg", p) }
    @objc func videoForEmail(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("video.email", p) }
    @objc func videoToMP4(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("video.mp4", p) }
    @objc func pdfMerge(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("pdf.merge", p) }
    @objc func pdfSearchable(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("pdf.ocr", p) }
    @objc func imagesToPDF(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("image.merge", p) }
    @objc func archiveExtract(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("archive.extract", p) }
    @objc func videoSound(_ p: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) { run("video.m4a", p) }
}

/// "QuickConvert" in Finder's right-click menu: a Finder extension inside the app,
/// which the user switches on once in System Settings.
enum FinderMenu {
    static var isEnabled: Bool { FIFinderSyncController.isExtensionEnabled }

    static func manage() {
        FIFinderSyncController.showExtensionManagementInterface()
    }
}

/// "Support QuickConvert…": a donation page. Donations pay for an Apple Developer
/// account, so the app can open without a security warning.
enum Support {
    static let page = URL(string: "https://ko-fi.com/jaspereppink")!

    @MainActor
    static func open() { NSWorkspace.shared.open(page) }
}

/// "About QuickConvert": version, and a link to the licences of the software inside.
enum About {
    @MainActor
    static func show() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let plain: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: style,
        ]
        let credits = NSMutableAttributedString(
            string: L("Your files never leave your Mac: everything is converted right here.") + "\n"
                + L("Made with open-source software, including ffmpeg.") + " ",
            attributes: plain
        )
        if let licences = Bundle.main.url(forResource: "Licenses", withExtension: "txt") {
            var link = plain
            link[.link] = licences
            credits.append(NSAttributedString(string: L("Licenses"), attributes: link))
        }
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }
}

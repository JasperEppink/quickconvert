import Foundation
#if canImport(Sparkle)
import Sparkle
#endif

/// Automatic updates through Sparkle. Only on when the build has an update address
/// (`QC_UPDATE_FEED` → `SUFeedURL`) and Sparkle is inside; otherwise there's no
/// update menu item and the app never looks online. Each update is checked against
/// the public key in Info.plist (`SUPublicEDKey`), so only updates signed with the
/// developer's private key are installed.
@MainActor
enum Updates {
    static var available: Bool {
        #if canImport(Sparkle)
        return controller != nil
        #else
        return false
        #endif
    }

    #if canImport(Sparkle)
    private static var controller: SPUStandardUpdaterController?
    #endif

    /// At launch. The first time, Sparkle asks whether to look for updates by itself.
    static func start() {
        #if canImport(Sparkle)
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String != nil, controller == nil else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        Diagnostics.log.info("updates: on")
        #endif
    }

    /// "Check for updates…"
    static func check() {
        #if canImport(Sparkle)
        controller?.checkForUpdates(nil)
        #endif
    }

    #if canImport(Sparkle)
    /// Development aid (snapshot step `updatecheck`): fetches the feed without any window
    /// and says what it found.
    static func probe() async -> String {
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String != nil else { return "no SUFeedURL" }
        let probe = Probe()
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main,
                                 userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil), delegate: probe)
        do {
            try updater.start()
        } catch {
            return "start failed: \(error.localizedDescription)"
        }
        updater.checkForUpdateInformation()
        for _ in 0..<100 where probe.result == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return probe.result ?? "no answer"
    }

    private static var testUpdater: SPUUpdater?

    /// Development aid (snapshot step `updateinstall`): downloads and checks an update
    /// without any window; Sparkle then installs it when the app quits.
    static func downloadForTest() async -> String {
        let probe = Probe()
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main,
                                 userDriver: SPUStandardUserDriver(hostBundle: .main, delegate: nil), delegate: probe)
        do {
            try updater.start()
        } catch {
            return "start failed: \(error.localizedDescription)"
        }
        // Silent downloads need automatic checks and downloads on. Pass them on the command
        // line (-SUEnableAutomaticChecks YES -SUAutomaticallyUpdate YES), so the test
        // doesn't change the real app's settings.
        updater.checkForUpdatesInBackground()
        testUpdater = updater
        for _ in 0..<300 where probe.ready == nil && probe.failure == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return probe.ready ?? probe.failure ?? "no answer (\(probe.result ?? "-"))"
    }

    private final class Probe: NSObject, SPUUpdaterDelegate {
        var result: String?
        var ready: String?
        var failure: String?

        func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
            result = "downloaded: \(item.displayVersionString)"
        }

        func updater(_ updater: SPUUpdater, failedToDownloadUpdate item: SUAppcastItem, error: any Error) {
            failure = "download failed: \(error.localizedDescription)"
        }

        func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
                     immediateInstallationBlock: @escaping () -> Void) -> Bool {
            ready = "checked and ready to install on quit: \(item.displayVersionString)"
            return true
        }

        func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
            result = "update found: \(item.displayVersionString) (build \(item.versionString)), \(item.fileURL?.absoluteString ?? "")"
        }

        func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
            result = "no update: \((error as NSError).localizedDescription)"
        }

        func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
            if result == nil { result = "aborted: \(error.localizedDescription)" }
            if ready == nil { failure = "aborted: \(error.localizedDescription)" }
        }
    }
    #endif
}

import Foundation
import os

/// What goes wrong goes to the macOS log (Console.app, subsystem `nl.quickconvert.app`),
/// on this Mac only. QuickConvert never sends anything anywhere.
enum Diagnostics {
    static let log = Logger(subsystem: "nl.quickconvert.app", category: "app")

    /// `qc` reported a failure for one file.
    static func engineFailed(code: String, message: String, command: [String], input: URL) {
        log.error("qc \(command.first ?? "", privacy: .public) failed: \(code, privacy: .public) \(message, privacy: .private)")
    }

    /// `qc` stopped without saying why (a crash or panic).
    static func engineStopped(status: Int32, signal: Bool, stderr: String, command: [String], inputs: [URL]) {
        log.fault("""
            qc \(command.first ?? "", privacy: .public) stopped: \(signal ? "signal" : "status", privacy: .public) \
            \(status, privacy: .public) \(String(stderr.suffix(2000)), privacy: .private)
            """)
    }
}

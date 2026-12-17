import Foundation

/// What `qc probe` says about a file.
struct ProbeInfo: Decodable {
    let path: String
    let kind: Kind
    let format: String
    let sizeBytes: Int64
    let width: Int?
    let height: Int?
    let pages: Int?
    let durationSeconds: Double?
    let hasAudio: Bool?
    /// Archives: files inside, their size unpacked, and what's at the top (folders end in "/").
    let files: Int?
    let unpackedBytes: Int64?
    let contents: [String]?
    let convertTo: [String]
    let presets: [String]
}

/// One line of `qc` output.
enum EngineEvent {
    case started(input: String)
    case progress(input: String, fraction: Double)
    case done(Finished)
    case failed(input: String, code: String, message: String)
}

struct Finished {
    let input: URL
    let outputs: [URL]
    let bytesBefore: Int64
    let bytesAfter: Int64
}

enum EngineError: Error {
    case missingEngine
    case failed(code: String, message: String)
}

/// Runs the bundled `qc` command-line engine. The app itself never touches file
/// contents: it asks `qc`, which answers in JSON Lines.
enum Engine {
    /// `qc` sits next to the app's executable. Only a debug build listens to `QC_PATH`:
    /// in the real app, another program could use it to run its own code with the access
    /// to files that QuickConvert has.
    static let executable: URL? = {
        #if DEBUG
        if let env = ProcessInfo.processInfo.environment["QC_PATH"] {
            return URL(fileURLWithPath: env)
        }
        #endif
        if let bundled = Bundle.main.url(forAuxiliaryExecutable: "qc") {
            return bundled
        }
        #if DEBUG
        // Running from mac/.build during development: use the engine from ../core.
        let dev = Bundle.main.executableURL?
            .deletingLastPathComponent()
            .appendingPathComponent("../../../../core/target/release/qc")
            .standardizedFileURL
        return dev.flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil }
        #else
        return nil
        #endif
    }()

    /// The app's environment for `qc`, plus `added`. Settings for `qc` that came from
    /// outside (`QC_FFMPEG`, …: which programs to run) are left out, as with `QC_PATH`.
    static func environment(adding added: [String: String] = [:]) -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        #if !DEBUG
        environment = environment.filter { !$0.key.hasPrefix("QC_") }
        #endif
        return environment.merging(added) { $1 }
    }

    static func probe(_ url: URL) async throws -> ProbeInfo {
        guard let qc = executable else { throw EngineError.missingEngine }
        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = qc
            process.arguments = ["probe", url.path]
            process.environment = environment()
            let out = Pipe()
            process.standardOutput = out
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let line = data.split(separator: UInt8(ascii: "\n")).first.map { Data($0) } ?? Data()
            if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
               obj["event"] as? String == "failed" {
                let code = obj["code"] as? String ?? "", message = obj["message"] as? String ?? ""
                Diagnostics.engineFailed(code: code, message: message, command: ["probe"], input: url)
                throw EngineError.failed(code: code, message: message)
            }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            return try decoder.decode(ProbeInfo.self, from: line)
        }.value
    }
}

/// A running `qc` job. Events arrive on the main thread; `cancel()` stops `qc`,
/// which in turn stops ffmpeg and removes unfinished files.
final class EngineJob {
    private let process = Process()
    private var cancelled = false

    /// `arguments` after `qc`, e.g. `["convert", "/a.heic", "--to", "jpg"]`;
    /// `environment` is added to the app's own (a zip's password: `QC_PASSWORD`).
    /// `QC_LANG` tells qc the app's language, for the words it puts in file names
    /// ("photo (small).jpg", "foto (klein).jpg").
    init(arguments: [String], environment: [String: String] = [:]) {
        process.arguments = arguments
        let language = ["QC_LANG": Bundle.main.preferredLocalizations.first ?? "en"]
        process.environment = Engine.environment(adding: language.merging(environment) { $1 })
    }

    /// How `qc` ended when it didn't end normally (a crash or panic), for Diagnostics.
    struct Abnormal {
        let status: Int32
        let signal: Bool
        let stderr: String
    }

    func start(
        onEvent: @escaping @MainActor (EngineEvent) -> Void,
        onExit: @escaping @MainActor (_ cancelled: Bool, _ abnormal: Abnormal?) -> Void
    ) throws {
        guard let qc = Engine.executable else { throw EngineError.missingEngine }
        process.executableURL = qc
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        let handle = out.fileHandleForReading
        // qc only writes to stderr when something is badly wrong (a panic): keep the last part.
        let errors = StderrTail()
        err.fileHandleForReading.readabilityHandler = { h in errors.append(h.availableData) }
        try process.run()

        Task.detached { [self] in
            var buffer = Data()
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                    let line = buffer.subdata(in: buffer.startIndex..<nl)
                    buffer.removeSubrange(buffer.startIndex...nl)
                    if let event = Self.parse(line) {
                        await MainActor.run { onEvent(event) }
                    }
                }
            }
            self.process.waitUntilExit()
            err.fileHandleForReading.readabilityHandler = nil
            let wasCancelled = self.cancelled
            // 0: all done; 1: some files failed, each reported; anything else: qc itself broke.
            let status = self.process.terminationStatus
            let signal = self.process.terminationReason == .uncaughtSignal
            let abnormal = !wasCancelled && (signal || status > 1)
                ? Abnormal(status: status, signal: signal, stderr: errors.text) : nil
            await MainActor.run { onExit(wasCancelled, abnormal) }
        }
    }

    func cancel() {
        cancelled = true
        if process.isRunning { process.terminate() }
    }

    private static func parse(_ line: Data) -> EngineEvent? {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let event = obj["event"] as? String else { return nil }
        let input = obj["input"] as? String ?? ""
        switch event {
        case "started":
            return .started(input: input)
        case "progress":
            return .progress(input: input, fraction: obj["fraction"] as? Double ?? 0)
        case "done":
            let outputs = (obj["outputs"] as? [String] ?? []).map { URL(fileURLWithPath: $0) }
            return .done(Finished(
                input: URL(fileURLWithPath: input),
                outputs: outputs,
                bytesBefore: (obj["bytes_before"] as? NSNumber)?.int64Value ?? 0,
                bytesAfter: (obj["bytes_after"] as? NSNumber)?.int64Value ?? 0
            ))
        case "failed":
            return .failed(input: input, code: obj["code"] as? String ?? "", message: obj["message"] as? String ?? "")
        default:
            return nil
        }
    }
}

/// The last few kB of what a process wrote to stderr; filled from a background queue.
private final class StderrTail: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        if data.count > 8192 { data = data.suffix(8192) }
        lock.unlock()
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }
}

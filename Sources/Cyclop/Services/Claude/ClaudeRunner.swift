import Foundation

/// How a `claude` run ended.
struct ClaudeRun: Equatable, Sendable {
    var status: Int32
    /// The tail of its standard error.
    var standardError: String
    var timedOut = false
}

/// Starts `claude -p` for a hand-off: the one process Cyclop starts for the Agents tab.
protocol ClaudeRunning: Sendable {
    func run(
        executable: URL, arguments: [String], folder: URL, environment: [String: String], timeout: TimeInterval
    ) async -> ClaudeRun
}

struct SystemClaudeRunner: ClaudeRunning {
    /// How long a step gets to exit after SIGTERM before it is killed.
    var grace: TimeInterval = 5

    func run(
        executable: URL, arguments: [String], folder: URL, environment: [String: String], timeout: TimeInterval
    ) async -> ClaudeRun {
        let grace = grace
        return await Self.inBackground {
            Self.runBlocking(
                executable: executable, arguments: arguments, input: nil, folder: folder, environment: environment,
                timeout: timeout, grace: grace
            ).run
        }
    }

    /// Asks one question: `input` goes to the standard input, and all of the standard output comes back.
    func ask(
        _ input: String, executable: URL, arguments: [String], folder: URL, environment: [String: String],
        timeout: TimeInterval
    ) async -> (run: ClaudeRun, output: String) {
        let grace = grace
        return await Self.inBackground {
            Self.runBlocking(
                executable: executable, arguments: arguments, input: input, folder: folder, environment: environment,
                timeout: timeout, grace: grace)
        }
    }

    private static func inBackground<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
        }
    }

    /// Collects what comes down a pipe. Not read to the end: a helper of claude that keeps the pipe open must not hold the run.
    private final class Drain: @unchecked Sendable {
        let pipe = Pipe()
        private let limit: Int?
        private let lock = NSLock()
        private var data = Data()
        private let ended = DispatchSemaphore(value: 0)

        /// With a limit only the tail is kept.
        init(limit: Int?) {
            self.limit = limit
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let more = handle.availableData
                if more.isEmpty {
                    handle.readabilityHandler = nil
                    self.ended.signal()
                } else {
                    self.append(more)
                }
            }
        }

        private func append(_ more: Data) {
            lock.lock()
            data.append(more)
            if let limit, data.count > limit { data = data.suffix(limit / 2) }
            lock.unlock()
        }

        /// The handler delivers the last lines before the end of the pipe; a helper that holds the pipe open gets a second.
        func finish() -> String {
            _ = ended.wait(timeout: .now() + 1)
            stop()
            lock.lock()
            defer { lock.unlock() }
            return String(decoding: data, as: UTF8.self)
        }

        func stop() { pipe.fileHandleForReading.readabilityHandler = nil }
    }

    /// The text as something to read from. The file has no name by the time it is read, so nothing of it stays on disk,
    /// and unlike a pipe it needs nobody to write it.
    private static func reading(_ text: String) throws -> FileHandle {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cyclop-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { try? FileManager.default.removeItem(at: file) }
        let handle = try FileHandle(forUpdating: file)
        try handle.write(contentsOf: Data(text.utf8))
        try handle.seek(toOffset: 0)
        return handle
    }

    private static func runBlocking(
        executable: URL, arguments: [String], input: String?, folder: URL, environment: [String: String],
        timeout: TimeInterval, grace: TimeInterval
    ) -> (run: ClaudeRun, output: String) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.environment = environment
        let errors = Drain(limit: 64 * 1024)
        process.standardError = errors.pipe
        let output = input == nil ? nil : Drain(limit: nil)
        if let output { process.standardOutput = output.pipe } else { process.standardOutput = FileHandle.nullDevice }
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        do {
            process.standardInput = try input.map(reading) ?? FileHandle.nullDevice
            try process.run()
        } catch {
            errors.stop()
            output?.stop()
            return (ClaudeRun(status: -1, standardError: error.localizedDescription), "")
        }
        var timedOut = false
        if ended.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            if ended.wait(timeout: .now() + grace) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = ended.wait(timeout: .now() + grace)
            }
        }
        let answer = output?.finish() ?? ""
        let run = ClaudeRun(
            status: process.isRunning ? -1 : process.terminationStatus, standardError: errors.finish(), timedOut: timedOut)
        return (run, answer)
    }
}

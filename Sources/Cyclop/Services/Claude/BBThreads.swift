import AppKit

/// A thread of bb (the agent app), as `bb thread list --json` gives it: only what the tab reads.
struct BBThread: Equatable, Sendable {
    let id: String
    /// `claude-code`, `codex`.
    let provider: String
    /// The name bb's sidebar shows: the title, else the fallback made from the first prompt.
    let title: String?
    let status: String
    /// A permission or a question waits for the owner in bb.
    let waiting: Bool
    let statusChanged: Date?
    let folder: String?
}

enum BBThreads {
    static let claudeProvider = "claude-code"

    /// The list the CLI prints; nil when it is not a JSON array. A thread without an id, provider or status is left out.
    static func parse(_ data: Data) -> [BBThread]? {
        guard let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return nil }
        return array.compactMap { item in
            guard let object = item as? [String: Any], let id = object["id"] as? String, !id.isEmpty,
                let provider = object["providerId"] as? String, let status = object["status"] as? String
            else { return nil }
            let title = [object["title"], object["titleFallback"]].lazy
                .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            return BBThread(
                id: id, provider: provider, title: title, status: status,
                waiting: object["hasPendingInteraction"] as? Bool ?? false,
                statusChanged: (object["statusChangedAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) },
                folder: object["environmentPath"] as? String)
        }
    }

    /// Another agent's thread as a row; nil for Claude's, which come from Claude's own files with their requests.
    static func session(of thread: BBThread, now: Date) -> ClaudeSession? {
        guard thread.provider != claudeProvider else { return nil }
        let folder = thread.folder ?? ""
        // bb's statuses, as `bb thread count --status` lists them: pending, idle, starting, active, stopping, error.
        let state: ClaudeSession.State =
            thread.waiting ? .waiting
            : ["active", "starting", "stopping"].contains(thread.status) ? .working
            : .idle
        let fallback = (folder as NSString).lastPathComponent
        return ClaudeSession(
            pid: nil, sessionID: nil, hostSessionID: nil,
            name: thread.title ?? (fallback.isEmpty ? agentName(ofProvider: thread.provider) : fallback),
            folder: folder, place: .bb, state: state, since: thread.statusChanged ?? now, waitingFor: nil,
            bbThreadID: thread.id, agent: agentName(ofProvider: thread.provider))
    }

    /// `codex` → `Codex`.
    static func agentName(ofProvider id: String) -> String {
        id.prefix(1).uppercased() + id.dropFirst()
    }
}

/// What the tab asks of bb: its threads, and to show one. Both go through bb's own command line, which
/// talks to the bb app on this Mac and nowhere else.
@MainActor
protocol BBConnecting {
    /// Empty while bb is not running; nil when it did not answer.
    func threads() async -> [BBThread]?
    /// Brings bb forward on the thread.
    func open(thread id: String)
}

struct SystemBB: BBConnecting {
    static let bundleID = "dev.bb.desktop"

    /// The command bb writes for the shell: it runs bb's CLI on bb's own runtime, wherever bb is installed.
    nonisolated static var command: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".bb/bin/bb")
    }

    private static var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    func threads() async -> [BBThread]? {
        // Never started from here: a bb that is not running has nothing to show.
        guard Self.isRunning else { return [] }
        let output = await Self.run(["thread", "list", "--json", "--limit", "200"])
        return output.flatMap(BBThreads.parse)
    }

    func open(thread id: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) else { return }
        // Brings a running bb forward and starts one that is not.
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        Task {
            // A bb that is only starting answers once its server is up.
            for _ in 0..<15 {
                if await Self.run(["thread", "open", id]) != nil { return }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Standard output of a run that exits 0 within the timeout; nil otherwise.
    private static func run(_ arguments: [String], timeout: TimeInterval = 10) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: runBlocking(arguments, timeout: timeout))
            }
        }
    }

    private final class Output: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func append(_ more: Data) { lock.withLock { data.append(more) } }
        var collected: Data { lock.withLock { data } }
    }

    /// Never waits past the timeout and a grace: a CLI that ignores SIGTERM is killed, and a helper of it that
    /// keeps the pipe open does not hold the read.
    private nonisolated static func runBlocking(_ arguments: [String], timeout: TimeInterval, grace: TimeInterval = 2) -> Data? {
        let process = Process()
        process.executableURL = command
        process.arguments = arguments
        // A `BB_` variable inherited from a bb thread that launched Cyclop would make the CLI act for that thread.
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("BB_") }
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        let output = Output()
        let drained = DispatchSemaphore(value: 0)
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                drained.signal()
            } else {
                output.append(data)
            }
        }
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        do {
            try process.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            return nil
        }
        var finished = ended.wait(timeout: .now() + timeout) == .success
        if !finished {
            process.terminate()
            if ended.wait(timeout: .now() + grace) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = ended.wait(timeout: .now() + grace)
            }
        }
        finished = finished && drained.wait(timeout: .now() + grace) == .success
        pipe.fileHandleForReading.readabilityHandler = nil
        guard finished, !process.isRunning, process.terminationReason == .exit, process.terminationStatus == 0 else {
            return nil
        }
        return output.collected
    }
}

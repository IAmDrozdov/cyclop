import Foundation

/// Who writes a summary. The real one is Claude; tests and the demo have their own.
protocol SummaryWriting: Sendable {
    /// Whom a summary can be asked from; empty without Claude Code or without a sign-in.
    func accounts() -> [ClaudeAccount]
    func answer(to prompt: String, as account: ClaudeAccount) async throws -> String
}

enum SummaryFailure: Error, Equatable {
    case timedOut
    /// The answer came and held no summary.
    case unusable
    /// Claude's own words, such as that nobody is signed in or that the limit is used up.
    case refused(String)
}

/// A Claude sign-in on this Mac: the account of `~/.claude`, or of another folder that `CLAUDE_CONFIG_DIR` names.
struct ClaudeAccount: Identifiable, Equatable, Sendable {
    /// The name of its folder in the home folder.
    let id: String
    /// Nil for a personal account.
    let organization: String?

    static let standard = ".claude"

    /// Only the organisation's name and kind are read; the sign-in itself is in the Keychain and stays Claude's.
    static func signedIn(home: URL) -> [ClaudeAccount] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
        return names.filter { $0 == standard || $0.hasPrefix(standard + "-") }.sorted().compactMap { name in
            let folder = name == standard ? home : home.appendingPathComponent(name, isDirectory: true)
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(".claude.json")),
                let signIn = (try? JSONDecoder().decode(Config.self, from: data))?.oauthAccount
            else { return nil }
            let shared = signIn.organizationType == "claude_team" || signIn.organizationType == "claude_enterprise"
            return ClaudeAccount(id: name, organization: shared ? signIn.organizationName : nil)
        }
    }

    private struct Config: Decodable {
        struct SignIn: Decodable {
            var organizationName: String?
            var organizationType: String?
        }
        var oauthAccount: SignIn?
    }
}

/// Asks through the owner's own `claude`: no key in Cyclop and no connection of its own.
struct ClaudeSummaryWriter: SummaryWriting {
    /// The cheapest model that got every fact of the trial call right.
    static let model = "sonnet"

    var home = FileManager.default.homeDirectoryForCurrentUser
    var environment = ProcessInfo.processInfo.environment
    var timeout: TimeInterval = 300
    var executable: @Sendable (URL) -> URL? = { home in
        ClaudeHandoff.executable(
            processPath: nil, home: home.path, exists: FileManager.default.isExecutableFile(atPath:))
    }

    func accounts() -> [ClaudeAccount] {
        executable(home) == nil ? [] : ClaudeAccount.signedIn(home: home)
    }

    func answer(to prompt: String, as account: ClaudeAccount) async throws -> String {
        guard let executable = executable(home) else { throw SummaryFailure.refused("") }
        // One folder for every run, and an empty one: Claude keeps a record per folder it was started in.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cyclop-summary", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (run, output) = await SystemClaudeRunner().ask(
            prompt, executable: executable, arguments: Self.arguments, folder: folder,
            environment: Self.environment(environment, account: account, home: home), timeout: timeout)
        if run.timedOut { throw SummaryFailure.timedOut }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(output.utf8)), let text = reply.result else {
            throw SummaryFailure.refused(ClaudeHandoff.reason(ofStandardError: run.standardError))
        }
        guard run.status == 0, reply.is_error != true else {
            throw SummaryFailure.refused(ClaudeHandoff.reason(ofStandardError: text))
        }
        return text
    }

    /// No tools, no hooks, no settings of the owner's and no saved session: a question and an answer.
    static let arguments = [
        "-p", "--safe-mode", "--setting-sources", "", "--tools", "", "--no-session-persistence",
        "--model", model, "--effort", "medium", "--output-format", "json", "--system-prompt", SummaryPrompt.system,
    ]

    /// The run answers as the account shown, so nothing inherited may name another one or an API key.
    static func environment(_ environment: [String: String], account: ClaudeAccount, home: URL) -> [String: String] {
        var out = ClaudeHandoff.scrubbedEnvironment(environment).filter { !$0.key.hasPrefix("ANTHROPIC_") }
        out["CLAUDE_CONFIG_DIR"] =
            account.id == ClaudeAccount.standard ? nil : home.appendingPathComponent(account.id).path
        return out
    }

    private struct Reply: Decodable {
        var result: String?
        var is_error: Bool?
    }
}

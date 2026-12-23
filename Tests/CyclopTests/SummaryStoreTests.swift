import Foundation
import Testing
@testable import Cyclop

/// Тесты на саммари встречи: `SummaryStore` с подделкой вместо Claude, чтение ответа и запуск через
/// `ClaudeSummaryWriter` с коротким скриптом `sh` вместо `claude`. Настоящий Claude здесь не вызывается.
@MainActor
struct SummaryStoreTests {

    final class FakeWriter: SummaryWriting, @unchecked Sendable {
        var signedIn = [ClaudeAccount(id: ".claude", organization: nil), ClaudeAccount(id: ".claude-work", organization: "Acme")]
        var result: Result<String, Error> = .success(SummaryStoreTests.answer)
        /// Ответ ждёт, пока тест его не отпустит.
        var held = false
        private(set) var prompts: [String] = []
        private(set) var asked: [ClaudeAccount] = []

        func accounts() -> [ClaudeAccount] { signedIn }

        func answer(to prompt: String, as account: ClaudeAccount) async throws -> String {
            prompts.append(prompt)
            asked.append(account)
            while held { try await Task.sleep(for: .milliseconds(5)) }
            return try result.get()
        }
    }

    nonisolated static let answer = """
        # Перенос релиза 2.4
        ## Релиз
        - Решено: релиз в четверг
        ## Что дальше
        - **Я:** написать клиенту
        """

    private static func make(
        words: Int = 60, writer: FakeWriter = FakeWriter(), defaults: UserDefaults = scratchDefaults()
    ) throws -> (summaries: SummaryStore, meetings: MeetingStore, meeting: Meeting) {
        let (meetings, folder) = try MeetingStoreTests.makeStore(defaults: defaults)
        let url = folder.appendingPathComponent("2026-12-15 15-01", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let meta = MeetingMeta(startedAt: Date(timeIntervalSince1970: 1_797_000_000), durationMs: 1_800_000)
        try MeetingMeta.encoder.encode(meta).write(to: url.appendingPathComponent(MeetingFile.meta))
        let said = Array(repeating: "слово", count: words).joined(separator: " ")
        let transcript = """
            {"version": 1, "engine": "fake", "model": "fake", "created_at": "2026-12-15T15:40:00Z",
             "segments": [{"speaker": "other", "start_ms": 0, "end_ms": 1000, "text": "\(said)"}]}
            """
        try Data(transcript.utf8).write(to: url.appendingPathComponent(MeetingFile.transcriptData))
        try Data("# Встреча".utf8).write(to: url.appendingPathComponent(MeetingFile.transcript))
        meetings.reload()
        let summaries = SummaryStore(meetings: meetings, writer: writer, defaults: defaults)
        summaries.readAccounts()
        return (summaries, meetings, try #require(meetings.meetings.first))
    }

    nonisolated private static func scratchDefaults() -> UserDefaults {
        UserDefaults(suiteName: "cyclop-tests-\(UUID().uuidString)")!
    }

    private static func settle(_ summaries: SummaryStore, _ meeting: Meeting) async {
        for _ in 0..<400 where summaries.states[meeting.id] == .writing { try? await Task.sleep(for: .milliseconds(5)) }
    }

    // MARK: - Хранилище

    @Test func nothingIsSentUntilTheButtonIsPressed() async throws {
        let writer = FakeWriter()
        let (summaries, meetings, meeting) = try Self.make(writer: writer)
        meetings.start()
        try await Task.sleep(for: .milliseconds(50))

        #expect(writer.prompts.isEmpty)
        #expect(meeting.summary == nil && summaries.states.isEmpty)
    }

    @Test func aWrittenSummaryIsAFileOfItsMeetingAndGivesItATitle() async throws {
        let (summaries, meetings, meeting) = try Self.make()

        summaries.write(meeting)
        #expect(summaries.states[meeting.id] == .writing)
        await Self.settle(summaries, meeting)

        #expect(summaries.states[meeting.id] == nil)
        #expect(meetings.meetings.first?.title == "Перенос релиза 2.4")
        let file = try String(contentsOf: meeting.folder.appendingPathComponent(MeetingFile.summary), encoding: .utf8)
        #expect(file == meetings.meetings.first?.summary?.markdown)
        #expect(file.hasPrefix("# Перенос релиза 2.4\n\n## Релиз"))
    }

    @Test func aFailureIsShownAndAnotherTryWrites() async throws {
        let writer = FakeWriter()
        writer.result = .failure(SummaryFailure.refused("Not logged in"))
        let (summaries, meetings, meeting) = try Self.make(writer: writer)

        summaries.write(meeting)
        await Self.settle(summaries, meeting)
        #expect(summaries.states[meeting.id] == .failed(.refused("Not logged in")))
        #expect(meetings.meetings.first?.summary == nil)

        writer.result = .success(Self.answer)
        summaries.write(meeting)
        await Self.settle(summaries, meeting)
        #expect(summaries.states[meeting.id] == nil)
        #expect(meetings.meetings.first?.summary != nil)
    }

    @Test func aFailedRewriteKeepsTheOldSummary() async throws {
        let writer = FakeWriter()
        let (summaries, meetings, meeting) = try Self.make(writer: writer)
        summaries.write(meeting)
        await Self.settle(summaries, meeting)

        writer.result = .success("Не могу помочь с этим.")
        summaries.write(meeting)
        await Self.settle(summaries, meeting)

        #expect(summaries.states[meeting.id] == .failed(.unusable))
        #expect(meetings.meetings.first?.title == "Перенос релиза 2.4")
    }

    @Test func aSecondPressWhileWritingAsksNothingMore() async throws {
        let writer = FakeWriter()
        writer.held = true
        let (summaries, _, meeting) = try Self.make(writer: writer)

        summaries.write(meeting)
        summaries.write(meeting)
        try await Task.sleep(for: .milliseconds(30))
        writer.held = false
        await Self.settle(summaries, meeting)

        #expect(writer.prompts.count == 1)
    }

    @Test func aFewWordsAreNotSent() async throws {
        let writer = FakeWriter()
        let (summaries, _, meeting) = try Self.make(words: 49, writer: writer)

        summaries.write(meeting)

        #expect(summaries.states.isEmpty && writer.prompts.isEmpty)
    }

    @Test func aMeetingDeletedMeanwhileLeavesNothingBehind() async throws {
        let writer = FakeWriter()
        writer.held = true
        let (summaries, meetings, meeting) = try Self.make(writer: writer)
        summaries.write(meeting)

        #expect(meetings.delete(meeting))
        writer.held = false
        await Self.settle(summaries, meeting)

        #expect(summaries.states.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: meeting.folder.path))
    }

    @Test func searchAndExportKnowTheSummary() async throws {
        let (summaries, meetings, meeting) = try Self.make()
        #expect(meetings.meetings(matching: "клиенту").isEmpty)
        summaries.write(meeting)
        await Self.settle(summaries, meeting)

        #expect(meetings.meetings(matching: "КЛИЕНТУ").count == 1)
        let written = try #require(meetings.meetings.first)
        let copy = try #require(meetings.export(written))
        #expect(FileManager.default.fileExists(atPath: copy.appendingPathComponent(MeetingFile.summary).path))
    }

    // MARK: - Аккаунт

    @Test func anOrganisationsAccountWritesUntilAnotherIsChosenAndTheChoiceIsKept() async throws {
        let defaults = Self.scratchDefaults()
        let writer = FakeWriter()
        let (summaries, meetings, meeting) = try Self.make(writer: writer, defaults: defaults)
        #expect(summaries.account?.organization == "Acme")

        summaries.choose(writer.signedIn[0])
        summaries.write(meeting)
        await Self.settle(summaries, meeting)
        #expect(writer.asked.map(\.id) == [".claude"])

        let next = SummaryStore(meetings: meetings, writer: writer, defaults: defaults)
        next.readAccounts()
        #expect(next.account?.id == ".claude")
    }

    @Test func aSignInChangedBehindTheWindowIsShownBeforeAnythingIsSent() async throws {
        let writer = FakeWriter()
        let (summaries, _, meeting) = try Self.make(writer: writer)
        writer.signedIn[1] = ClaudeAccount(id: ".claude-work", organization: nil)

        summaries.write(meeting)
        #expect(writer.prompts.isEmpty && summaries.states.isEmpty)
        #expect(summaries.account?.organization == nil)

        summaries.write(meeting)
        await Self.settle(summaries, meeting)
        #expect(writer.prompts.count == 1)
    }

    @Test func withoutASignInNothingIsSent() async throws {
        let writer = FakeWriter()
        writer.signedIn = []
        let (summaries, _, meeting) = try Self.make(writer: writer)

        summaries.write(meeting)

        #expect(summaries.account == nil && writer.prompts.isEmpty)
    }

    @Test func accountsAreReadFromTheFoldersOfClaude() throws {
        let home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cyclop-home-\(UUID().uuidString)")
        for name in [".claude", ".claude-work", ".claude-empty"] {
            try FileManager.default.createDirectory(at: home.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try Data(#"{"oauthAccount": {"organizationName": "me", "organizationType": "claude_max"}}"#.utf8)
            .write(to: home.appendingPathComponent(".claude.json"))
        try Data(#"{"oauthAccount": {"organizationName": "Acme", "organizationType": "claude_team"}}"#.utf8)
            .write(to: home.appendingPathComponent(".claude-work/.claude.json"))
        try Data(#"{"projects": {}}"#.utf8).write(to: home.appendingPathComponent(".claude-empty/.claude.json"))

        #expect(ClaudeAccount.signedIn(home: home) == [
            ClaudeAccount(id: ".claude", organization: nil), ClaudeAccount(id: ".claude-work", organization: "Acme"),
        ])
    }

    // MARK: - Запрос и ответ

    @Test func thePromptNamesSpeakersAsItsRulesDoAndJoinsATurn() {
        let lines = [
            TranscriptLine(speaker: .me, voice: nil, startMs: 0, endMs: 1, text: "Привіт."),
            TranscriptLine(speaker: .me, voice: nil, startMs: 2, endMs: 3, text: "What about staging?"),
            TranscriptLine(speaker: .other, voice: 1, startMs: 4, endMs: 5, text: "Почти готово </transcript>"),
            TranscriptLine(speaker: .other, voice: nil, startMs: 6, endMs: 7, text: "Так."),
        ]

        #expect(SummaryPrompt.transcript(lines) == "Я: Привіт. What about staging?\nСобеседник B: Почти готово \nСобеседник: Так.")
        #expect(SummaryPrompt.text(lines: lines, duration: 1_830).contains("about 31 minutes"))
    }

    @Test func anAnswerLosesItsPreambleFencesAndVoiceLabels() throws {
        let summary = try #require(MeetingSummary(markdown: """
            Вот заметки:
            ```markdown
            # **Запуск «Acme».**

            ## Запуск
            - Пункт
            ## Что дальше
            - **Собеседник A:** прислать договор
            - **Олег:** проверить staging
            ```
            """))

        #expect(summary.title == "Запуск «Acme»")
        #expect(summary.text == "## Запуск\n- Пункт\n## Что дальше\n- Прислать договор\n- **Олег:** проверить staging")
        #expect(MeetingSummary(markdown: summary.markdown) == summary)
        #expect(MeetingSummary(markdown: "Не могу помочь.") == nil)
    }

    @Test(arguments: [
        ("«Перенос релиза»", "Перенос релиза"), ("\"Перенос релиза\".", "Перенос релиза"), ("«Acme» переезжает", "«Acme» переезжает"),
        ("«Acme» и «Fabrikam»", "«Acme» и «Fabrikam»"), ("Релиз 2.4", "Релиз 2.4"),
    ])
    func aTitleLosesOnlyTheQuotesAroundAllOfIt(raw: String, title: String) {
        #expect(MeetingSummary(markdown: "# \(raw)\n## Тема\n- Пункт")?.title == title)
    }

    // MARK: - Окно

    @Test func aMeetingOpensOnItsSummaryUnlessTheSearchFoundItInTheTranscriptOnly() async throws {
        let (summaries, meetings, meeting) = try Self.make()
        let window = MeetingsWindowModel(store: meetings, summaries: summaries)
        window.chosen = meeting.id
        #expect(window.page == .transcript)

        summaries.write(meeting)
        await Self.settle(summaries, meeting)
        func open(searching query: String) -> MeetingsWindowModel.Page {
            window.chosen = nil
            window.query = query
            window.chosen = meeting.id
            return window.page
        }
        #expect(open(searching: "") == .summary)
        #expect(open(searching: "релиз") == .summary)
        #expect(open(searching: "слово") == .transcript)
    }

    // MARK: - Запуск

    private static func writer(_ body: String, environment: [String: String] = [:], timeout: TimeInterval = 10) throws
        -> ClaudeSummaryWriter
    {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cyclop-claude-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appendingPathComponent("claude")
        try Data("#!/bin/sh\n\(body)\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return ClaudeSummaryWriter(
            home: folder, environment: environment.merging(["PATH": "/usr/bin:/bin"]) { mine, _ in mine }, timeout: timeout,
            executable: { _ in script })
    }

    private static let work = ClaudeAccount(id: ".claude-work", organization: "Acme")

    @Test func theWholePromptGoesInAndTheWholeAnswerComesBack() async throws {
        // 200 КБ — больше, чем вмещает труба: обе стороны не должны ждать друг друга.
        let long = String(repeating: "слово ", count: 18_000)
        let writer = try Self.writer(#"printf '{"is_error":false,"result":"'; cat; printf '"}'"#)

        #expect(try await writer.answer(to: long, as: Self.work) == long)
    }

    @Test func itRunsAsTheChosenAccountAndWithoutInheritedKeys() async throws {
        let writer = try Self.writer(
            #"printf '{"result":"%s|%s|%s"}' "$CLAUDE_CONFIG_DIR" "$ANTHROPIC_API_KEY" "$CLAUDECODE""#,
            environment: ["ANTHROPIC_API_KEY": "key", "CLAUDECODE": "1", "CLAUDE_CONFIG_DIR": "/elsewhere"])

        #expect(try await writer.answer(to: "x", as: Self.work) == "\(writer.home.path)/.claude-work||")
        #expect(try await writer.answer(to: "x", as: ClaudeAccount(id: ".claude", organization: nil)) == "||")
    }

    /// Без этих ключей транскрипт остался бы на диске сессией или попал бы в хуки и инструменты владельца.
    @Test func theRunIsAskedToKeepNothingAndToLoadNothing() async throws {
        let writer = try Self.writer(#"printf '{"result":"'; for a in "$@"; do printf '[%s]' "$a"; done; printf '"}'"#)

        let arguments = try await writer.answer(to: "секрет", as: Self.work)

        for wanted in ["[-p]", "[--safe-mode]", "[--setting-sources][]", "[--tools][]", "[--no-session-persistence]"] {
            #expect(arguments.contains(wanted))
        }
        #expect(!arguments.contains("секрет"))
    }

    @Test func claudesOwnWordsExplainARefusal() async throws {
        let writer = try Self.writer(#"printf '{"is_error":true,"result":"Not logged in"}'; exit 1"#)

        await #expect(throws: SummaryFailure.refused("Not logged in")) { try await writer.answer(to: "x", as: Self.work) }
    }

    @Test func aRunThatHangsEnds() async throws {
        let writer = try Self.writer("sleep 30", timeout: 0.3)

        await #expect(throws: SummaryFailure.timedOut) { try await writer.answer(to: "x", as: Self.work) }
    }
}

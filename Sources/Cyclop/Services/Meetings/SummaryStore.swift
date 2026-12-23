import Foundation

/// Writes the summary of a meeting when the owner asks for it. A written one belongs to its meeting (`Meeting.summary`);
/// here is only what is going on.
@MainActor
final class SummaryStore: ObservableObject {
    enum State: Equatable {
        case writing
        case failed(SummaryFailure)
    }

    /// Meetings with nothing going on are absent.
    @Published private(set) var states: [Meeting.ID: State] = [:]
    @Published private(set) var accounts: [ClaudeAccount] = []
    /// Whose Claude writes: the one chosen last, else an organisation's, else the only one there is.
    @Published private(set) var account: ClaudeAccount?

    private static let accountKey = "meetingsSummaryAccount"

    private let meetings: MeetingStore
    private let writer: any SummaryWriting
    private let defaults: UserDefaults

    init(meetings: MeetingStore, writer: any SummaryWriting = ClaudeSummaryWriter(), defaults: UserDefaults = .standard) {
        self.meetings = meetings
        self.writer = writer
        self.defaults = defaults
    }

    /// Reads who is signed in; the window asks each time it opens.
    func readAccounts() {
        accounts = writer.accounts()
        let last = defaults.string(forKey: Self.accountKey)
        account = accounts.first { $0.id == last } ?? accounts.first { $0.organization != nil } ?? accounts.first
    }

    func choose(_ account: ClaudeAccount) {
        guard accounts.contains(account) else { return }
        self.account = account
        defaults.set(account.id, forKey: Self.accountKey)
    }

    /// Sends the meeting's text to Claude and saves the answer; an earlier summary stays until a new one is there.
    func write(_ meeting: Meeting) {
        guard states[meeting.id] != .writing, let lines = meetings.transcriptLines(of: meeting),
            SummaryPrompt.isLongEnough(lines)
        else { return }
        // The sign-in may have changed while the window was open: the press was meant for the account on screen.
        let shown = account
        readAccounts()
        guard let account, account == shown else { return }
        states[meeting.id] = .writing
        let prompt = SummaryPrompt.text(lines: lines, duration: meeting.duration)
        Task { [writer] in
            do {
                let answer = try await writer.answer(to: prompt, as: account)
                guard let summary = MeetingSummary(markdown: answer) else { throw SummaryFailure.unusable }
                try meetings.save(summary, of: meeting)
                states[meeting.id] = nil
            } catch {
                // A meeting deleted meanwhile has nowhere to show a failure.
                let isThere = meetings.meetings.contains { $0.id == meeting.id }
                states[meeting.id] = isThere
                    ? .failed(error as? SummaryFailure ?? .refused(error.localizedDescription)) : nil
            }
        }
    }
}

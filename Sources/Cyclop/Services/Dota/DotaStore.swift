import Combine
import Foundation

/// The button that finds a match: starts a session in the dota-autoq service, follows it and tells
/// how it ended. The service does the rest, the accepting and the pick included. See docs/architecture.md, "Dota".
@MainActor
final class DotaStore: ObservableObject {
    /// What the store itself is waiting for.
    enum Step: Equatable { case starting, waking, stopping }

    enum Problem: Equatable {
        case notAnswering
        case unauthorized
        case broken(Int)
        case permissions([String])
        case failed(String)

        init(_ error: Error) {
            switch error as? DotaError {
            case .unreachable: self = .notAnswering
            case .unauthorized: self = .unauthorized
            case .broken(let status): self = .broken(status)
            case .notFound(let text), .conflict(let text), .invalid(let text), .other(let text): self = .failed(text)
            case nil: self = .failed(error.localizedDescription)
            }
        }
    }

    /// How much of the screen the rest of Cyclop leaves to Dota.
    enum Hold: Equatable {
        case none
        /// A search is on: nothing comes out by itself.
        case quiet
        /// The service is clicking: the panel folds and does not open under the pointer either.
        case clear
    }

    struct Pace: Sendable {
        var poll: Duration = .milliseconds(500)
        /// For a service that is only starting.
        var wake: Duration = .seconds(15)
        var retry: Duration = .seconds(1)
        /// A service silent for this long during a session is given up.
        var silence: Duration = .seconds(30)
    }

    /// The running session, or the last one.
    @Published private(set) var session: DotaSession? { didSet { updateHold() } }
    @Published private(set) var step: Step? { didSet { updateHold() } }
    /// Why the last press started nothing.
    @Published private(set) var problem: Problem?
    /// Why Stop did not stop: the search goes on.
    @Published private(set) var stopRefusal: String?
    @Published private(set) var hold: Hold = .none
    /// What the next press asks for; a search that is on keeps what it began with.
    @Published var settings: DotaSettings {
        didSet { if settings != oldValue { onSettingsChange(settings) } }
    }
    /// Whether the pane has its search field on screen, so that a click may take the keyboard.
    private(set) var fieldShown = false

    /// Set by the controller: folds the panel, which would catch the service's clicks.
    var onPress: (() -> Void)?

    private let client: DotaConnecting
    private let announcer: DotaAnnouncing
    private let source: String
    private let onSettingsChange: (DotaSettings) -> Void
    private let pace: Pace
    private var command: Task<Void, Never>?
    private var look: Task<Void, Never>?
    private var following: Task<Void, Never>?
    /// The session whose end is news; one that had ended before Cyclop looked is not.
    private var watched: String?
    /// The found match the owner has been told about.
    private var toldMatch: Int?
    /// The pick they have been told about; a hero that both teams chose is picked anew.
    private var toldPick: Int?

    init(
        client: DotaConnecting = DotaClient(), announcer: DotaAnnouncing = SystemDotaAnnouncer(),
        settings: DotaSettings = DotaSettings(), onSettingsChange: @escaping (DotaSettings) -> Void = { _ in },
        source: String = "live", pace: Pace = Pace()
    ) {
        self.client = client
        self.announcer = announcer
        self.settings = settings
        self.onSettingsChange = onSettingsChange
        self.source = source
        self.pace = pace
    }

    var isRunning: Bool { session.map { !$0.hasEnded } ?? false }
    var canStop: Bool { isRunning && session?.state == .queueing && step == nil }

    func setFieldShown(_ shown: Bool) { fieldShown = shown }

    // MARK: - Tab background

    /// One look for a search that is already running; without one nothing goes on in the background.
    func start() { refresh() }

    /// The search itself goes on in the service.
    func stop() {
        command?.cancel()
        look?.cancel()
        following?.cancel()
        (command, look, following) = (nil, nil, nil)
        forget()
        (step, session, problem, stopRefusal) = (nil, nil, nil, nil)
    }

    /// The panel opened. A service that is down is left alone until the button needs it.
    func refresh() {
        guard step == nil, following == nil, look == nil else { return }
        look = Task {
            let status = try? await client.status()
            guard !Task.isCancelled else { return }
            look = nil
            guard let status, step == nil else { return }
            if problem == .notAnswering || problem == .unauthorized { problem = nil }
            take(status)
        }
    }

    // MARK: - Commands

    func findMatch() {
        guard step == nil, !isRunning else { return }
        problem = nil
        stopRefusal = nil
        step = .starting
        onPress?()
        announcer.prepare()
        command = Task {
            do {
                try await begin()
                try Task.checkCancellation()
                step = nil
            } catch {
                guard !Task.isCancelled else { return }
                step = nil
                fail(Problem(error))
            }
        }
    }

    private func begin() async throws {
        let missing = try await wakingHealth().missingPermissions
        try Task.checkCancellation()
        guard missing.isEmpty else { return fail(.permissions(missing)) }
        do {
            show(try await client.start(settings.search(source: source)))
        } catch let error as DotaError {
            // Running already, or started with the answer lost on the way.
            guard error == .unreachable || error.isConflict else { throw error }
            let status = try await client.status()
            try Task.checkCancellation()
            guard let running = status.session, !running.hasEnded else { throw error }
            show(running)
        }
    }

    private func wakingHealth() async throws -> DotaHealth {
        do {
            return try await client.health()
        } catch DotaError.unreachable {
            try Task.checkCancellation()
            step = .waking
            await client.wake()
            let deadline = SuspendingClock.now + pace.wake
            while SuspendingClock.now < deadline {
                try await Task.sleep(for: pace.poll)
                do { return try await client.health() } catch DotaError.unreachable {}
            }
            throw DotaError.unreachable
        }
    }

    /// The panel is folded by now, so the reason goes out as news too.
    private func fail(_ problem: Problem) {
        self.problem = problem
        announcer.announce(.ended(DotaWords.problem(problem)))
    }

    func stopSearch() {
        guard canStop else { return }
        stopRefusal = nil
        step = .stopping
        command = Task {
            var refusal: String?
            do {
                show(try await client.cancel())
            } catch {
                guard !Task.isCancelled else { return }
                switch error as? DotaError {
                case .conflict(let detail): refusal = detail
                case .notFound: break
                default: refusal = localized("the service did not answer")
                }
                if let status = try? await client.status(), !Task.isCancelled { take(status) }
            }
            guard !Task.isCancelled else { return }
            // Past the queue the pane says itself why there is no stopping.
            if isRunning, session?.state == .queueing { stopRefusal = refusal }
            step = nil
            // The panel is folded, and an owner who thinks the search is over may walk away from a match.
            if isRunning { announcer.warn() }
        }
    }

    // MARK: - The session

    private func take(_ status: DotaStatus) {
        if let next = status.session { return show(next) }
        session = nil
        following?.cancel()
        following = nil
    }

    /// Every news about a session comes through here: an answer, a look or an event.
    private func show(_ next: DotaSession) {
        if let session, session.id == next.id {
            // An answer that was on its way while an event overtook it.
            guard next.lastSeq >= session.lastSeq, next.hasEnded || !session.hasEnded else { return }
            if next.lastSeq > session.lastSeq { stopRefusal = nil }
        }
        if session != next { session = next }
        if next.hasEnded {
            following?.cancel()
            following = nil
        } else if watched != next.id {
            forget()
            watched = next.id
        }
        tell(next)
        if !next.hasEnded, following == nil { follow() }
    }

    private func tell(_ session: DotaSession) {
        guard watched == session.id else { return }
        let told = toldMatch == session.lastMatch
        let toldPick = toldPick != nil && toldPick == session.pick?.seq
        if session.hasEnded { forget() }
        switch (session.hasEnded, session.outcome) {
        case (false, _):
            switch session.state {
            case .queueing:
                guard toldMatch != nil else { return }
                (toldMatch, self.toldPick) = (nil, nil)
                announcer.announce(.fellThrough)
            case .accepted, .drafting, .picking:
                guard !told else { return }
                toldMatch = session.lastMatch
                announcer.announce(session.picksHero ? .willPick : .accepted)
            case .picked:
                guard !toldPick else { return }
                (toldMatch, self.toldPick) = (session.lastMatch, session.pick?.seq)
                announcer.announce(.picked(session.pick?.detail))
            default: break
            }
        case (true, .accepted):
            announcer.announce(session.sawStart ? .started : .ended(DotaWords.ending(session)))
        case (true, .picked):
            if !toldPick { announcer.announce(.picked(session.pick?.detail)) }
        case (true, .cancelled) where session.transitions.contains { $0.trigger == "command:cancel" }:
            break
        case (true, .rehearsed):
            break
        case (true, _):
            announcer.announce(.ended(DotaWords.ending(session)))
        }
    }

    private func forget() { (watched, toldMatch, toldPick) = (nil, nil, nil) }

    // MARK: - Following

    /// Keeps the event stream for as long as the session runs, with App Nap held off.
    private func follow() {
        following = Task {
            let activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Following a Dota 2 search")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            var silentSince: SuspendingClock.Instant?
            var failures = 0
            while !Task.isCancelled {
                var trouble: Error = DotaError.unreachable
                do {
                    let signals = client.signals()
                    try await catchUp()
                    (silentSince, failures) = (nil, 0)
                    for try await signal in signals {
                        try Task.checkCancellation()
                        try await take(signal)
                    }
                } catch {
                    trouble = error
                }
                guard !Task.isCancelled else { return }
                failures += 1
                let since = silentSince ?? .now
                silentSince = since
                guard SuspendingClock.now - since < pace.silence else { return lose(trouble) }
                if failures == 2 { await client.wake() }
                try? await Task.sleep(for: pace.retry)
            }
        }
    }

    private func catchUp() async throws {
        let status = try await client.status()
        try Task.checkCancellation()
        take(status)
    }

    private func take(_ signal: DotaSignal) async throws {
        guard case .transition(let next) = signal, var current = session, current.id == next.sessionId,
            next.seq <= current.lastSeq + 1, next.toState != .idle
        else { return try await catchUp() }  // the outcome is only in the session itself
        guard next.seq > current.lastSeq else { return }
        current.transitions.append(next)
        current.state = next.toState
        show(current)
    }

    /// The service fell silent with a search on. Whether it goes on in Dota is unknown.
    private func lose(_ error: Error) {
        following = nil
        forget()
        session = nil
        problem = error as? DotaError == .unauthorized ? .unauthorized : .notAnswering
        announcer.announce(.ended(localized("The service stopped answering during the search. Check Dota")))
    }

    private func updateHold() {
        let next: Hold
        if step == .stopping || (isRunning && session?.state.isClicking == true) {
            next = .clear
        } else {
            next = step != nil || isRunning ? .quiet : .none
        }
        if hold != next { hold = next }
    }
}

private extension DotaState {
    /// The service has the mouse or the keyboard in Dota.
    var isClicking: Bool { self == .startSearch || self == .matchFound || self == .picking }
}

private extension DotaError {
    var isConflict: Bool { if case .conflict = self { true } else { false } }
}

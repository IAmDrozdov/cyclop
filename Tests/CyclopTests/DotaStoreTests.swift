import Foundation
import Testing
@testable import Cyclop

/// Тесты на `DotaStore`: нажатие, ход поиска, чем он кончился и о чём сказано владельцу.
/// Сервис поддельный: держит одну сессию, как настоящий, и рассылает её переходы.
@MainActor
struct DotaStoreTests {
    // MARK: - Обвязка

    final class FakeService: DotaConnecting, @unchecked Sendable {
        private let lock = NSLock()
        private var current: DotaSession?
        private var streams: [AsyncThrowingStream<DotaSignal, Error>.Continuation] = []
        private var closed = 0
        private var asked: [String] = []
        private var trouble: [String: DotaError] = [:]
        private var missing: [String] = []
        private var comesUpOnWake = false
        private var heroes: [String] = []

        private func locked<T>(_ body: () throws -> T) rethrows -> T { try lock.withLock(body) }

        var calls: [String] { locked { asked } }
        func count(_ call: String) -> Int { calls.filter { $0 == call }.count }
        /// Сколько потоков открыто и ещё не закрыто этой стороной или той.
        var openStreams: Int { count("events") - locked { closed } }
        var session: DotaSession? { locked { current } }
        /// Герои последнего начатого поиска.
        var asksFor: [String] { locked { heroes } }

        // Чем ответить: ошибка по имени вызова, «all» — сервис лежит целиком.
        func fail(_ call: String, _ error: DotaError?) { locked { trouble[call] = error } }
        func lacks(_ names: [String]) { locked { missing = names } }
        func startOnWake() { locked { comesUpOnWake = true } }

        private func answer(_ call: String) throws {
            try locked {
                asked.append(call)
                if let error = trouble["all"] ?? trouble[call] { throw error }
            }
        }

        func begin(id: String = "s1") {
            locked {
                current = DotaSession(
                    id: id, source: "live", state: .idle, startedAt: Date(), transitions: [], heroList: heroes)
            }
            move(to: .ensureClient, "command:start")
        }

        /// Переход; `heard: false` — случился, пока поток был оборван.
        func move(to state: DotaState, _ trigger: String = "screen", _ detail: String? = nil, heard: Bool = true) {
            let (event, listeners) = locked { () -> (DotaTransition, [AsyncThrowingStream<DotaSignal, Error>.Continuation]) in
                let event = DotaTransition(
                    sessionId: current!.id, seq: current!.lastSeq + 1, toState: state, at: Date(), trigger: trigger, detail: detail)
                current!.transitions.append(event)
                current!.state = state
                return (event, streams)
            }
            if heard { listeners.forEach { $0.yield(.transition(event)) } }
        }

        func end(_ outcome: DotaOutcome, _ trigger: String = "session_end", _ detail: String? = nil, heard: Bool = true) {
            locked {
                current!.outcome = outcome
                current!.endedAt = Date()
            }
            move(to: .idle, trigger, detail, heard: heard)
        }

        func drop() {
            let old = locked { defer { streams = [] }; return streams }
            old.forEach { $0.finish(throwing: DotaError.unreachable) }
        }

        func health() async throws -> DotaHealth {
            try answer("health")
            return DotaHealth(missingPermissions: locked { missing })
        }

        func start(_ search: DotaSearch) async throws -> DotaSession {
            try answer("start \(search.preset) \(search.source)")
            locked { heroes = search.heroList }
            begin()
            return session!
        }

        func status() async throws -> DotaStatus {
            try answer("status")
            return DotaStatus(session: session)
        }

        func cancel() async throws -> DotaSession {
            try answer("cancel")
            move(to: .cancelled, "command:cancel")
            end(.cancelled)
            return session!
        }

        func signals() -> AsyncThrowingStream<DotaSignal, Error> {
            AsyncThrowingStream { continuation in
                do {
                    try answer("events")
                    // Как в настоящем клиенте: продолжение держит тот, кто пишет, а не читатель.
                    locked { streams.append(continuation) }
                    continuation.onTermination = { [weak self] _ in self?.locked { self?.closed += 1 } }
                } catch {
                    locked { closed += 1 }
                    continuation.finish(throwing: error)
                }
            }
        }

        func wake() async {
            locked {
                asked.append("wake")
                if comesUpOnWake { trouble["all"] = nil }
            }
        }
    }

    final class Ears: DotaAnnouncing {
        var news: [DotaNews] = []
        var prepared = 0
        var warnings = 0
        func warn() { warnings += 1 }
        func prepare() { prepared += 1 }
        func announce(_ news: DotaNews) { self.news.append(news) }
    }

    @MainActor
    final class Bench {
        let service = FakeService()
        let ears = Ears()
        let store: DotaStore
        var folded = 0

        init(_ settings: DotaSettings = DotaSettings()) {
            store = DotaStore(
                client: service, announcer: ears, settings: settings,
                pace: .init(poll: .milliseconds(5), wake: .milliseconds(150), retry: .milliseconds(5),
                    // Запас на медленные таймеры: рядом с игрой сон на 5 мс длится около 90.
                    silence: .milliseconds(800)))
            store.onPress = { [weak self] in self?.folded += 1 }
        }

        func until(_ done: () -> Bool) async {
            for _ in 0..<600 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
        }

        /// Нажатие и поиск, дошедший до очереди.
        func search() async {
            store.findMatch()
            await until { store.step == nil && service.openStreams == 1 }
            service.move(to: .startSearch)
            service.move(to: .queueing)
            await until { store.session?.state == .queueing }
        }

        func move(to state: DotaState, detail: String? = nil) async {
            service.move(to: state, "screen", detail)
            await until { store.session?.state == state && store.session?.lastSeq == service.session?.lastSeq }
        }

        /// Принятый матч с двумя выбранными героями.
        static func drafting() async -> Bench {
            var settings = DotaSettings()
            settings.put("axe", into: 0)
            settings.put("zuus", into: 1)
            let bench = Bench(settings)
            await bench.search()
            await bench.move(to: .matchFound)
            await bench.move(to: .accepted)
            await bench.move(to: .drafting)
            return bench
        }

        func end(_ outcome: DotaOutcome, _ trigger: String = "session_end", _ detail: String? = nil) async {
            service.end(outcome, trigger, detail)
            await until { !store.isRunning }
        }
    }

    // MARK: - Нажатие

    @Test func aPressAsksForARankedSearchInTheRealDotaAndFoldsThePanel() async {
        let bench = Bench()
        bench.store.findMatch()
        #expect(bench.folded == 1)
        #expect(bench.ears.prepared == 1)
        #expect(bench.store.hold == .quiet)
        await bench.until { bench.store.step == nil }
        #expect(bench.service.calls.prefix(2) == ["health", "start ranked live"])
        #expect(bench.store.session?.state == .ensureClient)
        #expect(bench.store.problem == nil)
        #expect(bench.ears.news.isEmpty)
    }

    @Test func aSecondPressDuringASearchDoesNothing() async {
        let bench = Bench()
        await bench.search()
        bench.store.findMatch()
        #expect(bench.store.step == nil)
        #expect(bench.service.count("start ranked live") == 1)
    }

    @Test func aSearchAlreadyRunningIsShownInsteadOfAnError() async {
        let bench = Bench()
        bench.service.begin(id: "other")
        bench.service.move(to: .queueing)
        bench.service.fail("start ranked live", .conflict("session other is already running"))
        bench.store.findMatch()
        await bench.until { bench.store.step == nil }
        #expect(bench.store.session?.id == "other")
        #expect(bench.store.canStop)
        #expect(bench.store.problem == nil)
        #expect(bench.ears.news.isEmpty)
    }

    @Test func aLostAnswerToTheStartFindsTheSessionThatDidStart() async {
        let bench = Bench()
        bench.service.begin()
        bench.service.fail("start ranked live", .unreachable)
        bench.store.findMatch()
        await bench.until { bench.store.step == nil }
        #expect(bench.store.isRunning)
        #expect(bench.store.problem == nil)
    }

    @Test(arguments: [
        (DotaError.unauthorized, DotaStore.Problem.unauthorized),
        (.invalid("missing macOS permission: Accessibility"), .failed("missing macOS permission: Accessibility")),
        (.broken(500), .broken(500)),
    ])
    func aRefusedStartIsSaidWithItsReason(error: DotaError, problem: DotaStore.Problem) async {
        let bench = Bench()
        bench.service.fail("start ranked live", error)
        bench.store.findMatch()
        await bench.until { bench.store.step == nil }
        #expect(bench.store.problem == problem)
        #expect(!bench.store.isRunning)
        #expect(bench.store.hold == .none)
        #expect(bench.ears.news == [.ended(DotaWords.problem(problem))])
        #expect(bench.service.openStreams == 0)
    }

    /// Папку сервиса перенесли вместе с репозиторием — команда ведёт туда, где собрано приложение.
    @Test func theInstallCommandFollowsTheCheckout() throws {
        let checkout = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cyclop-checkout-\(UUID().uuidString)")
        let service = checkout.appendingPathComponent("dota-autoq")
        let app = checkout.appendingPathComponent("build/Cyclop.app")
        #expect(DotaWords.serviceFolder(besides: app) == NSHomeDirectory() + "/pets/cyclop/dota-autoq")
        try FileManager.default.createDirectory(at: service, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: checkout) }
        try Data().write(to: service.appendingPathComponent("pyproject.toml"))
        #expect(DotaWords.serviceFolder(besides: app) == service.path)
    }

    @Test func missingPermissionsAreNamedAndNothingIsStarted() async {
        let bench = Bench()
        bench.service.lacks(["Screen Recording", "Accessibility"])
        bench.store.findMatch()
        await bench.until { bench.store.step == nil }
        #expect(bench.store.problem == .permissions(["Screen Recording", "Accessibility"]))
        #expect(bench.service.calls == ["health"])
        #expect(bench.ears.news.count == 1)
    }

    // MARK: - Сервис не отвечает

    @Test func aServiceThatIsDownIsStartedOnceAndThenAsked() async {
        let bench = Bench()
        bench.service.fail("all", .unreachable)
        bench.service.startOnWake()
        bench.store.findMatch()
        await bench.until { bench.store.step == nil }
        #expect(bench.service.count("wake") == 1)
        #expect(bench.store.isRunning)
    }

    @Test func aServiceThatDoesNotComeUpIsReportedAfterOneTry() async {
        let bench = Bench()
        bench.service.fail("all", .unreachable)
        bench.store.findMatch()
        await bench.until { bench.store.step == .waking }
        #expect(bench.store.step == .waking)
        await bench.until { bench.store.step == nil }
        #expect(bench.store.problem == .notAnswering)
        #expect(bench.service.count("wake") == 1)
        #expect(bench.service.count("start ranked live") == 0)
        #expect(bench.ears.news.count == 1)
    }

    // MARK: - Ход поиска

    @Test func theScreenIsLeftToDotaWhileTheServiceClicks() async {
        let bench = Bench()
        await bench.search()
        #expect(bench.store.hold == .quiet)
        await bench.move(to: .matchFound)
        #expect(bench.store.hold == .clear)
        #expect(!bench.store.canStop)
        await bench.move(to: .accepted)
        #expect(bench.store.hold == .quiet)
        #expect(!bench.store.canStop)
        await bench.end(.accepted, "screen:in_match")
        #expect(bench.store.hold == .none)
    }

    @Test func stopIsOffUntilTheQueueBegins() async {
        let bench = Bench()
        bench.store.findMatch()
        await bench.until { bench.store.step == nil && bench.service.openStreams == 1 }
        #expect(!bench.store.canStop)
        await bench.move(to: .startSearch)
        #expect(bench.store.hold == .clear)
        #expect(!bench.store.canStop)
        await bench.move(to: .queueing)
        #expect(bench.store.canStop)
    }

    @Test func anAcceptedMatchIsNotYetAStartedOne() async {
        let bench = Bench()
        await bench.search()
        await bench.move(to: .matchFound)
        #expect(bench.ears.news.isEmpty)
        await bench.move(to: .accepted)
        #expect(bench.ears.news == [.accepted])
        await bench.end(.accepted, "screen:in_match")
        #expect(bench.ears.news == [.accepted, .started])
        #expect(bench.store.session?.outcome == .accepted)
    }

    @Test func aMatchWhoseStartWasNotSeenSendsTheOwnerToDota() async {
        let bench = Bench()
        await bench.search()
        await bench.move(to: .matchFound)
        await bench.move(to: .accepted)
        await bench.end(.accepted, "match_watch_timeout", "the draft was not seen")
        #expect(bench.ears.news.count == 2)
        #expect(bench.ears.news.last?.isGood == false)
        #expect(bench.ears.news.last?.text.contains("the draft was not seen") == true)
    }

    @Test func afterARequeueTheSearchGoesOnAndTheNextMatchIsToldToo() async {
        let bench = Bench()
        await bench.search()
        let queued = bench.store.session?.queuedAt
        await bench.move(to: .matchFound)
        await bench.move(to: .accepted)
        await bench.move(to: .queueing)
        #expect(bench.store.canStop)
        #expect(bench.store.isRunning)
        #expect(bench.store.session?.queuedAt == queued)
        #expect(bench.ears.news == [.accepted, .fellThrough])
        #expect(DotaNews.fellThrough.sound == nil)
        await bench.move(to: .matchFound)
        await bench.move(to: .accepted)
        #expect(bench.ears.news == [.accepted, .fellThrough, .accepted])
    }

    // MARK: - Герои

    @Test func thePressAsksForTheModeAndTheHeroesInTheirOrder() async {
        var settings = DotaSettings()
        settings.mode = .turbo
        settings.put("zuus", into: 2)
        settings.put("axe", into: 0)
        let bench = Bench(settings)
        await bench.search()
        #expect(bench.service.count("start turbo live") == 1)
        #expect(bench.service.asksFor == ["axe", "zuus"])
    }

    @Test func thePickIsFollowedFromTheTurnToTheHero() async {
        let bench = await Bench.drafting()
        #expect(bench.ears.news == [.willPick])
        #expect(bench.store.hold == .quiet)
        #expect(!bench.store.canStop)
        await bench.move(to: .picking, detail: "Axe")
        #expect(bench.store.hold == .clear)
        #expect(DotaWords.progress(bench.store.session!).contains("Axe"))
        await bench.move(to: .picking, detail: "Zeus")
        #expect(DotaWords.progress(bench.store.session!).contains("Zeus"))
        await bench.move(to: .picked, detail: "Zeus")
        #expect(bench.store.hold == .quiet)
        #expect(bench.ears.news == [.willPick, .picked("Zeus")])
        await bench.end(.picked, "strategy_time")
        #expect(bench.ears.news == [.willPick, .picked("Zeus")])
        #expect(DotaWords.ending(bench.store.session!).contains("Zeus"))
    }

    /// Обе команды взяли одного героя: он уходит, и пик идёт заново.
    @Test func aSecondPickIsToldToo() async {
        let bench = await Bench.drafting()
        await bench.move(to: .picking, detail: "Axe")
        await bench.move(to: .picked, detail: "Axe")
        await bench.move(to: .picking, detail: "Zeus")
        await bench.move(to: .picked, detail: "Zeus")
        #expect(bench.ears.news == [.willPick, .picked("Axe"), .picked("Zeus")])
    }

    @Test func aPickMissedByTheStreamIsToldAtTheEnd() async {
        let bench = await Bench.drafting()
        bench.service.move(to: .picking, "turn", heard: false)
        bench.service.move(to: .picked, "action:pick", "Pudge", heard: false)
        await bench.end(.picked)
        #expect(bench.ears.news == [.willPick, .picked("Pudge")])
    }

    @Test func aHeroNotPickedIsToldWithTheReason() async {
        let bench = await Bench.drafting()
        await bench.end(.unpicked, "draft_gone", "the draft is not on the screen")
        #expect(bench.ears.news.count == 2)
        #expect(bench.ears.news.last?.isGood == false)
        #expect(bench.ears.news.last?.text.contains("the draft is not on the screen") == true)
    }

    /// Прежний сервис принимает список героев, но заканчивает на принятом матче.
    @Test func aServiceThatDoesNotPickLeavesItToTheOwnerWithNews() async {
        var settings = DotaSettings()
        settings.put("axe", into: 0)
        let bench = Bench(settings)
        await bench.search()
        await bench.move(to: .matchFound)
        await bench.move(to: .accepted)
        await bench.end(.accepted, "screen:in_match")
        #expect(bench.ears.news == [.willPick, .started])
    }

    @Test func aMatchThatFellApartInItsDraftIsSearchedAgain() async {
        let bench = await Bench.drafting()
        await bench.move(to: .queueing)
        #expect(bench.store.canStop)
        await bench.move(to: .matchFound)
        await bench.move(to: .accepted)
        #expect(bench.ears.news == [.willPick, .fellThrough, .willPick])
    }

    // MARK: - Чем кончилось

    @Test func aMatchAnsweredByTheOwnerIsToldAtTheEnd() async {
        let bench = Bench()
        await bench.search()
        await bench.move(to: .matchFound)
        await bench.end(.accepted, "screen:in_match")
        #expect(bench.ears.news == [.started])
    }

    @Test(arguments: [
        (DotaOutcome.failed, "error:ActionNotConfirmed", "no main_menu within 300 s"),
        (.missed, "screen:in_match", "a match started without the program"),
        (.interrupted, "daemon_shutdown", "no search cancelled"),
        (.unknown, "something_new", ""),
    ])
    func anUnexpectedEndIsToldWithItsReasonAndNothingIsRestarted(outcome: DotaOutcome, trigger: String, detail: String) async {
        let bench = Bench()
        await bench.search()
        await bench.end(outcome, trigger, detail)
        #expect(bench.ears.news == [.ended(DotaWords.ending(bench.service.session!))])
        #expect(bench.service.count("start ranked live") == 1)
        #expect(bench.store.hold == .none)
        if outcome == .failed { #expect(bench.ears.news.first?.text.contains(detail) == true) }
    }

    @Test(arguments: ["max_queue_time", "dota_closed", "daemon_shutdown", "screen:main_menu"])
    func aSearchCancelledNotByTheOwnerIsTold(trigger: String) async {
        let bench = Bench()
        await bench.search()
        await bench.move(to: .cancelled, trigger)
        await bench.end(.cancelled)
        #expect(bench.ears.news.count == 1)
        #expect(bench.ears.news.first?.text == DotaWords.ending(bench.store.session!))
    }

    @Test func aRehearsalEndsQuietly() async {
        let bench = Bench()
        await bench.search()
        await bench.move(to: .matchFound)
        await bench.end(.rehearsed)
        #expect(bench.ears.news.isEmpty)
    }

    @Test func aMatchAcceptedAndThenLostIsToldAsAFailure() async {
        let bench = Bench()
        await bench.search()
        await bench.move(to: .matchFound)
        await bench.move(to: .accepted)
        await bench.end(.failed, "screen:main_menu", "no match started")
        #expect(bench.ears.news.count == 2)
        #expect(bench.ears.news.last != .accepted)
    }

    // MARK: - Стоп

    @Test func stopEndsTheSearchWithoutNews() async {
        let bench = Bench()
        await bench.search()
        bench.store.stopSearch()
        #expect(bench.store.step == .stopping)
        #expect(bench.store.hold == .clear)
        await bench.until { bench.store.step == nil }
        #expect(!bench.store.isRunning)
        #expect(bench.store.session?.outcome == .cancelled)
        #expect(bench.ears.news.isEmpty)
        #expect(bench.ears.warnings == 0)
    }

    @Test func anUnconfirmedStopSaysWhyAndTheSearchGoesOn() async {
        let bench = Bench()
        await bench.search()
        bench.service.fail("cancel", .conflict("the search was not cancelled"))
        bench.store.stopSearch()
        await bench.until { bench.store.step == nil }
        #expect(bench.store.stopRefusal == "the search was not cancelled")
        #expect(bench.ears.warnings == 1)
        #expect(bench.store.canStop)
        #expect(bench.ears.news.isEmpty)
        await bench.move(to: .matchFound)
        #expect(bench.store.stopRefusal == nil)
        await bench.move(to: .accepted)
        #expect(bench.ears.news == [.accepted])
    }

    @Test func aStopThatCameAfterTheMatchShowsTheMatch() async {
        let bench = Bench()
        await bench.search()
        bench.service.fail("cancel", .conflict("it is in match_found"))
        bench.service.move(to: .matchFound, heard: false)
        bench.store.stopSearch()
        await bench.until { bench.store.step == nil }
        #expect(bench.store.session?.state == .matchFound)
        #expect(bench.store.stopRefusal == nil)
    }

    @Test func aStopWithNoSessionLeftShowsHowItEnded() async {
        let bench = Bench()
        await bench.search()
        bench.service.fail("cancel", .notFound("no session is running"))
        bench.service.end(.failed, "error", "lost the window", heard: false)
        bench.store.stopSearch()
        await bench.until { bench.store.step == nil }
        #expect(!bench.store.isRunning)
        #expect(bench.ears.news.count == 1)
        #expect(bench.store.stopRefusal == nil)
    }

    // MARK: - Поток событий

    @Test func aBrokenStreamIsOpenedAgainAndWhatWasMissedIsCaughtUp() async {
        let bench = Bench()
        await bench.search()
        bench.service.move(to: .matchFound, heard: false)
        bench.service.move(to: .accepted, heard: false)
        bench.service.drop()
        await bench.until { bench.store.session?.state == .accepted && bench.service.openStreams == 1 }
        #expect(bench.ears.news == [.accepted])
        #expect(bench.service.count("wake") == 0)
        await bench.end(.accepted, "screen:in_match")
        #expect(bench.ears.news == [.accepted, .started])
    }

    @Test func aGapInTheEventsIsFilledFromTheSession() async {
        let bench = Bench()
        await bench.search()
        bench.service.move(to: .matchFound, heard: false)
        await bench.move(to: .accepted)
        #expect(bench.store.session?.transitions.count == bench.service.session?.transitions.count)
        #expect(bench.ears.news == [.accepted])
    }

    @Test func aServiceRestartedMidSearchIsAskedHowItEnded() async {
        let bench = Bench()
        await bench.search()
        bench.service.end(.interrupted, "daemon_shutdown", heard: false)
        bench.service.drop()
        await bench.until { !bench.store.isRunning }
        #expect(bench.ears.news.count == 1)
        #expect(bench.store.session?.outcome == .interrupted)
    }

    @Test func aServiceSilentForTooLongIsGivenUpOnceWithNews() async {
        let bench = Bench()
        await bench.search()
        bench.service.fail("all", .unreachable)
        bench.service.drop()
        await bench.until { bench.store.problem != nil }
        #expect(bench.store.problem == .notAnswering)
        #expect(bench.store.hold == .none)
        #expect(bench.ears.news.count == 1)
        #expect(bench.service.count("wake") == 1)
        let asked = bench.service.calls.count
        try? await Task.sleep(for: .milliseconds(60))
        #expect(bench.service.calls.count == asked)
    }

    @Test func aStreamIsClosedWhenTheSearchEndsAndWhenTheTabIsHidden() async {
        let ended = Bench()
        await ended.search()
        await ended.end(.accepted, "screen:in_match")
        await ended.until { ended.service.openStreams == 0 }
        #expect(ended.service.openStreams == 0)

        let stopped = Bench()
        await stopped.search()
        stopped.store.stopSearch()
        await stopped.until { stopped.store.step == nil && stopped.service.openStreams == 0 }
        #expect(stopped.service.openStreams == 0)

        let hidden = Bench()
        await hidden.search()
        hidden.store.stop()
        await hidden.until { hidden.service.openStreams == 0 }
        #expect(hidden.service.openStreams == 0)
    }

    @Test func aStreamWhoseCatchUpFailsIsClosedBeforeTheNextOne() async {
        let bench = Bench()
        await bench.search()
        bench.service.fail("status", .unreachable)
        bench.service.drop()
        await bench.until { bench.service.count("events") >= 6 }
        #expect(bench.service.count("events") >= 6)
        #expect(bench.service.openStreams <= 1)
        await bench.until { bench.store.problem != nil && bench.service.openStreams == 0 }
        #expect(bench.service.openStreams == 0)
    }

    // MARK: - Без поиска

    @Test func withoutASearchOneLookIsAllAndAnOldEndIsNotNews() async {
        let bench = Bench()
        bench.service.begin()
        bench.service.end(.failed, "error", "yesterday")
        bench.store.start()
        await bench.until { bench.store.session != nil }
        try? await Task.sleep(for: .milliseconds(40))
        #expect(bench.service.calls == ["status"])
        #expect(bench.ears.news.isEmpty)
        #expect(bench.store.hold == .none)
    }

    @Test func aSearchStartedElsewhereIsFoundWhenThePanelOpens() async {
        let bench = Bench()
        bench.service.begin()
        bench.service.move(to: .queueing)
        bench.store.refresh()
        await bench.until { bench.service.openStreams == 1 }
        #expect(bench.store.canStop)
        await bench.move(to: .matchFound)
        await bench.move(to: .accepted)
        #expect(bench.ears.news == [.accepted])
    }

    @Test func aServiceThatIsDownIsLeftAloneWhenThePanelOpens() async {
        let bench = Bench()
        bench.service.fail("all", .unreachable)
        bench.store.refresh()
        await bench.until { bench.service.count("status") == 1 }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(bench.service.calls == ["status"])
        #expect(bench.store.problem == nil)
    }

    @Test func aHiddenTabStopsFollowing() async {
        let bench = Bench()
        await bench.search()
        bench.store.stop()
        #expect(bench.store.hold == .none)
        bench.service.move(to: .matchFound)
        bench.service.move(to: .accepted)
        try? await Task.sleep(for: .milliseconds(40))
        #expect(bench.ears.news.isEmpty)
        #expect(bench.service.count("cancel") == 0)
    }
}

private extension DotaStoreTests.Bench {
    func move(to state: DotaState, _ trigger: String) async {
        service.move(to: state, trigger)
        await until { store.session?.state == state }
    }
}

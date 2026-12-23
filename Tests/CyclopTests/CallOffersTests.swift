import Foundation
import Testing
@testable import Cyclop

/// Тесты на `CallOffers`: что предложено вокруг звонка и что делает ответ. Кто занял звук,
/// подаётся вручную; запись, распознавание и журнал — подделки из `MeetingStoreTests`.
@MainActor
struct CallOffersTests {
    /// Опрос в тестах молчит: отсчёты приходят через `take`.
    private struct Silent: CallActivityReading {
        func activity() async -> [CallApp: CallActivity] { [:] }
    }

    private static let slack = CallApp.owning(process: "com.tinyspeck.slackmacgap")!
    private static let call: [CallApp: CallActivity] = [slack: CallActivity(microphone: true, sound: true)]

    @MainActor
    private final class Bench {
        let store: MeetingStore
        let offers: CallOffers
        let capture: MeetingStoreTests.FakeCapture
        var opened: [Meeting.ID] = []
        /// Часы отсчётов впереди настоящих: молчащий опрос идёт своим чередом и на них не влияет.
        private var clock = Date().addingTimeInterval(3600)

        init(
            engine: MeetingStoreTests.FakeEngine = .init(),
            lifetime: @escaping (CallOffers.Offer) -> TimeInterval? = { _ in nil }
        ) throws {
            capture = .init()
            store = try MeetingStoreTests.makeStore(capture: capture, engine: engine).store
            offers = CallOffers(meetings: store, reader: Silent(), lifetime: lifetime)
            offers.onOpen = { [weak self] in self?.opened.append($0) }
        }

        func sample(_ activity: [CallApp: CallActivity], seconds: Int) {
            for _ in 0..<seconds {
                clock.addTimeInterval(1)
                offers.take(activity, at: clock)
            }
        }

        func until(_ done: () -> Bool) async {
            for _ in 0..<300 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
        }
    }

    /// Стенд, где журнал слушают, а опрос не идёт: `start()` запускает и его, и он подал бы пустые отсчёты.
    private static func makeBench(
        engine: MeetingStoreTests.FakeEngine = .init(),
        lifetime: @escaping (CallOffers.Offer) -> TimeInterval? = { _ in nil }
    ) throws -> Bench {
        let bench = try Bench(engine: engine, lifetime: lifetime)
        bench.store.start()
        bench.offers.watchMeetings()
        return bench
    }

    // MARK: - Звонок начался

    @Test func aCallIsOfferedForRecordingAndNothingStartsByItself() throws {
        let bench = try Self.makeBench()
        bench.sample(Self.call, seconds: 5)
        #expect(bench.offers.offer == .record(Self.slack))
        #expect(bench.store.recording == nil)
    }

    @Test func acceptingStartsTheRecording() async throws {
        let bench = try Self.makeBench()
        bench.sample(Self.call, seconds: 5)
        bench.offers.accept()
        await bench.until { bench.offers.offer == .started }
        #expect(bench.offers.offer == .started)
        #expect(bench.store.recording != nil)
    }

    @Test func anOfferHiddenByASearchInDotaDoesNotRunOut() async throws {
        let bench = try Self.makeBench(lifetime: { _ in 0.05 })
        bench.offers.isHidden = true
        bench.sample(Self.call, seconds: 5)
        try await Task.sleep(for: .milliseconds(150))
        #expect(bench.offers.offer == .record(Self.slack))
        bench.offers.isHidden = false
        await bench.until { bench.offers.offer == nil }
        #expect(bench.offers.offer == nil)
    }

    @Test func aRefusalIsNotAskedAgainInTheSameCall() throws {
        let bench = try Self.makeBench()
        bench.sample(Self.call, seconds: 5)
        bench.offers.dismiss()
        bench.sample(Self.call, seconds: 600)
        #expect(bench.offers.offer == nil)
    }

    @Test func aCallThatEndsUnansweredTakesItsOfferAway() throws {
        let bench = try Self.makeBench()
        bench.sample(Self.call, seconds: 5)
        bench.sample([:], seconds: 10)
        #expect(bench.offers.offer == nil)
    }

    @Test func aRecordingStartedFromThePaneAnswersTheOffer() async throws {
        let bench = try Self.makeBench()
        bench.sample(Self.call, seconds: 5)
        await bench.store.startRecording()
        #expect(bench.offers.offer == nil)
    }

    @Test func aCallDuringARecordingIsNotOffered() async throws {
        let bench = try Self.makeBench()
        await bench.store.startRecording()
        bench.sample(Self.call, seconds: 10)
        #expect(bench.offers.offer == nil)
    }

    @Test func aRefusedMicrophoneIsSaid() async throws {
        let bench = try Self.makeBench()
        bench.capture.access = .denied
        bench.sample(Self.call, seconds: 5)
        bench.offers.accept()
        await bench.until { bench.offers.offer == .microphoneOff }
        #expect(bench.offers.offer == .microphoneOff)
    }

    @Test func aRecordingThatCannotStartIsSaid() async throws {
        let bench = try Self.makeBench()
        bench.capture.failsToStart = true
        bench.sample(Self.call, seconds: 5)
        bench.offers.accept()
        await bench.until { bench.offers.offer == .startFailed }
        #expect(bench.offers.offer == .startFailed)
    }

    // MARK: - Звонок кончился

    private static func recordedCall(_ bench: Bench) async {
        bench.sample(call, seconds: 5)
        bench.offers.accept()
        await bench.until { bench.offers.offer == .started }
        bench.offers.dismiss()
    }

    @Test func theEndOfTheCallOffersToFinishAndTheRecordingGoesOnUntilThen() async throws {
        let bench = try Self.makeBench()
        await Self.recordedCall(bench)
        bench.sample([:], seconds: 10)
        #expect(bench.offers.offer == .finish(Self.slack))
        #expect(bench.store.recording != nil)
    }

    @Test func continuingKeepsTheRecording() async throws {
        let bench = try Self.makeBench()
        await Self.recordedCall(bench)
        bench.sample([:], seconds: 10)
        bench.offers.dismiss()
        #expect(bench.offers.offer == nil)
        #expect(bench.store.recording != nil)
    }

    @Test func comingBackToTheCallTakesTheOfferToFinishAway() async throws {
        let bench = try Self.makeBench()
        await Self.recordedCall(bench)
        bench.sample([:], seconds: 10)
        bench.sample(Self.call, seconds: 5)
        #expect(bench.offers.offer == nil)
        #expect(bench.store.recording != nil)
    }

    /// Звонок в другом приложении — не возвращение в прошлый: вопрос о той записи остаётся.
    @Test func anotherAppsCallLeavesTheOfferToFinishUp() async throws {
        let bench = try Self.makeBench()
        await Self.recordedCall(bench)
        bench.sample([:], seconds: 10)
        let zoom = CallApp.owning(process: "us.zoom.xos")!
        bench.sample([zoom: CallActivity(microphone: true, sound: true)], seconds: 5)
        #expect(bench.offers.offer == .finish(Self.slack))

        bench.offers.accept()
        #expect(bench.store.recording == nil)
        #expect(bench.offers.offer == .record(zoom))
    }

    @Test func aCallThatEndsWhileMacOSAsksForTheMicrophoneIsOfferedToFinish() async throws {
        let bench = try Self.makeBench()
        bench.capture.askDelay = .milliseconds(150)
        bench.sample(Self.call, seconds: 5)
        bench.offers.accept()
        bench.offers.dismiss()
        bench.sample([:], seconds: 10)
        #expect(bench.offers.offer == .record(Self.slack))
        await bench.until { bench.store.recording != nil && bench.offers.offer != .record(Self.slack) }
        #expect(bench.offers.offer == .finish(Self.slack))
    }

    @Test func aRecordingStartedByHandIsAlsoOfferedToFinish() async throws {
        let bench = try Self.makeBench()
        await bench.store.startRecording()
        bench.sample(Self.call, seconds: 5)
        bench.sample([:], seconds: 10)
        #expect(bench.offers.offer == .finish(Self.slack))
    }

    // MARK: - Транскрипт

    @Test func finishingLeadsToTheTranscriptAndOpensIt() async throws {
        let bench = try Self.makeBench()
        await Self.recordedCall(bench)
        bench.sample([:], seconds: 10)
        bench.offers.accept()
        #expect(bench.store.recording == nil)
        let id = try #require(bench.store.meetings.first?.id)

        await bench.until { bench.offers.offer == .transcript(id) }
        #expect(bench.offers.offer == .transcript(id))
        bench.offers.accept()
        #expect(bench.opened == [id])
        #expect(bench.offers.offer == nil)
    }

    @Test func aFailedTranscriptIsSaidToo() async throws {
        let engine = MeetingStoreTests.FakeEngine()
        engine.failures = 1
        let bench = try Self.makeBench(engine: engine)
        await bench.store.startRecording()
        bench.store.stopRecording()
        let id = try #require(bench.store.meetings.first?.id)
        await bench.until { bench.offers.offer != nil }
        #expect(bench.offers.offer == .transcriptFailed(id))
    }

    /// Готовый транскрипт прошлого звонка не лезет в новый, а ждёт его конца.
    @Test func aTranscriptWaitsWhileTheNextCallIsRecorded() async throws {
        let bench = try Self.makeBench()
        await bench.store.startRecording()
        bench.store.stopRecording()
        let first = try #require(bench.store.meetings.first?.id)
        await bench.store.startRecording()
        await bench.until { bench.store.meetings.contains { $0.id == first && $0.state == .ready } }
        #expect(bench.offers.offer == nil)

        bench.store.stopRecording()
        #expect(bench.offers.offer == .transcript(first))
    }

    /// Непрочитанное предложение не пропадает, когда его вытесняет новый звонок.
    @Test func aTranscriptPushedAsideByACallComesBack() async throws {
        let bench = try Self.makeBench()
        await bench.store.startRecording()
        bench.store.stopRecording()
        let id = try #require(bench.store.meetings.first?.id)
        await bench.until { bench.offers.offer == .transcript(id) }

        bench.sample(Self.call, seconds: 5)
        #expect(bench.offers.offer == .record(Self.slack))
        bench.sample([:], seconds: 10)
        #expect(bench.offers.offer == .transcript(id))
    }

    @Test func meetingsFromBeforeAreNotOffered() async throws {
        let bench = try Bench()
        bench.store.start()
        await bench.store.startRecording()
        bench.store.stopRecording()
        await bench.until { bench.store.meetings.first?.state == .ready }
        bench.offers.watchMeetings()
        bench.store.reload()
        #expect(bench.offers.offer == nil)
    }

    @Test func aDeletedMeetingTakesItsOfferAway() async throws {
        let bench = try Self.makeBench()
        await bench.store.startRecording()
        bench.store.stopRecording()
        await bench.until { bench.offers.offer != nil }
        let folder = try #require(bench.store.meetings.first?.folder)
        try FileManager.default.removeItem(at: folder)
        bench.store.reload()
        #expect(bench.offers.offer == nil)
    }

    // MARK: - Сколько висит

    @Test func anUnansweredOfferGoesAwayAndTheOneToFinishStays() async throws {
        let bench = try Self.makeBench { if case .finish = $0 { nil } else { 0.05 } }
        bench.sample(Self.call, seconds: 5)
        await bench.until { bench.offers.offer == nil }
        #expect(bench.offers.offer == nil)

        await bench.store.startRecording()
        bench.sample([:], seconds: 10)
        try await Task.sleep(for: .milliseconds(150))
        #expect(bench.offers.offer == .finish(Self.slack))
    }

    @Test func anOfferUnderThePointerWaits() async throws {
        let bench = try Self.makeBench { _ in 0.05 }
        bench.sample(Self.call, seconds: 5)
        bench.offers.isHeld = true
        try await Task.sleep(for: .milliseconds(150))
        #expect(bench.offers.offer == .record(Self.slack))
        bench.offers.isHeld = false
        await bench.until { bench.offers.offer == nil }
        #expect(bench.offers.offer == nil)
    }

    @Test func switchingOffTakesTheOfferAway() throws {
        let bench = try Self.makeBench()
        bench.sample(Self.call, seconds: 5)
        bench.offers.stop()
        #expect(bench.offers.offer == nil)
    }
}

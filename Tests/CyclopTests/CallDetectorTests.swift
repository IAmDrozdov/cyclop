import Foundation
import Testing
@testable import Cyclop

/// Тесты на `CallDetector` и `CallApp`: что считается звонком, когда он начался и когда кончился.
struct CallDetectorTests {
    private static let slack = CallApp.owning(process: "com.tinyspeck.slackmacgap")!
    private static let chrome = CallApp.owning(process: "com.google.Chrome")!
    private static let talking = CallActivity(microphone: true, sound: true)
    private static let listening = CallActivity(microphone: false, sound: true)
    private static let start = Date(timeIntervalSince1970: 1_790_000_000)

    /// Прогоняет отсчёты раз в секунду и возвращает события с секундой, на которой они пришли.
    private func run(
        _ detector: inout CallDetector, from: Int, to: Int, _ activity: [CallApp: CallActivity]
    ) -> [(Int, CallDetector.Event)] {
        (from...to).compactMap { second in
            detector.take(activity, at: Self.start.addingTimeInterval(Double(second))).map { (second, $0) }
        }
    }

    // MARK: - Чей процесс

    @Test func helperProcessesBelongToTheirApp() {
        #expect(CallApp.owning(process: "com.google.Chrome.helper")?.name == "Google Chrome")
        #expect(CallApp.owning(process: "com.tinyspeck.slackmacgap.helper")?.name == "Slack")
        #expect(CallApp.owning(process: "us.zoom.xos")?.name == "Zoom")
        #expect(CallApp.owning(process: "us.zoom.CptHost")?.name == "Zoom")
        #expect(CallApp.owning(process: "com.apple.WebKit.GPU")?.name == "Safari")
        #expect(CallApp.owning(process: "ru.yandex.desktop.yandex-browser.helper")?.name == "Yandex Browser")
    }

    @Test func dictationSiriPlayersAndCyclopAreNotCallApps() {
        for id in [
            "com.pais.handy", "com.apple.CoreSpeech", "com.apple.assistantd", "com.spotify.client",
            "com.cyclop.app", "com.google.ChromeRemoteDesktop", "org.chromium.chromoting", "",
        ] {
            #expect(CallApp.owning(process: id) == nil, "\(id)")
        }
    }

    // MARK: - Начало

    @Test func microphoneAndSoundTogetherBecomeACallAfterThreeSeconds() {
        var detector = CallDetector()
        let events = run(&detector, from: 0, to: 10, [Self.slack: Self.talking])
        #expect(events.count == 1)
        #expect(events.first?.0 == 3)
        #expect(events.first?.1 == .began(Self.slack))
    }

    @Test func microphoneAloneIsDictationOrAVoiceMessage() {
        var detector = CallDetector()
        #expect(run(&detector, from: 0, to: 60, [Self.chrome: CallActivity(microphone: true)]).isEmpty)
    }

    @Test func soundAloneIsAVideo() {
        var detector = CallDetector()
        #expect(run(&detector, from: 0, to: 60, [Self.chrome: Self.listening]).isEmpty)
    }

    @Test func aGlimpseOfBothIsNotACall() {
        var detector = CallDetector()
        #expect(run(&detector, from: 0, to: 2, [Self.slack: Self.talking]).isEmpty)
        #expect(run(&detector, from: 3, to: 4, [:]).isEmpty)
        // Отсчёт начинается заново, а не продолжается.
        #expect(run(&detector, from: 5, to: 7, [Self.slack: Self.talking]).isEmpty)
        #expect(run(&detector, from: 8, to: 8, [Self.slack: Self.talking]).count == 1)
    }

    @Test func theAppThatStartedTalkingFirstIsTheCall() {
        var detector = CallDetector()
        _ = run(&detector, from: 0, to: 1, [Self.slack: Self.talking])
        let events = run(&detector, from: 2, to: 9, [Self.slack: Self.talking, Self.chrome: Self.talking])
        #expect(events.map(\.1) == [.began(Self.slack)])
    }

    // MARK: - Конец

    private func onCall(_ app: CallApp) -> CallDetector {
        var detector = CallDetector()
        _ = run(&detector, from: 0, to: 3, [app: Self.talking])
        #expect(detector.call == app)
        return detector
    }

    @Test func silenceOnBothSidesEndsTheCall() {
        var detector = onCall(Self.slack)
        let events = run(&detector, from: 4, to: 30, [:])
        #expect(events.count == 1)
        #expect(events.first?.0 == 9)
        #expect(events.first?.1 == .ended(Self.slack))
    }

    @Test func aReconnectIsTheSameCall() {
        var detector = onCall(Self.slack)
        #expect(run(&detector, from: 4, to: 7, [:]).isEmpty)
        #expect(run(&detector, from: 8, to: 60, [Self.slack: Self.talking]).isEmpty)
        #expect(detector.call == Self.slack)
    }

    /// Выключенный микрофон — не конец: владелец слушает, сколько бы это ни длилось.
    @Test func aMutedOwnerInACallAppIsStillOnTheCall() {
        var detector = onCall(Self.slack)
        #expect(run(&detector, from: 4, to: 3600, [Self.slack: Self.listening]).isEmpty)
    }

    /// В браузере после звонка может играть видео, и ждать тишины пришлось бы вечно.
    @Test func aBrowserPlayingOnWithoutTheMicrophoneHasLeftTheCall() {
        var detector = onCall(Self.chrome)
        let events = run(&detector, from: 4, to: 200, [Self.chrome: Self.listening])
        #expect(events.count == 1)
        #expect(events.first?.0 == 63)
        #expect(events.first?.1 == .ended(Self.chrome))
    }

    @Test func aShortMuteInABrowserIsNotTheEnd() {
        var detector = onCall(Self.chrome)
        #expect(run(&detector, from: 4, to: 50, [Self.chrome: Self.listening]).isEmpty)
        #expect(run(&detector, from: 51, to: 52, [Self.chrome: Self.talking]).isEmpty)
        #expect(run(&detector, from: 53, to: 100, [Self.chrome: Self.listening]).isEmpty)
    }

    @Test func theNextCallIsSeenAfterTheFirst() {
        var detector = onCall(Self.slack)
        let events = run(&detector, from: 4, to: 20, [Self.chrome: Self.talking])
        #expect(events.map(\.1) == [.ended(Self.slack), .began(Self.chrome)])
    }
}

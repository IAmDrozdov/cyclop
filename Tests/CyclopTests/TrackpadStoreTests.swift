import Foundation
import Testing
@testable import Cyclop

/// Тесты на `TrackpadStore`: что жест меняет и что показывает. Трекпад, звук,
/// яркость и команды подставные; настоящих громкости и плеера тесты не трогают.
@MainActor
struct TrackpadStoreTests {

    private final class FakeInput: TrackpadInput {
        var answers = true
        private(set) var starts = 0
        private(set) var isRunning = false
        private(set) var setup: EdgeRecognizer.Setup?
        var reportsFrames = false
        var silence: TimeInterval = 0
        var onArrival: (() -> Void)?

        func start(_ setup: EdgeRecognizer.Setup, report: @escaping @Sendable (TrackpadReport) -> Void) -> Bool {
            starts += 1
            isRunning = answers
            self.setup = setup
            return answers
        }
        func stop() { isRunning = false }
        func change(_ setup: EdgeRecognizer.Setup) { self.setup = setup }
    }

    private final class FakeLevel: LevelPort {
        var level: Double?
        private(set) var writes: [Double] = []
        init(_ level: Double?) { self.level = level }
        func read() -> Double? { level }
        func write(_ level: Double) {
            self.level = level
            writes.append(level)
        }
    }

    private final class FakeCommands: TrackpadCommands {
        private(set) var log: [String] = []
        var muted: Bool? = false
        func skipTrack(forward: Bool) -> Bool {
            log.append(forward ? "next" : "previous")
            return true
        }
        func toggleMute() -> Bool? {
            muted = muted.map { !$0 }
            return muted
        }
        func lockScreen() { log.append("lock") }
        func missionControl() { log.append("mission") }
    }

    private final class FakeHaptics: HapticPort {
        private(set) var ticks: [Double] = []
        private(set) var device: UInt64?
        private(set) var closes = 0
        func tick(on device: UInt64, strength: Double) {
            self.device = device
            ticks.append(strength)
        }
        func close() { closes += 1 }
    }

    @MainActor
    private final class Bench {
        let input = FakeInput(), volume = FakeLevel(0.5), brightness = FakeLevel(0.5), commands = FakeCommands()
        let haptics = FakeHaptics()
        var notices: [TrackpadNotice] = []
        var released = 0
        var saved: [TrackpadSettings] = []
        private(set) var store: TrackpadStore!

        init(settings: TrackpadSettings = TrackpadSettings(), answers: Bool = true) {
            input.answers = answers
            store = TrackpadStore(
                settings: settings, input: input, levels: [.volume: volume, .brightness: brightness],
                commands: commands, pointer: nil, haptics: haptics, onChange: { self.saved.append($0) })
            store.onNotice = { notice, holds in
                self.notices.append(notice)
                if !holds { self.released += 1 }
            }
            store.start()
        }

        func send(_ events: EdgeEvent...) {
            store.receive(TrackpadReport(device: 7, events: events, pointer: .zero, frame: nil))
        }
    }

    @Test("Правый край двигает громкость от того, что было")
    func movesVolume() throws {
        let bench = Bench()
        bench.send(.began(.right))
        #expect(bench.notices == [.level(.volume, 0.5)])
        bench.send(.moved(.right, 15))
        #expect(try #require(bench.volume.level) == 0.75)
        #expect(bench.brightness.writes.isEmpty)
        bench.send(.moved(.right, 100))
        #expect(bench.volume.level == 1)
        bench.send(.moved(.right, -200), .ended(.right))
        #expect(bench.volume.level == 0)
        #expect(bench.released == 1)
    }

    @Test("Чувствительность меняет путь пальца")
    func usesSensitivity() {
        var settings = TrackpadSettings()
        settings.sensitivity = 2
        let bench = Bench(settings: settings)
        bench.send(.began(.right), .moved(.right, 15))
        #expect(bench.volume.level == 1)
    }

    @Test("Отклик приходит раз на шаг и не дребезжит на месте")
    func ticksPerStep() {
        let bench = Bench()
        let step = TrackpadStore.fullTravel / TrackpadStore.steps
        bench.send(.began(.right))
        for _ in 0..<40 { bench.send(.moved(.right, step / 10)) }
        #expect(bench.haptics.ticks == [0.5, 0.5, 0.5, 0.5])
        #expect(bench.haptics.device == 7)
        for _ in 0..<20 { bench.send(.moved(.right, 0.2), .moved(.right, -0.2)) }
        #expect(bench.haptics.ticks.count == 4)
        bench.store.change { $0.hapticStrength = 0 }
        bench.send(.moved(.right, step * 3))
        #expect(bench.haptics.ticks.count == 4)
    }

    @Test("Сила отклика выбирается на ощупь: щелчок на каждой десятой, на нуле тишина")
    func picksStrengthByFeel() {
        let bench = Bench()
        for strength in [0.52, 0.58, 0.61, 0.97, 1, 0.04, 0] { bench.store.setHapticStrength(strength) }
        #expect(bench.haptics.ticks == [0.6, 1])
        #expect(bench.store.settings.hapticStrength == 0)
        #expect(bench.saved.map(\.hapticStrength) == [0.6, 1, 0])
    }

    @Test("Актуатор отпускается, когда жесты выключены")
    func letsActuatorGo() {
        let bench = Bench()
        let closes = bench.haptics.closes
        bench.store.change { $0.isEnabled = false }
        #expect(bench.haptics.closes == closes + 1)
    }

    @Test("Нечего регулировать — так и сказано, и ничего не пишется")
    func saysUnavailable() {
        let bench = Bench()
        bench.volume.level = nil
        bench.send(.began(.right), .moved(.right, 20), .ended(.right))
        #expect(bench.notices == [.unavailable(.volume), .unavailable(.volume)])
        #expect(bench.volume.writes.isEmpty)
    }

    @Test("Одно движение по нижнему краю — один трек")
    func skipsOneTrack() {
        let bench = Bench()
        bench.send(.began(.bottom), .moved(.bottom, 12))
        #expect(bench.commands.log.isEmpty)
        bench.send(.moved(.bottom, 12), .moved(.bottom, 40), .ended(.bottom))
        bench.send(.began(.bottom), .moved(.bottom, -25), .ended(.bottom))
        #expect(bench.commands.log == ["next", "previous"])
    }

    @Test("Углы запускают своё действие, пустой угол молчит")
    func runsCorners() {
        let bench = Bench()
        bench.send(.doubleTapped(.topRight), .doubleTapped(.topLeft), .doubleTapped(.bottomLeft))
        #expect(bench.commands.muted == true)
        #expect(bench.commands.log == ["mission"])
        #expect(bench.notices == [.muted(true)])
        bench.store.change { $0.corners[.bottomLeft] = .lockScreen }
        bench.send(.doubleTapped(.bottomLeft))
        #expect(bench.commands.log == ["mission", "lock"])
    }

    @Test("Выключатель останавливает чтение, а смена края его не перезапускает")
    func switchesOff() {
        let bench = Bench()
        #expect(bench.input.isRunning)
        bench.store.change { $0.edges[.top] = EdgeAction.none }
        #expect(bench.input.starts == 1)
        #expect(bench.input.setup?.edges == [.left, .right, .bottom])
        bench.store.change { $0.isEnabled = false }
        #expect(!bench.input.isRunning)
        bench.send(.began(.right), .moved(.right, 20))
        #expect(bench.volume.writes.isEmpty)
        #expect(bench.saved.count == 2)
    }

    @Test("Подключённый трекпад подхватывается сам, если жесты включены")
    func picksUpArrival() {
        let bench = Bench(answers: false)
        #expect(bench.store.isUnavailable)
        bench.input.answers = true
        bench.input.onArrival?()
        #expect(!bench.store.isUnavailable)
        #expect(bench.input.starts == 2)
        bench.store.change { $0.isEnabled = false }
        bench.input.onArrival?()
        #expect(bench.input.starts == 2)
        #expect(!bench.input.isRunning)
    }

    @Test("Трекпад не ответил — настройки это говорят")
    func reportsNoTrackpad() {
        let bench = Bench(answers: false)
        #expect(bench.store.isUnavailable)
        bench.store.change { $0.isEnabled = false }
        #expect(!bench.store.isUnavailable)
    }

    @Test("Настройки переживают файл, а ошибки в нём не ломают остальное")
    func readsConfig() throws {
        var settings = TrackpadSettings()
        settings.edges[.bottom] = EdgeAction.none
        settings.corners[.bottomRight] = .lockScreen
        settings.stripWidth = 11
        settings.hapticStrength = 0.3
        #expect(TrackpadSettings(settings.config) == settings)

        let edited = #"{"edges": {"left": "volume", "top": "teleport"}, "stripWidth": 900, "haptics": true, "hapticStrength": 3}"#
        let read = TrackpadSettings(try JSONDecoder().decode(ConfigStore.Trackpad.self, from: Data(edited.utf8)))
        #expect(read.edges[.left] == .volume)
        #expect(read.edges[.top] == .keyboardLight)
        #expect(read.edges[.right] == .volume)
        #expect(read.stripWidth == 14)
        #expect(read.hapticStrength == 1)
        #expect(read.isEnabled)
    }
}

import AppKit
import Combine

/// What a slide along an edge changes.
enum EdgeAction: String, CaseIterable, Identifiable {
    case none, volume, brightness, keyboardLight, tracks
    var id: String { rawValue }
}

/// What a double tap in a corner does.
enum CornerAction: String, CaseIterable, Identifiable {
    case none, mute, lockScreen, missionControl
    var id: String { rawValue }
}

struct TrackpadSettings: Equatable {
    var isEnabled = true
    var edges: [TrackpadEdge: EdgeAction] = [
        .left: .brightness, .right: .volume, .top: .keyboardLight, .bottom: .tracks,
    ]
    /// The bottom corners start empty: that is where a resting thumb taps by accident.
    var corners: [TrackpadCorner: CornerAction] = [
        .topLeft: .missionControl, .topRight: .mute, .bottomLeft: .none, .bottomRight: .none,
    ]
    /// Width of the strip along an edge, in millimetres.
    var stripWidth = 8.0
    var sensitivity = 1.0
    /// 0 is no ticks at all, 1 the strongest macOS plays.
    var hapticStrength = 0.5

    static let stripRange: ClosedRange<Double> = 4...14
    static let sensitivityRange: ClosedRange<Double> = 0.5...2
    static let hapticRange: ClosedRange<Double> = 0...1

    /// Millimetres of travel from nothing to full, and from one tick to the next.
    var fullTravel: Double { TrackpadStore.fullTravel / sensitivity }
    var stepTravel: Double { fullTravel / TrackpadStore.steps }

    var setup: EdgeRecognizer.Setup {
        .init(
            stripWidth: stripWidth,
            edges: Set(edges.filter { $0.value != .none }.keys),
            corners: Set(corners.filter { $0.value != .none }.keys))
    }
}

extension TrackpadSettings {
    /// The file is edited by hand: an unknown name keeps the default, a number out of range is clamped.
    init(_ config: ConfigStore.Trackpad) {
        self.init()
        isEnabled = config.enabled
        for edge in TrackpadEdge.allCases {
            if let action = config.edges[edge.rawValue].flatMap(EdgeAction.init) { edges[edge] = action }
        }
        for corner in TrackpadCorner.allCases {
            if let action = config.corners[corner.rawValue].flatMap(CornerAction.init) { corners[corner] = action }
        }
        stripWidth = min(max(config.stripWidth, Self.stripRange.lowerBound), Self.stripRange.upperBound)
        sensitivity = min(max(config.sensitivity, Self.sensitivityRange.lowerBound), Self.sensitivityRange.upperBound)
        hapticStrength = min(max(config.hapticStrength, Self.hapticRange.lowerBound), Self.hapticRange.upperBound)
    }

    var config: ConfigStore.Trackpad {
        var config = ConfigStore.Trackpad()
        config.enabled = isEnabled
        config.edges = Dictionary(uniqueKeysWithValues: edges.map { ($0.key.rawValue, $0.value.rawValue) })
        config.corners = Dictionary(uniqueKeysWithValues: corners.map { ($0.key.rawValue, $0.value.rawValue) })
        config.stripWidth = stripWidth
        config.sensitivity = sensitivity
        config.hapticStrength = hapticStrength
        return config
    }
}

/// What the indicator under the notch shows.
enum TrackpadNotice: Equatable {
    case level(EdgeAction, Double)
    /// The output has no volume of its own, no display can be dimmed, and the like.
    case unavailable(EdgeAction)
    case track(forward: Bool)
    case muted(Bool)
}

/// Turns the trackpad's edges into sliders and its corners into buttons. The tab's background work:
/// it goes on with the panel collapsed and ends when the tab is hidden or its own switch is off.
@MainActor
final class TrackpadStore: ObservableObject {
    @Published private(set) var settings: TrackpadSettings
    /// On, and no trackpad answered.
    @Published private(set) var isUnavailable = false

    /// `holds` is true while the finger is still on the edge.
    var onNotice: ((_ notice: TrackpadNotice, _ holds: Bool) -> Void)?

    /// Fingers for the picture in the tab, published apart so that only the picture redraws.
    let preview = TrackpadPreview()

    /// Millimetres of travel from nothing to full at sensitivity 1.
    nonisolated static let fullTravel = 60.0
    /// Millimetres along the edge that skip a track. One slide skips one.
    static let trackTravel = 20.0
    /// Haptic steps between nothing and full, as many as the brightness keys have.
    nonisolated static let steps = 16.0

    private let input: TrackpadInput
    private let levels: [EdgeAction: LevelPort]
    private let commands: TrackpadCommands
    private let pointer: PointerHold?
    private let haptics: HapticPort
    private let onChange: (TrackpadSettings) -> Void

    private enum Slide {
        case level(EdgeAction, LevelPort, value: Double, tickedStep: Double)
        case tracks(travel: Double, done: Bool)
        /// Nothing to change; the finger still owns the edge until it lifts.
        case idle
    }

    private var slide: Slide?
    private var lastNotice: TrackpadNotice?
    /// The trackpad last touched, which is the one to tick.
    private var device: UInt64 = 0
    private var started = false
    private var wakeObserver: NSObjectProtocol?
    private var watchdog: Timer?

    init(
        settings: TrackpadSettings = TrackpadSettings(),
        input: TrackpadInput = TrackpadReader(),
        levels: [EdgeAction: LevelPort] = [
            .volume: VolumeLevel(), .brightness: DisplayLevel(), .keyboardLight: KeyboardLightLevel(),
        ],
        commands: TrackpadCommands = SystemCommands(),
        pointer: PointerHold? = PointerHold(),
        haptics: HapticPort = TrackpadHaptics(),
        onChange: @escaping (TrackpadSettings) -> Void = { _ in }
    ) {
        self.settings = settings
        self.input = input
        self.levels = levels
        self.commands = commands
        self.pointer = pointer
        self.haptics = haptics
        self.onChange = onChange
    }

    // MARK: - Running

    func start() {
        guard !started else { return }
        started = true
        // macOS can replace the trackpad's device across a sleep, and the old one stays silent.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restart() }
        }
        input.onArrival = { [weak self] in self?.restart() }
        restart()
    }

    func stop() {
        started = false
        input.onArrival = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        restart()
    }

    private func restart() {
        endSlide()
        haptics.close()
        guard started, settings.isEnabled else {
            input.stop()
            isUnavailable = false
            preview.clear()
            return
        }
        isUnavailable = !input.start(settings.setup) { [weak self] report in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(report) } }
        }
    }

    func change(_ edit: (inout TrackpadSettings) -> Void) {
        var changed = settings
        edit(&changed)
        guard changed != settings else { return }
        let switched = changed.isEnabled != settings.isEnabled
        settings = changed
        onChange(changed)
        if switched { restart() } else { input.change(changed.setup) }
    }

    /// In tenths, with a tick at each new one, so that the strength is picked by feel.
    func setHapticStrength(_ strength: Double) {
        let before = settings.hapticStrength
        change { $0.hapticStrength = (strength * 10).rounded() / 10 }
        if settings.hapticStrength != before { feel() }
    }

    /// The picture in the tab draws the fingers only while it is on screen.
    func showFingers(_ shown: Bool) {
        input.reportsFrames = shown
        if !shown { preview.clear() }
    }

    // MARK: - Gestures

    func receive(_ report: TrackpadReport) {
        // A report may still be on its way when the switch goes off.
        guard started, settings.isEnabled else { return }
        device = report.device
        if let frame = report.frame { preview.show(frame) }
        for event in report.events {
            switch event {
            case .began(let edge): begin(edge, pointerAt: report.pointer)
            case .moved(_, let distance): move(distance)
            case .ended: endSlide()
            case .doubleTapped(let corner): run(settings.corners[corner] ?? .none)
            }
        }
    }

    private func begin(_ edge: TrackpadEdge, pointerAt point: CGPoint) {
        endSlide()
        let action = settings.edges[edge] ?? .none
        guard action != .none else { return }
        pointer?.begin(at: point)
        preview.slide(edge)
        startWatchdog()
        if action == .tracks {
            slide = .tracks(travel: 0, done: false)
        } else if let port = levels[action], let value = port.read() {
            let level = min(max(value, 0), 1)
            slide = .level(action, port, value: level, tickedStep: (level * Self.steps).rounded())
            notify(.level(action, level), holds: true)
        } else {
            slide = .idle
            notify(.unavailable(action), holds: true)
        }
    }

    private func move(_ distance: Double) {
        guard let slide else { return }
        pointer?.keep()
        switch slide {
        case .level(let action, let port, let value, var tickedStep):
            let level = min(max(value + distance / settings.fullTravel, 0), 1)
            // Three quarters of a step past the last tick, so a finger resting between two does not rattle.
            if abs(level * Self.steps - tickedStep) >= 0.75 {
                tickedStep = (level * Self.steps).rounded()
                feel()
            }
            self.slide = .level(action, port, value: level, tickedStep: tickedStep)
            guard level != value else { return }
            port.write(level)
            notify(.level(action, level), holds: true)
        case .tracks(let travel, let done):
            let travel = travel + distance
            guard !done, abs(travel) >= Self.trackTravel else {
                self.slide = .tracks(travel: travel, done: done)
                return
            }
            self.slide = .tracks(travel: travel, done: true)
            let forward = travel > 0
            if commands.skipTrack(forward: forward) {
                feel()
                notify(.track(forward: forward), holds: true)
            } else {
                notify(.unavailable(.tracks), holds: true)
            }
        case .idle:
            break
        }
    }

    private func endSlide() {
        watchdog?.invalidate()
        watchdog = nil
        pointer?.end()
        guard slide != nil else { return }
        slide = nil
        preview.slide(nil)
        if let lastNotice { onNotice?(lastNotice, false) }
        lastNotice = nil
    }

    private func run(_ action: CornerAction) {
        switch action {
        case .none:
            return
        case .mute:
            if let muted = commands.toggleMute() {
                onNotice?(.muted(muted), false)
            } else {
                onNotice?(.unavailable(.volume), false)
            }
        case .lockScreen:
            commands.lockScreen()
        case .missionControl:
            commands.missionControl()
        }
        feel()
    }

    private func notify(_ notice: TrackpadNotice, holds: Bool) {
        lastNotice = notice
        onNotice?(notice, holds)
    }

    private func feel() {
        if settings.hapticStrength > 0 { haptics.tick(on: device, strength: settings.hapticStrength) }
    }

    /// A trackpad that went away mid-slide never says the finger lifted, and the pointer would stay held.
    private func startWatchdog() {
        watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.input.silence > 1.5 else { return }
                self.endSlide()
            }
        }
    }
}

/// The fingers as the picture in the tab draws them.
@MainActor
final class TrackpadPreview: ObservableObject {
    /// Shares of the trackpad's width and height, from the top-left corner.
    @Published private(set) var fingers: [CGPoint] = []
    @Published private(set) var sliding: TrackpadEdge?
    /// The trackpad last touched, in millimetres, for a picture to scale. A MacBook's until then.
    @Published private(set) var surface = CGSize(width: 124.8, height: 76.8)

    func show(_ frame: TrackpadFrame) {
        let touched = CGSize(width: frame.width, height: frame.height)
        if surface != touched { surface = touched }
        fingers = frame.touches.map { CGPoint(x: $0.x / frame.width, y: 1 - $0.y / frame.height) }
    }

    func slide(_ edge: TrackpadEdge?) {
        if sliding != edge { sliding = edge }
    }

    func clear() {
        fingers = []
        sliding = nil
    }
}

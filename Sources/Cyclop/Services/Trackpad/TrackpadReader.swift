import AppKit
import IOKit
import os

/// What the reader hands to the main thread.
struct TrackpadReport: Sendable {
    /// Which trackpad, as MultitouchSupport numbers them; 0 when it does not say.
    var device: UInt64
    var events: [EdgeEvent]
    /// Where the pointer was when the finger landed: a slide puts it back there.
    var pointer: CGPoint
    /// Every finger, only while the tab draws them.
    var frame: TrackpadFrame?
}

/// The store's way to the fingers, and the seam its tests use.
@MainActor
protocol TrackpadInput: AnyObject {
    /// False when no trackpad can be read.
    func start(_ setup: EdgeRecognizer.Setup, report: @escaping @Sendable (TrackpadReport) -> Void) -> Bool
    func stop()
    func change(_ setup: EdgeRecognizer.Setup)
    var reportsFrames: Bool { get set }
    /// Seconds since the trackpad with a slide on it last said anything.
    var silence: TimeInterval { get }
    /// Another trackpad was connected, or the same one came back.
    var onArrival: (() -> Void)? { get set }
}

/// Reads fingers through the private MultitouchSupport framework, which asks for no permission.
/// Recognition runs on the framework's thread, so ordinary pointing never wakes the main one.
@MainActor
final class TrackpadReader: TrackpadInput {
    private typealias Device = UnsafeMutableRawPointer
    private typealias Callback = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32

    private struct Framework {
        let list: @convention(c) () -> Unmanaged<CFArray>?
        let register: @convention(c) (Device, Callback) -> Void
        let unregister: @convention(c) (Device, Callback) -> Void
        let start: @convention(c) (Device, Int32) -> Int32
        let stop: @convention(c) (Device) -> Int32
        let sensors: @convention(c) (Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32
        let surface: @convention(c) (Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32
        /// Only the haptics need it, so reading goes on without it.
        let identify: (@convention(c) (Device, UnsafeMutablePointer<UInt64>) -> Int32)?

        init?() {
            let library = PrivateLibrary("MultitouchSupport")
            guard let list = library.symbol("MTDeviceCreateList", as: (@convention(c) () -> Unmanaged<CFArray>?).self),
                  let register = library.symbol("MTRegisterContactFrameCallback", as: (@convention(c) (Device, Callback) -> Void).self),
                  let unregister = library.symbol("MTUnregisterContactFrameCallback", as: (@convention(c) (Device, Callback) -> Void).self),
                  let start = library.symbol("MTDeviceStart", as: (@convention(c) (Device, Int32) -> Int32).self),
                  let stop = library.symbol("MTDeviceStop", as: (@convention(c) (Device) -> Int32).self),
                  let sensors = library.symbol(
                    "MTDeviceGetSensorDimensions",
                    as: (@convention(c) (Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32).self),
                  let surface = library.symbol(
                    "MTDeviceGetSensorSurfaceDimensions",
                    as: (@convention(c) (Device, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32).self)
            else { return nil }
            self.list = list
            self.register = register
            self.unregister = unregister
            self.start = start
            self.stop = stop
            self.sensors = sensors
            self.surface = surface
            identify = library.symbol(
                "MTDeviceGetDeviceID", as: (@convention(c) (Device, UnsafeMutablePointer<UInt64>) -> Int32).self)
        }
    }

    private lazy var framework = Framework()
    private var running: [Device] = []
    /// The devices belong to this array. The one before it is let go only at the next start, when
    /// no callback can still be holding a device of it.
    private var devices: CFArray?
    private var retired: CFArray?

    var onArrival: (() -> Void)?
    private var arrivals: IONotificationPortRef?
    private var arrivalIterator: io_iterator_t = 0

    init() {
        arrivals = IONotificationPortCreate(kIOMainPortDefault)
        IONotificationPortSetDispatchQueue(arrivals, .main)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        IOServiceAddMatchingNotification(
            arrivals, kIOFirstMatchNotification, IOServiceMatching("AppleMultitouchDevice"),
            { refcon, iterator in
                TrackpadReader.drain(iterator)
                guard let refcon else { return }
                let reader = Unmanaged<TrackpadReader>.fromOpaque(refcon).takeUnretainedValue()
                MainActor.assumeIsolated { reader.onArrival?() }
            }, refcon, &arrivalIterator)
        // Those already connected; emptying the iterator is also what arms the notification.
        Self.drain(arrivalIterator)
    }

    isolated deinit {
        if arrivalIterator != 0 { IOObjectRelease(arrivalIterator) }
        if let arrivals { IONotificationPortDestroy(arrivals) }
    }

    private nonisolated static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
    }

    func start(_ setup: EdgeRecognizer.Setup, report: @escaping @Sendable (TrackpadReport) -> Void) -> Bool {
        stop()
        guard let framework, let list = framework.list()?.takeRetainedValue() else { return false }
        retired = devices
        devices = list
        var pads: [UInt: FingerFrames.Pad] = [:]
        var found: [Device] = []
        for index in 0..<CFArrayGetCount(list) {
            guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
            let device = UnsafeMutableRawPointer(mutating: raw)
            var rows: Int32 = 0, columns: Int32 = 0, width: Int32 = 0, height: Int32 = 0
            _ = framework.sensors(device, &rows, &columns)
            _ = framework.surface(device, &width, &height)
            // Hundredths of a millimetre. A Magic Mouse and a Touch Bar are in the list too, and neither is this big.
            guard rows >= 10, width >= 8000, height >= 5000 else { continue }
            var id: UInt64 = 0
            _ = framework.identify?(device, &id)
            pads[UInt(bitPattern: device)] = .init(
                id: id, recognizer: EdgeRecognizer(setup: setup), width: Double(width) / 100, height: Double(height) / 100)
            found.append(device)
        }
        FingerFrames.shared.open(pads, report: report)
        for device in found {
            framework.register(device, trackpadContacts)
            if framework.start(device, 0) == 0 {
                running.append(device)
            } else {
                framework.unregister(device, trackpadContacts)
            }
        }
        if running.isEmpty { FingerFrames.shared.close() }
        return !running.isEmpty
    }

    func stop() {
        FingerFrames.shared.close()
        guard let framework else { return }
        for device in running {
            framework.unregister(device, trackpadContacts)
            _ = framework.stop(device)
        }
        running = []
    }

    func change(_ setup: EdgeRecognizer.Setup) { FingerFrames.shared.change(setup) }

    var reportsFrames: Bool {
        get { FingerFrames.shared.reportsFrames }
        set { FingerFrames.shared.reportsFrames = newValue }
    }

    var silence: TimeInterval { FingerFrames.shared.silence }
}

/// The callback carries no context, so what it needs lives here, behind a lock.
private final class FingerFrames: Sendable {
    static let shared = FingerFrames()

    struct Pad {
        let id: UInt64
        var recognizer: EdgeRecognizer
        let width: Double
        let height: Double
        var pointer = CGPoint.zero
        var lastFrame: TimeInterval = 0
    }

    private struct State {
        var pads: [UInt: Pad] = [:]
        var report: (@Sendable (TrackpadReport) -> Void)?
        var reportsFrames = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func open(_ pads: [UInt: Pad], report: @escaping @Sendable (TrackpadReport) -> Void) {
        state.withLock {
            $0.pads = pads
            $0.report = report
        }
    }

    func close() {
        state.withLock {
            $0.pads = [:]
            $0.report = nil
        }
    }

    func change(_ setup: EdgeRecognizer.Setup) {
        state.withLock { state in
            for key in state.pads.keys { state.pads[key]?.recognizer.setup = setup }
        }
    }

    var reportsFrames: Bool {
        get { state.withLock { $0.reportsFrames } }
        set { state.withLock { $0.reportsFrames = newValue } }
    }

    var silence: TimeInterval {
        let last = state.withLock { $0.pads.values.filter(\.recognizer.isSliding).map(\.lastFrame).max() }
        return ProcessInfo.processInfo.systemUptime - (last ?? 0)
    }

    /// On the framework's thread, up to 125 times a second while a finger is down.
    func receive(device: UInt, contacts: UnsafeMutableRawPointer?, count: Int32, time: Double) {
        let (report, message) = state.withLockUnchecked { state -> ((@Sendable (TrackpadReport) -> Void)?, TrackpadReport?) in
            guard var pad = state.pads[device] else { return (nil, nil) }
            pad.lastFrame = ProcessInfo.processInfo.systemUptime
            let frame = TrackpadFrame(
                touches: Self.touches(contacts, count: count, width: pad.width, height: pad.height),
                time: time, width: pad.width, height: pad.height)
            let watched = pad.recognizer.isWatching
            let events = pad.recognizer.handle(frame, isBlocked: Self.isBlocked)
            if !watched, pad.recognizer.isWatching { pad.pointer = CGEvent(source: nil)?.location ?? .zero }
            state.pads[device] = pad
            guard !events.isEmpty || state.reportsFrames else { return (nil, nil) }
            return (state.report, TrackpadReport(
                device: pad.id, events: events, pointer: pad.pointer, frame: state.reportsFrames ? frame : nil))
        }
        if let report, let message { report(message) }
    }

    /// A pressed button means a click or a drag. Right after a key the hand is still typing.
    private static func isBlocked(landing: Bool) -> Bool {
        if CGEventSource.buttonState(.combinedSessionState, button: .left) { return true }
        guard landing else { return false }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 0.4
    }

    /// Offsets inside the framework's 96-byte contact record, which has no public header.
    private enum Contact {
        static let stride = 96
        static let id = 16
        static let state = 20
        static let x = 32
        static let y = 36
        static let major = 60
        static let minor = 64
        /// 3 is a finger coming down, 4 a finger on the glass; the rest hover or leave.
        static let down: ClosedRange<Int32> = 3...4
    }

    private static func touches(
        _ contacts: UnsafeMutableRawPointer?, count: Int32, width: Double, height: Double
    ) -> [TrackpadTouch] {
        guard let contacts, (1...32).contains(count) else { return [] }
        return (0..<Int(count)).compactMap { index in
            let contact = contacts + index * Contact.stride
            guard Contact.down.contains(contact.load(fromByteOffset: Contact.state, as: Int32.self)) else { return nil }
            let number = { (offset: Int) in Double(contact.load(fromByteOffset: offset, as: Float.self)) }
            let x = number(Contact.x), y = number(Contact.y), major = number(Contact.major), minor = number(Contact.minor)
            guard x.isFinite, y.isFinite else { return nil }
            return TrackpadTouch(
                id: contact.load(fromByteOffset: Contact.id, as: Int32.self), x: x * width, y: y * height,
                major: major.isFinite ? major : 0, minor: minor.isFinite ? minor : 0)
        }
    }
}

private func trackpadContacts(
    device: UnsafeMutableRawPointer, contacts: UnsafeMutableRawPointer?, count: Int32, time: Double, frame: Int32
) -> Int32 {
    FingerFrames.shared.receive(device: UInt(bitPattern: device), contacts: contacts, count: count, time: time)
    return 0
}

import AppKit

/// The tick the finger feels, at a chosen strength.
@MainActor
protocol HapticPort: AnyObject {
    /// `strength` is above 0 and up to 1; `device` is the trackpad under the finger, 0 when unknown.
    func tick(on device: UInt64, strength: Double)
    /// Lets the trackpad go; the next tick takes it again.
    func close()
}

/// Plays the tick on the trackpad's own actuator, through the private MultitouchSupport: the public
/// API has one strength. The calls take milliseconds, so they stay off the main thread.
@MainActor
final class TrackpadHaptics: HapticPort {
    private let queue = DispatchQueue(label: "Cyclop.haptics", qos: .userInteractive)
    private let actuator = Actuator()

    func tick(on device: UInt64, strength: Double) {
        queue.async { [actuator] in
            guard !actuator.play(on: device, strength: strength) else { return }
            DispatchQueue.main.async {
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
        }
    }

    func close() {
        queue.async { [actuator] in actuator.close() }
    }
}

/// Unchecked: everything in it is used only on the queue above.
private final class Actuator: @unchecked Sendable {
    private struct Framework {
        let create: @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
        let open: @convention(c) (CFTypeRef) -> Int32
        let close: @convention(c) (CFTypeRef) -> Int32
        let actuate: @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32

        init?() {
            let library = PrivateLibrary("MultitouchSupport")
            guard let create = library.symbol(
                    "MTActuatorCreateFromDeviceID", as: (@convention(c) (UInt64) -> Unmanaged<CFTypeRef>?).self),
                  let open = library.symbol("MTActuatorOpen", as: (@convention(c) (CFTypeRef) -> Int32).self),
                  let close = library.symbol("MTActuatorClose", as: (@convention(c) (CFTypeRef) -> Int32).self),
                  let actuate = library.symbol(
                    "MTActuatorActuate", as: (@convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32).self)
            else { return nil }
            self.create = create
            self.open = open
            self.close = close
            self.actuate = actuate
        }
    }

    /// The strongest of the short ticks built into the trackpad.
    private static let waveform: Int32 = 6
    /// Shares of that tick's own amplitude. macOS itself plays nothing weaker or stronger than these ends.
    private static let amplitude: ClosedRange<Double> = 0.3...1.46

    private lazy var framework = Framework()
    private var opened: (device: UInt64, actuator: CFTypeRef)?

    /// False when this trackpad has no actuator to play on.
    func play(on device: UInt64, strength: Double) -> Bool {
        guard let framework, device != 0 else { return false }
        let range = Self.amplitude
        let share = Float(range.lowerBound + strength * (range.upperBound - range.lowerBound))
        let wasOpen = opened?.device == device
        if !wasOpen, !open(device) { return false }
        if let opened, framework.actuate(opened.actuator, Self.waveform, 0, share, 0) == 0 { return true }
        // macOS can replace the device under an open actuator: one more try on a new one.
        guard wasOpen, open(device), let opened else { return false }
        return framework.actuate(opened.actuator, Self.waveform, 0, share, 0) == 0
    }

    private func open(_ device: UInt64) -> Bool {
        close()
        guard let framework, let actuator = framework.create(device)?.takeRetainedValue(),
              framework.open(actuator) == 0 else { return false }
        opened = (device, actuator)
        return true
    }

    func close() {
        guard let framework, let opened else { return }
        _ = framework.close(opened.actuator)
        self.opened = nil
    }
}

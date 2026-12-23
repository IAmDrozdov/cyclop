import AppKit
import AudioToolbox
import CoreAudio
import os

/// Something an edge slides between nothing and full.
@MainActor
protocol LevelPort: AnyObject {
    /// The level now, 0 to 1; nil when there is nothing to control. Read once, as a slide begins.
    func read() -> Double?
    func write(_ level: Double)
}

/// What an edge or a corner does in one go.
@MainActor
protocol TrackpadCommands: AnyObject {
    /// False when the system has no such call any more.
    func skipTrack(forward: Bool) -> Bool
    /// The new state; nil when the output cannot be muted.
    func toggleMute() -> Bool?
    func lockScreen()
    func missionControl()
}

/// A private framework opened at run time, so that a macOS without it loses one action and not the app.
struct PrivateLibrary {
    private let handle: UnsafeMutableRawPointer?

    init(_ name: String) {
        handle = dlopen("/System/Library/PrivateFrameworks/\(name).framework/\(name)", RTLD_NOW)
    }

    func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let handle, let address = dlsym(handle, name) else {
            NSLog("Cyclop: \(name) is not in this macOS")
            return nil
        }
        return unsafeBitCast(address, to: type)
    }
}

/// Runs writes one at a time off the main thread and drops those a newer one has overtaken: a
/// slide makes over a hundred a second, and a Bluetooth output takes its time over each.
private final class LatestWrite: Sendable {
    private let queue: DispatchQueue
    private let pending = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil)

    init(_ label: String) { queue = DispatchQueue(label: label, qos: .userInteractive) }

    func callAsFunction(_ write: @escaping @Sendable () -> Void) {
        let isIdle = pending.withLock { pending in
            defer { pending = write }
            return pending == nil
        }
        guard isIdle else { return }
        queue.async { [pending] in
            let write = pending.withLock { pending in
                defer { pending = nil }
                return pending
            }
            write?()
        }
    }
}

// MARK: - Volume

/// The default output, through CoreAudio.
enum AudioOutput {
    static func device() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    /// The volume of the whole device, also when it only has one per channel.
    static func volume(of device: AudioObjectID) -> Double? {
        guard isSettable(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, on: device) else { return nil }
        return get(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, of: device, as: Float32(0)).map(Double.init)
    }

    static func setVolume(_ level: Double, of device: AudioObjectID) {
        set(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, of: device, to: Float32(level))
    }

    static func isMuted(_ device: AudioObjectID) -> Bool? {
        guard isSettable(kAudioDevicePropertyMute, on: device) else { return nil }
        return get(kAudioDevicePropertyMute, of: device, as: UInt32(0)).map { $0 != 0 }
    }

    static func setMuted(_ muted: Bool, _ device: AudioObjectID) {
        set(kAudioDevicePropertyMute, of: device, to: UInt32(muted ? 1 : 0))
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    private static func isSettable(_ selector: AudioObjectPropertySelector, on device: AudioObjectID) -> Bool {
        var address = address(selector)
        var settable: DarwinBoolean = false
        return AudioObjectHasProperty(device, &address)
            && AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    private static func get<Value: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, of device: AudioObjectID, as zero: Value) -> Value? {
        var address = address(selector)
        var value = zero
        var size = UInt32(MemoryLayout<Value>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func set<Value: BitwiseCopyable>(_ selector: AudioObjectPropertySelector, of device: AudioObjectID, to value: Value) {
        var address = address(selector)
        var value = value
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Value>.size), &value)
    }
}

@MainActor
final class VolumeLevel: LevelPort {
    private let write = LatestWrite("Cyclop.volume")
    private var device: AudioObjectID?

    /// Muted reads as nothing, so a slide up starts from silence and not from the level before it.
    func read() -> Double? {
        device = AudioOutput.device()
        guard let device, let level = AudioOutput.volume(of: device) else { return nil }
        return AudioOutput.isMuted(device) == true ? 0 : level
    }

    func write(_ level: Double) {
        guard let device else { return }
        write {
            AudioOutput.setVolume(level, of: device)
            if level > 0, AudioOutput.isMuted(device) == true { AudioOutput.setMuted(false, device) }
        }
    }
}

// MARK: - Display brightness

/// The display under the pointer when macOS can dim it, otherwise the built-in one.
@MainActor
final class DisplayLevel: LevelPort {
    private typealias Can = @convention(c) (CGDirectDisplayID) -> Bool
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @Sendable @convention(c) (CGDirectDisplayID, Float) -> Int32

    private let write = LatestWrite("Cyclop.brightness")
    private lazy var library = PrivateLibrary("DisplayServices")
    private lazy var can = library.symbol("DisplayServicesCanChangeBrightness", as: Can.self)
    private lazy var get = library.symbol("DisplayServicesGetBrightness", as: Get.self)
    private lazy var set = library.symbol("DisplayServicesSetBrightness", as: Set.self)
    private var display: CGDirectDisplayID?

    func read() -> Double? {
        guard let can, let get else { return nil }
        let pointer = NSEvent.mouseLocation
        let screens = NSScreen.screens
        let candidates = screens.filter { NSMouseInRect(pointer, $0.frame, false) }.compactMap(\.displayID)
            + screens.compactMap(\.displayID).filter { CGDisplayIsBuiltin($0) != 0 }
        display = candidates.first(where: can)
        guard let display else { return nil }
        var level: Float = 0
        return get(display, &level) == 0 ? Double(level) : nil
    }

    func write(_ level: Double) {
        guard let display, let set else { return }
        write { _ = set(display, Float(level)) }
    }
}

// MARK: - Keyboard backlight

@MainActor
final class KeyboardLightLevel: LevelPort {
    private typealias Get = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias Set = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool

    /// The private client. Unchecked: after `init` it is only called, and its writes come from one queue.
    private struct Client: @unchecked Sendable {
        let object: NSObject
        let keyboard: UInt64
        let get: Get
        let set: Set
        static let getter = NSSelectorFromString("brightnessForKeyboard:")
        static let setter = NSSelectorFromString("setBrightness:forKeyboard:")

        init?() {
            let keyboards = NSSelectorFromString("copyKeyboardBacklightIDs")
            guard Bundle(path: "/System/Library/PrivateFrameworks/CoreBrightness.framework")?.load() == true,
                  let type = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type,
                  // The signatures are read back before the calls: a changed one would crash.
                  Self.encoding(type, keyboards) == "@16@0:8",
                  Self.encoding(type, Self.getter) == "f24@0:8Q16",
                  Self.encoding(type, Self.setter) == "B28@0:8f16Q20" else { return nil }
            let object = type.init()
            guard let ids = object.perform(keyboards)?.takeRetainedValue() as? [NSNumber], let id = ids.first else { return nil }
            self.object = object
            keyboard = id.uint64Value
            get = unsafeBitCast(object.method(for: Self.getter), to: Get.self)
            set = unsafeBitCast(object.method(for: Self.setter), to: Set.self)
        }

        private static func encoding(_ type: AnyClass, _ selector: Selector) -> String? {
            class_getInstanceMethod(type, selector).flatMap(method_getTypeEncoding).map { String(cString: $0) }
        }
    }

    private let write = LatestWrite("Cyclop.keyboard-light")
    private lazy var client = Client()

    func read() -> Double? {
        client.map { Double($0.get($0.object, Client.getter, $0.keyboard)) }
    }

    func write(_ level: Double) {
        guard let client else { return }
        write { _ = client.set(client.object, Client.setter, Float(level), client.keyboard) }
    }
}

// MARK: - Commands

@MainActor
final class SystemCommands: TrackpadCommands {
    private lazy var sendMedia = PrivateLibrary("MediaRemote")
        .symbol("MRMediaRemoteSendCommand", as: (@convention(c) (Int32, AnyObject?) -> Bool).self)
    private lazy var lock = PrivateLibrary("login")
        .symbol("SACLockScreenImmediate", as: (@convention(c) () -> Int32).self)

    /// To whichever app is Now Playing, as the media keys do.
    func skipTrack(forward: Bool) -> Bool {
        sendMedia?(forward ? 4 : 5, nil) ?? false
    }

    func toggleMute() -> Bool? {
        guard let device = AudioOutput.device(), let muted = AudioOutput.isMuted(device) else { return nil }
        AudioOutput.setMuted(!muted, device)
        return !muted
    }

    func lockScreen() { _ = lock?() }

    func missionControl() {
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"), configuration: .init())
    }
}

/// Keeps the pointer where it was while a finger slides along an edge. Needs no permission.
@MainActor
final class PointerHold {
    private var point: CGPoint?

    func begin(at point: CGPoint) {
        self.point = point
        CGAssociateMouseAndMouseCursorPosition(0)
        CGWarpMouseCursorPosition(point)
    }

    /// Again on every step: a background app is not promised that the first call holds.
    func keep() {
        if let point { CGWarpMouseCursorPosition(point) }
    }

    func end() {
        guard let point else { return }
        CGWarpMouseCursorPosition(point)
        CGAssociateMouseAndMouseCursorPosition(1)
        self.point = nil
    }
}

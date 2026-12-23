import CoreAudio
import Foundation

/// Who holds the microphone and who plays sound; a fake stands in for it in tests.
protocol CallActivityReading: Sendable {
    func activity() async -> [CallApp: CallActivity]
}

/// Core Audio's own list of processes that use sound. It needs no permission and carries no audio:
/// a bundle id and two flags for each. Asked rather than listened to: the change events of these
/// flags do not come for every process.
actor CallActivityReader: CallActivityReading {
    /// Nil for a process that is no call app, so that its id is read once.
    private var apps: [AudioObjectID: CallApp?] = [:]

    func activity() async -> [CallApp: CallActivity] {
        let processes = Self.processes()
        apps = apps.filter { processes.contains($0.key) }
        var out: [CallApp: CallActivity] = [:]
        for process in processes {
            if apps[process] == nil {
                // Written with updateValue: assigning a nil through the subscript would drop the key.
                apps.updateValue(Self.bundleID(of: process).flatMap(CallApp.owning(process:)), forKey: process)
            }
            guard case .some(.some(let app)) = apps[process] else { continue }
            var activity = out[app] ?? CallActivity()
            if Self.flag(kAudioProcessPropertyIsRunningInput, of: process) { activity.microphone = true }
            if Self.flag(kAudioProcessPropertyIsRunningOutput, of: process) { activity.sound = true }
            out[app] = activity
        }
        return out
    }

    // MARK: - Core Audio

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func processes() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func bundleID(of process: AudioObjectID) -> String? {
        var address = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(process, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let id = value?.takeRetainedValue() as String?, !id.isEmpty else { return nil }
        return id
    }

    private static func flag(_ selector: AudioObjectPropertySelector, of process: AudioObjectID) -> Bool {
        var address = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr && value != 0
    }
}

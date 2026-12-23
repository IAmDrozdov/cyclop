import Foundation

/// An app a call goes on in, told by the bundle id of the process that holds the sound.
struct CallApp: Hashable, Sendable {
    /// The app's own bundle id, for its icon.
    let bundleID: String
    let name: String
    /// A browser also plays things that are not the call.
    var isBrowser = false

    /// Helper processes carry the app's id with a suffix; Safari and FaceTime hand their sound to a system process.
    private static let known: [(prefix: String, app: CallApp)] = [
        ("com.google.chrome", CallApp(bundleID: "com.google.Chrome", name: "Google Chrome", isBrowser: true)),
        ("com.apple.webkit.gpu", CallApp(bundleID: "com.apple.Safari", name: "Safari", isBrowser: true)),
        ("com.apple.safari", CallApp(bundleID: "com.apple.Safari", name: "Safari", isBrowser: true)),
        ("ru.yandex.desktop.yandex-browser", CallApp(bundleID: "ru.yandex.desktop.yandex-browser", name: "Yandex Browser", isBrowser: true)),
        ("company.thebrowser.browser", CallApp(bundleID: "company.thebrowser.Browser", name: "Arc", isBrowser: true)),
        ("company.thebrowser.dia", CallApp(bundleID: "company.thebrowser.dia", name: "Dia", isBrowser: true)),
        ("org.mozilla.firefox", CallApp(bundleID: "org.mozilla.firefox", name: "Firefox", isBrowser: true)),
        ("com.microsoft.edgemac", CallApp(bundleID: "com.microsoft.edgemac", name: "Microsoft Edge", isBrowser: true)),
        ("com.brave.browser", CallApp(bundleID: "com.brave.Browser", name: "Brave", isBrowser: true)),
        ("com.operasoftware.opera", CallApp(bundleID: "com.operasoftware.Opera", name: "Opera", isBrowser: true)),
        ("com.vivaldi.vivaldi", CallApp(bundleID: "com.vivaldi.Vivaldi", name: "Vivaldi", isBrowser: true)),
        ("us.zoom", CallApp(bundleID: "us.zoom.xos", name: "Zoom")),
        ("com.tinyspeck.slackmacgap", CallApp(bundleID: "com.tinyspeck.slackmacgap", name: "Slack")),
        ("com.microsoft.teams2", CallApp(bundleID: "com.microsoft.teams2", name: "Microsoft Teams")),
        ("com.apple.avconferenced", CallApp(bundleID: "com.apple.FaceTime", name: "FaceTime")),
        ("com.apple.facetime", CallApp(bundleID: "com.apple.FaceTime", name: "FaceTime")),
        ("com.hnc.discord", CallApp(bundleID: "com.hnc.Discord", name: "Discord")),
        ("ru.keepcoder.telegram", CallApp(bundleID: "ru.keepcoder.Telegram", name: "Telegram")),
        ("net.whatsapp.whatsapp", CallApp(bundleID: "net.whatsapp.WhatsApp", name: "WhatsApp")),
    ]

    /// Nil for a process no call goes on in: dictation, Siri, a player, Cyclop itself.
    static func owning(process bundleID: String) -> CallApp? {
        let id = bundleID.lowercased()
        return known.first { id == $0.prefix || id.hasPrefix($0.prefix + ".") }?.app
    }
}

/// Which way an app's sound runs right now.
struct CallActivity: Equatable, Sendable {
    var microphone = false
    var sound = false
}

/// Tells a call from what apps do with sound: a pure reading of samples, one call at a time.
struct CallDetector {
    enum Event: Equatable {
        case began(CallApp)
        case ended(CallApp)
    }

    /// Microphone and sound together for this long are a call; a voice message or dictation has the microphone alone.
    static let joinAfter: TimeInterval = 3
    /// Neither for this long is the end; a reconnect is shorter.
    static let goneAfter: TimeInterval = 6
    /// A browser that plays on without the microphone has left the call for a video.
    static let browserQuietAfter: TimeInterval = 60

    private(set) var call: CallApp?
    private var talkingSince: [CallApp: Date] = [:]
    private var microphoneAt = Date.distantPast
    private var activeAt = Date.distantPast

    mutating func take(_ activity: [CallApp: CallActivity], at now: Date) -> Event? {
        guard let call else { return lookForCall(activity, at: now) }
        let seen = activity[call] ?? CallActivity()
        if seen.microphone { microphoneAt = now }
        if seen.microphone || seen.sound { activeAt = now }
        let gone = now.timeIntervalSince(activeAt) >= Self.goneAfter
        // Elsewhere sound without the microphone is a muted owner who is still listening.
        let leftForVideo = call.isBrowser && now.timeIntervalSince(microphoneAt) >= Self.browserQuietAfter
        guard gone || leftForVideo else { return nil }
        self.call = nil
        return .ended(call)
    }

    private mutating func lookForCall(_ activity: [CallApp: CallActivity], at now: Date) -> Event? {
        let talking = activity.filter { $0.value.microphone && $0.value.sound }
        talkingSince = talkingSince.filter { talking[$0.key] != nil }
        for app in talking.keys where talkingSince[app] == nil { talkingSince[app] = now }
        let first = talkingSince.min { ($0.value, $0.key.name) < ($1.value, $1.key.name) }
        guard let first, now.timeIntervalSince(first.value) >= Self.joinAfter else { return nil }
        call = first.key
        talkingSince = [:]
        microphoneAt = now
        activeAt = now
        return .began(first.key)
    }
}

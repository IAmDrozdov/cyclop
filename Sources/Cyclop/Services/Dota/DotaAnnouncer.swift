import AppKit
import UserNotifications

enum DotaNews: Equatable {
    /// Not a match yet: the others may not accept or not load.
    case accepted
    /// The same, with heroes for the service to pick when the turn comes.
    case willPick
    /// The accepted match came to nothing, and the same search goes on.
    case fellThrough
    /// The draft is open and the hero is the owner's to pick.
    case started
    /// The hero's name, when the service could read it.
    case picked(String?)
    /// It ended some other way, with the reason in words.
    case ended(String)

    var text: String {
        switch self {
        case .accepted: localized("Match accepted, waiting for the others")
        case .willPick: localized("Match accepted, keep Dota on screen")
        case .fellThrough: localized("The match fell through, the search goes on")
        case .started: localized("The match has started, pick your hero")
        case .picked(let name): DotaWords.picked(name)
        case .ended(let reason): reason
        }
    }

    var isGood: Bool { if case .ended = self { false } else { true } }

    /// A match that fell through only takes back the banner before it: there is nothing to come for.
    var sound: String? { self == .fellThrough ? nil : isGood ? "Hero" : "Basso" }
}

/// How the owner hears about a search with the panel closed.
@MainActor
protocol DotaAnnouncing: AnyObject {
    /// Before the first news: macOS may have to ask whether notifications are welcome.
    func prepare()
    func announce(_ news: DotaNews)
    /// Stop did not work and the search goes on: a sound alone, since a banner would lie over the game.
    func warn()
}

/// A banner, and a sound of Cyclop's own: a Focus or a refused permission silences the banner's.
@MainActor
final class SystemDotaAnnouncer: DotaAnnouncing {
    func prepare() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { @Sendable _, _ in }
    }

    func warn() { NSSound(named: "Basso")?.play() }

    func announce(_ news: DotaNews) {
        if let sound = news.sound { NSSound(named: sound)?.play() }
        let content = UNMutableNotificationContent()
        content.title = "Dota 2"
        content.body = news.text
        // One id: the newest news is the only one that still matters.
        let request = UNNotificationRequest(identifier: "dota", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { @Sendable error in
            if let error { NSLog("Cyclop: cannot show a notification about Dota: \(error.localizedDescription)") }
        }
    }
}

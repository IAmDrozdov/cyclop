import AppKit
import UserNotifications

enum DotaNews: Equatable {
    case accepted
    /// It ended some other way, with the reason in words.
    case ended(String)

    var text: String {
        switch self {
        case .accepted: localized("Match accepted, pick your hero")
        case .ended(let reason): reason
        }
    }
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
        NSSound(named: news == .accepted ? "Hero" : "Basso")?.play()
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

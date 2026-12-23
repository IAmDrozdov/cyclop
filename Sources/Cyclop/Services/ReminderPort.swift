import Foundation
import UserNotifications

enum ReminderAuthorization: Equatable {
    case notDetermined, denied, allowed
}

/// The store's only way to the notification system. Scheduling replaces by id.
@MainActor
protocol ReminderPort: AnyObject {
    func authorization() async -> ReminderAuthorization
    func requestAuthorization() async -> Bool
    func schedule(id: String, at: Date, body: String)
    /// Pending and delivered alike.
    func remove(ids: [String])
    /// Every notification of the app, pending and delivered. Dota's go too: they are never pending.
    func removeAll()
}

/// `UNUserNotificationCenter`, reached on the first call: `current()` raises in a
/// process without an app bundle, so neither `swift test` nor a store's construction may touch it.
@MainActor
final class SystemReminderPort: ReminderPort {
    private var center: UNUserNotificationCenter { .current() }

    func authorization() async -> ReminderAuthorization {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        default: return .allowed
        }
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func schedule(id: String, at: Date, body: String) {
        let content = UNMutableNotificationContent()
        content.title = "Cyclop"
        content.body = body
        content.sound = .default
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: at)
        let request = UNNotificationRequest(
            identifier: id,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        )
        center.add(request, withCompletionHandler: Self.logFailure)
    }

    /// Built outside the main actor: the system calls it on its own queue.
    private nonisolated static let logFailure: @Sendable (Error?) -> Void = { error in
        if let error { NSLog("Cyclop: cannot schedule a reminder: \(error.localizedDescription)") }
    }

    func remove(ids: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    func removeAll() {
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }
}

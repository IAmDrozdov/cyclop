import UserNotifications

/// The notification center's delegate: shows a reminder while Cyclop is the active app and
/// hands a click on one to the panel.
///
/// Set in `applicationWillFinishLaunching`, so a click that launched Cyclop is not lost: it
/// waits here until the panel's model exists.
@MainActor
final class ReminderCenter: NSObject, UNUserNotificationCenterDelegate {
    var onOpen: ((String) -> Void)? {
        didSet {
            guard let onOpen, let waiting else { return }
            self.waiting = nil
            onOpen(waiting)
        }
    }

    private var waiting: String?

    /// A banner and the sound even while Cyclop is frontmost.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    /// The task's id is the notification's identifier.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let id = response.notification.request.identifier
        await open(id)
    }

    private func open(_ id: String) {
        if let onOpen { onOpen(id) } else { waiting = id }
    }
}

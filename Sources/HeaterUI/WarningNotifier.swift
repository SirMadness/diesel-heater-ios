import Foundation
import HeaterKit
import UserNotifications

/// Posts a notification on this phone when a warning arrives from the phone
/// at the heater.
///
/// These are local notifications: this app must be running to receive the
/// warning in the first place. With the app on screen, or recently used and
/// still running in the background, the notification appears. Once iOS has
/// suspended the app, nothing arrives until it is opened again.
@MainActor
final class WarningNotifier: NSObject, UNUserNotificationCenterDelegate {
    private var center: UNUserNotificationCenter { .current() }

    /// Asks for permission to show notifications, the first time only.
    func prepare() {
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func announce(_ warning: RemoteWarning) {
        let content = UNMutableNotificationContent()
        content.title = "Heater not responding"
        content.body = Wording.warning(warning)
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        // One identifier per kind, so a repeat replaces the earlier one.
        let request = UNNotificationRequest(identifier: warning.kind.rawValue, content: content, trigger: nil)
        center.add(request)
    }

    /// Show the notification even while the app is on screen.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}

import Foundation
import UserNotifications
import os

/// "Daily Fold": one notification every morning at the time the person picked.
/// The notification is made on this iPhone (a local notification), so nothing is sent to a server.
enum DailyFoldScheduler {

    /// The notification's ID, so it can be replaced when the time changes.
    private static let identifier = "daily-fold"
    private static let logger = Logger(subsystem: "Evenfold", category: "DailyFoldScheduler")

    /// Asks permission for notifications, then schedules the daily one.
    /// Returns `true` if it's turned on, `false` if the person said no.
    static func turnOn(hour: Int, minute: Int) async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            // Shows the system "Allow notifications?" alert the first time.
            guard try await center.requestAuthorization(options: [.alert, .sound]) else { return false }
        } catch {
            logger.error("Couldn't ask for notification permission: \(error.localizedDescription)")
            return false
        }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Your Daily Fold")
        content.body = String(localized: "One balanced story is ready: the facts, and how each side sees it.")
        content.sound = .default

        // Every day at this hour and minute.
        var time = DateComponents()
        time.hour = hour
        time.minute = minute
        let trigger = UNCalendarNotificationTrigger(dateMatching: time, repeats: true)

        do {
            // Same ID, so a new time replaces the old one instead of adding a second notification.
            try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            return true
        } catch {
            logger.error("Couldn't schedule the Daily Fold: \(error.localizedDescription)")
            return false
        }
    }

    /// Stops the daily notification.
    static func turnOff() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }
}

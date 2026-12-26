import Foundation
import UserNotifications

/// "Come back and play" reminders. They are scheduled on the device when the player leaves
/// and cancelled when they return, so nothing goes through a server.
enum NotificationService {
    private static let reminders: [(id: String, days: Int, body: String)] = [
        ("reminder.3", 3, "The table's set. Up for a quick round?"),
        ("reminder.7", 7, "It's been a week. Come and defend your title."),
        ("reminder.21", 21, "Your seat is still open. One more shot at Tycoon?"),
    ]
    private static let hour = 18

    /// Finished games before asking permission, so the question comes once someone likes the game.
    static let gamesBeforeAsking = 2

    /// When each reminder should arrive for someone who last played at `date`: 6 pm, their time.
    static func reminderDates(after date: Date, calendar: Calendar = .current) -> [DateComponents] {
        reminders.compactMap { reminder in
            guard let day = calendar.date(byAdding: .day, value: reminder.days, to: date) else { return nil }
            var components = calendar.dateComponents([.year, .month, .day], from: day)
            components.hour = hour
            return components
        }
    }

    static func canAskPermission() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .notDetermined
    }

    static func isAllowed() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .authorized
    }

    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func scheduleReminders() async {
        cancelReminders()
        guard AppSettings.loadRemindersEnabled(), await isAllowed() else { return }
        for (reminder, date) in zip(reminders, reminderDates(after: Date())) {
            let content = UNMutableNotificationContent()
            content.title = "Tycoon Daifugō"
            content.body = reminder.body
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: date, repeats: false)
            try? await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger)
            )
        }
    }

    static func cancelReminders() {
        let center = UNUserNotificationCenter.current()
        let ids = reminders.map(\.id)
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }
}

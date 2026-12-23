import Foundation
import UserNotifications

enum NotificationManager {
    static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    @discardableResult
    static func requestPermissionIfNeeded() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        case .denied:
            return false
        @unknown default:
            return false
        }
    }

    /// Schedules a local notification for a todo item and returns the notification identifier.
    static func scheduleReminder(for todo: TodoItem, at fireDate: Date) async -> String? {
        guard await requestPermissionIfNeeded() else { return nil }
        let id = todo.notificationID ?? "todo-\(todo.id)"
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])

        let content = UNMutableNotificationContent()
        content.title = "待办提醒 · \(todo.chatName)"
        content.body = todo.title
        content.sound = .default

        let targetDate = fireDate > Date().addingTimeInterval(5) ? fireDate : Date().addingTimeInterval(10)
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: targetDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        do {
            try await center.add(request)
            return id
        } catch {
            return nil
        }
    }

    static func cancelReminder(notificationID: String?) {
        guard let notificationID, !notificationID.isEmpty else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [notificationID])
    }
}

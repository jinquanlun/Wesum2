import Foundation
import UserNotifications

enum NotificationManager {
    private static let dailyReminderID = "wesum-daily-digest-reminder"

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

    /// Sends an immediate local notification when an automatic/background analysis run finishes.
    static func sendAnalysisCompleteNotification(report: UnifiedRunReport) async {
        guard await authorizationStatus() == .authorized else { return }
        var parts: [String] = []
        if report.createdSummaries > 0 { parts.append("\(report.createdSummaries) 篇新日报") }
        if report.createdTodos > 0 { parts.append("\(report.createdTodos) 条新待办") }
        if report.createdInspirations > 0 { parts.append("\(report.createdInspirations) 条灵感") }
        guard !parts.isEmpty else { return }

        let content = UNMutableNotificationContent()
        content.title = "Wesum 重点关注已更新"
        content.body = "刚刚提炼出 " + parts.joined(separator: "、") + "，点击查看。"
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let req = UNNotificationRequest(identifier: "wesum-run-\(UUID().uuidString)", content: content, trigger: trigger)
        try? await UNUserNotificationCenter.current().add(req)
    }

    /// Schedules or cancels a daily repeating reminder notification to review/update watched chats.
    static func configureDailyDigestReminder(enabled: Bool, hour: Int, minute: Int) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [dailyReminderID])
        guard enabled else { return }
        guard await requestPermissionIfNeeded() else { return }

        let content = UNMutableNotificationContent()
        content.title = "今日群聊简报待更新"
        content.body = "打开 Wesum 自动汇总重点关注群聊的热点、待办与灵感。"
        content.sound = .default

        var comps = DateComponents()
        comps.hour = hour
        comps.minute = minute
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
        let req = UNNotificationRequest(identifier: dailyReminderID, content: content, trigger: trigger)
        try? await center.add(req)
    }
}

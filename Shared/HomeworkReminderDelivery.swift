import Foundation
import UserNotifications
import DiaryCore

enum HomeworkReminderDelivery {
    static func request(for reminder: DiaryScheduledReminder) -> UNNotificationRequest {
        let payload = reminder.payload
        let content = UNMutableNotificationContent()
        content.title = payload.title
        content.body = payload.body
        content.sound = .default
        content.threadIdentifier = payload.threadIdentifier
        content.categoryIdentifier = payload.category.rawValue
        content.userInfo = ["deepLink": payload.deepLink]
        content.interruptionLevel = .active

        let components = DiaryDates.moscowCalendar.dateComponents([.timeZone, .year, .month, .day, .hour, .minute],
                                                                  from: reminder.fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        return UNNotificationRequest(identifier: payload.id, content: content, trigger: trigger)
    }

    /// Replace the same request after a tap, without asking for permission from the extension.
    static func syncWidgetChange(_ updated: SharedDiarySnapshot) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus),
              let current = SharedDiarySnapshotStore.load()?.forDay(),
              current.educationId == updated.educationId, current.tomorrowIsoDate == updated.tomorrowIsoDate else { return }
        let date = current.tomorrowIsoDate
        if current.tomorrowRemainingCount == 0 || current.reminderMinutes == nil {
            let ids = ["homework-digest-" + date, "homework-snooze-paperlessdiary://diary?date=" + date]
            center.removePendingNotificationRequests(withIdentifiers: ids)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        } else if let reminder = current.homeworkReminder(now: Date()) {
            try? await center.add(request(for: reminder))
        }
    }
}

import Foundation
import UserNotifications

/// Erinnerung „Stühle hochstellen“: 5 Minuten vor Ende der letzten eigenen Stunde in einem Raum,
/// wenn dort am selben Tag kein Unterricht mehr folgt. Wird bei jeder Aktualisierung neu geplant.
enum ChairsReminder {
    static let prefix = "chairs|"

    static var isEnabled: Bool { AppGroup.defaults.bool(forKey: Settings.chairsReminder) }

    static func schedule(_ lessons: [ChairLesson]) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        guard isEnabled else { return }
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        let now = Date()
        for l in lessons {
            guard let end = SchoolTime.date(l.date, l.end) else { continue }
            let fire = end.addingTimeInterval(-5 * 60)
            guard fire > now else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Stühle hochstellen in \(l.rooms.joined(separator: ", "))"
            content.body = "Nach \(l.subject.isEmpty ? "deiner Stunde" : l.subject) (bis \(l.end)) ist dort heute kein Unterricht mehr."
            content.sound = .default
            content.threadIdentifier = "stuehle"
            content.userInfo = ["route": "/plan/me?d=\(l.date)"]
            var comps = SchoolTime.calendar.dateComponents(in: SchoolTime.timeZone, from: fire)
            comps.nanosecond = nil
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let id = "\(prefix)\(l.date)|\(l.start)|\(l.rooms.joined(separator: ","))"
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    static func clear() {
        Task {
            let center = UNUserNotificationCenter.current()
            let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: pending)
        }
    }
}

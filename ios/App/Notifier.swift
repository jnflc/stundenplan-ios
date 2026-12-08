import Foundation
import UserNotifications

/// Lokale Mitteilungen bei Entfall, Vertretung und Raumänderung im eigenen Plan.
/// Jede Änderung wird nur einmal gemeldet (Signatur der Stunde wird gemerkt).
enum Notifier {
    static func process(snapshot: Snapshot, seedOnly: Bool) async {
        let defaults = AppGroup.defaults
        let today = SchoolTime.dayString(Date())
        let changed = snapshot.days.flatMap(\.lessons).filter { $0.isChanged && $0.date >= today }
        let current = Set(changed.map(\.signature))
        var seen = Set(defaults.stringArray(forKey: Settings.notified) ?? [])
        let fresh = changed.filter { !seen.contains($0.signature) }
        seen.formUnion(current)
        // Nur Signaturen behalten, die es noch gibt – sonst wächst die Liste endlos
        defaults.set(Array(seen.intersection(current)), forKey: Settings.notified)

        guard !seedOnly, !fresh.isEmpty, defaults.bool(forKey: Settings.notifications) else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }

        for lesson in fresh.prefix(4) {
            let content = UNMutableNotificationContent()
            content.title = "\(lesson.changeLabel): \(lesson.longTitle)"
            content.body = describe(lesson)
            content.sound = .default
            content.threadIdentifier = "aenderungen"
            content.userInfo = ["route": "/plan/me?d=\(lesson.date)"]
            let request = UNNotificationRequest(identifier: lesson.signature, content: content, trigger: nil)
            try? await center.add(request)
        }
        if fresh.count > 4 {
            let content = UNMutableNotificationContent()
            content.title = "Weitere Änderungen im Stundenplan"
            content.body = "\(fresh.count - 4) weitere Stunden sind geändert."
            content.threadIdentifier = "aenderungen"
            content.userInfo = ["route": "/plan/me"]
            try? await center.add(UNNotificationRequest(identifier: "weitere-\(Date().timeIntervalSince1970)", content: content, trigger: nil))
        }
    }

    static func describe(_ l: SnapshotLesson) -> String {
        var parts = ["\(SchoolTime.relativeDayName(l.date, from: Date())), \(l.start)–\(l.end)"]
        if l.hasSubstitute {
            parts.append("\(l.oldTeachers.joined(separator: ", ")) → \(l.teacherText.isEmpty ? "—" : l.teacherText)")
        } else if !l.teachers.isEmpty {
            parts.append(l.teacherText)
        }
        if l.hasRoomChange {
            parts.append("Raum \(l.oldRooms.joined(separator: ", ")) → \(l.roomText.isEmpty ? "—" : l.roomText)")
        } else if !l.rooms.isEmpty {
            parts.append("Raum \(l.roomText)")
        }
        if !l.text.isEmpty { parts.append(l.text) }
        return parts.joined(separator: " · ")
    }
}

import Foundation
import UserNotifications

/// Terminwunsch mit einer Lehrkraft – nur auf diesem Gerät gespeichert, nichts geht an WebUntis.
/// Die App prüft regelmäßig den Plan der Lehrkraft und meldet, wenn in dieser Zeit plötzlich
/// Unterricht liegt (z. B. eine eingeschobene Vertretung).
struct Wish: Codable, Identifiable, Hashable {
    enum State: String, Codable {
        /// Lehrkraft laut Plan frei
        case free
        /// Unterricht in der Zeit, der beim Anlegen noch nicht da war
        case conflict
        /// Alle Stunden des Tages entfallen – Lehrkraft vielleicht abwesend
        case absent
        /// Noch nicht geprüft oder Plan nicht abrufbar
        case unknown
    }

    var id = UUID()
    var accountID: String
    var teacherKey: String
    var teacherShort: String
    var teacherName: String
    var date: String
    var start: String
    var end: String
    var note: String = ""
    var created = Date()

    /// Stunden, die beim Anlegen schon in der Zeit lagen (lösen keine Mitteilung aus)
    var knownBusy: [String] = []
    var state: State = .unknown
    /// Beschreibung der Stunde, die jetzt in der Zeit liegt
    var conflict: String = ""
    var checked: Date?
    /// zuletzt gemeldeter Zustand, damit jede Änderung nur einmal gemeldet wird
    var notified: String = ""

    var isPast: Bool {
        guard let e = SchoolTime.date(date, end) else { return false }
        return e < Date()
    }

    var startDate: Date? { SchoolTime.date(date, start) }

    var target: PlanTarget { PlanTarget(type: "TEACHER", key: teacherKey, title: teacherShort) }

    var timeText: String { "\(SchoolTime.longDate(date)), \(start)–\(end)" }

    var displayName: String { teacherName.isEmpty || teacherName == teacherShort ? teacherShort : "\(teacherName) (\(teacherShort))" }
}

/// Speicher in der App Group (wishes.json)
enum WishStore {
    static var fileURL: URL { AppGroup.containerURL.appendingPathComponent("wishes.json") }

    static func load() -> [Wish] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([Wish].self, from: data)) ?? []
    }

    static func save(_ list: [Wish]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? FileManager.default.createDirectory(at: AppGroup.containerURL, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func removeAll(accountID: String) {
        save(load().filter { $0.accountID != accountID })
    }
}

enum WishChecker {
    /// Stunden, die die Zeit des Wunsches überschneiden (ohne Entfall)
    static func busy(_ lessons: [Lesson], wish: Wish) -> [Lesson] {
        let s = SchoolTime.minutes(wish.start)
        let e = SchoolTime.minutes(wish.end)
        return lessons.filter { $0.date == wish.date && !$0.isCancelled && $0.startMinutes < e && $0.endMinutes > s }
    }

    static func signature(_ l: Lesson) -> String {
        "\(l.date)|\(l.start)|\(l.end)|\(l.subject)|\(l.classes.map(\.short).joined(separator: ","))"
    }

    static func describe(_ l: Lesson, hiding key: String) -> String {
        var s = "\(l.start)–\(l.end) \(l.displayTitle)"
        let line = l.detailLine(hiding: key)
        if !line.isEmpty { s += " · \(line)" }
        if let badge = l.badge { s += " (\(badge.text))" }
        return s
    }

    /// Zustand eines Wunsches aus dem Plan der Lehrkraft an diesem Tag
    static func evaluate(_ wish: inout Wish, dayLessons: [Lesson]) {
        let overlapping = busy(dayLessons, wish: wish)
        let fresh = overlapping.filter { !wish.knownBusy.contains(signature($0)) }
        let active = dayLessons.filter { !$0.isCancelled }
        if let first = fresh.first {
            wish.state = .conflict
            wish.conflict = describe(first, hiding: wish.teacherKey)
        } else if active.isEmpty, dayLessons.contains(where: \.isCancelled) {
            wish.state = .absent
            wish.conflict = "Alle Stunden an diesem Tag entfallen."
        } else {
            wish.state = .free
            wish.conflict = ""
        }
        wish.checked = Date()
    }

    /// Beim Anlegen: was jetzt schon in der Zeit liegt, zählt nicht als neue Belegung
    static func prepare(_ wish: inout Wish, dayLessons: [Lesson]) {
        wish.knownBusy = busy(dayLessons, wish: wish).map(signature)
        evaluate(&wish, dayLessons: dayLessons)
    }

    /// Alle kommenden Wünsche prüfen (alle Konten). Meldet neue Konflikte.
    static func checkAll(notify: Bool) async {
        var list = WishStore.load()
        let upcoming = list.indices.filter { !list[$0].isPast }
        guard !upcoming.isEmpty else { return }
        let accounts = AccountStore.all()
        // je Konto und Lehrkraft eine Anfrage über den ganzen Zeitraum
        let groups = Dictionary(grouping: upcoming) { "\(list[$0].accountID)|\(list[$0].teacherKey)" }
        for (_, indices) in groups {
            guard let first = indices.first, let account = accounts.first(where: { $0.id == list[first].accountID }) else { continue }
            let dates = indices.map { list[$0].date }
            guard let from = dates.min(), let to = dates.max() else { continue }
            let target = list[first].target
            let tt: Timetable
            do {
                tt = try await API.call("timetable", ["creds": account.credsObject, "type": target.type, "key": target.key,
                                                       "start": from, "end": to], timeout: 120)
            } catch {
                NSLog("[Wünsche] Plan von %@ nicht geladen: %@", target.title, error.localizedDescription)
                continue
            }
            for i in indices {
                let day = tt.days.first { $0.date == list[i].date }
                if day?.status.hasPrefix("NOT_ALLOWED") == true {
                    list[i].state = .unknown
                    list[i].conflict = ""
                    list[i].checked = Date()
                    continue
                }
                evaluate(&list[i], dayLessons: day?.lessons ?? [])
            }
        }
        // Erledigte Wünsche nach 14 Tagen aufräumen
        let cutoff = SchoolTime.addDays(SchoolTime.dayString(Date()), -14)
        list.removeAll { $0.date < cutoff }

        var messages: [(Wish, String)] = []
        for i in list.indices where !list[i].isPast {
            let w = list[i]
            let stateKey = w.state == .free || w.state == .unknown ? "" : "\(w.state.rawValue)|\(w.conflict)"
            if stateKey != w.notified {
                if !stateKey.isEmpty { messages.append((w, stateKey)) }
                list[i].notified = stateKey
            }
        }
        WishStore.save(list)
        guard notify, AppGroup.defaults.object(forKey: Settings.wishNotifications) as? Bool ?? true else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        for (w, key) in messages.prefix(5) {
            let content = UNMutableNotificationContent()
            content.title = w.state == .absent ? "Terminwunsch: \(w.teacherShort) evtl. abwesend"
                                               : "Terminwunsch: \(w.teacherShort) hat jetzt Unterricht"
            content.body = "\(SchoolTime.relativeDayName(w.date, from: Date())), \(w.start)–\(w.end): \(w.conflict)"
            content.sound = .default
            content.threadIdentifier = "terminwuensche"
            content.userInfo = ["route": "/wishes"]
            try? await center.add(UNNotificationRequest(identifier: "wish-\(w.id.uuidString)-\(key.hashValue)", content: content, trigger: nil))
        }
    }
}

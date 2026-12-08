import Foundation

// Schnappschuss des eigenen Stundenplans für Widgets, Mitteilungen und Kalender, erzeugt von der Engine
// (Befehl "snapshot"). Gehört auch zum Swift-Paket der Engine (ios/Package.swift) und läuft deshalb
// ohne App-Group- oder UIKit-Abhängigkeiten.

struct SnapshotLesson: Codable, Hashable {
    var date: String
    var start: String
    var end: String
    var type: String
    var status: String
    var subject: String
    var subjectLong: String
    var teachers: [String]
    /// volle Namen der Lehrkräfte (neuere Engine; fehlt in alten Schnappschüssen)
    var teacherNames: [String]?
    /// Nach dieser Stunde ist im Raum heute kein Unterricht mehr (von der App ergänzt)
    var chairsUp: Bool?
    var rooms: [String]
    var classes: [String]
    var oldTeachers: [String]
    var oldRooms: [String]
    var text: String
    /// Klassen-/Kursarbeit (neuere Engine), sonst leer bzw. fehlt
    var exam: String?

    var isExam: Bool { !(exam ?? "").isEmpty || type == "EXAM" }
    var examLabel: String { (exam ?? "").isEmpty ? "Prüfung" : exam! }
    var examShortLabel: String { examShort(examLabel) }

    var isCancelled: Bool { status == "CANCELLED" }
    var hasSubstitute: Bool { !oldTeachers.isEmpty }
    var hasRoomChange: Bool { !oldRooms.isEmpty }
    var isChanged: Bool { status != "REGULAR" || hasSubstitute || hasRoomChange }

    var title: String { subject.isEmpty ? Self.typeLabel(type) : subject }
    var longTitle: String { subjectLong.isEmpty ? title : subjectLong }
    var roomText: String { rooms.joined(separator: ", ") }
    var teacherText: String { teachers.joined(separator: ", ") }

    var startDate: Date? { SchoolTime.date(date, start) }
    var endDate: Date? { SchoolTime.date(date, end) }

    /// Eindeutig pro Stunde und Zustand – ändert sich, wenn sich an der Stunde etwas ändert.
    var signature: String {
        [date, start, end, subject, status, teacherText, roomText, oldTeachers.joined(separator: ","), oldRooms.joined(separator: ","), text]
            .joined(separator: "|")
    }

    var changeLabel: String {
        if isCancelled { return "Entfall" }
        if hasSubstitute { return "Vertretung" }
        if hasRoomChange { return "Raumänderung" }
        if status == "ADDITIONAL" { return "Zusatzstunde" }
        return "Änderung"
    }

    static func typeLabel(_ type: String) -> String {
        switch type {
        case "EXAM": return "Prüfung"
        case "BREAK_SUPERVISION": return "Aufsicht"
        case "STAND_BY_PERIOD": return "Bereitschaft"
        case "EVENT": return "Veranstaltung"
        case "MEETING": return "Besprechung"
        case "ADDITIONAL_PERIOD": return "Zusatzstunde"
        default: return "Termin"
        }
    }
}

struct SnapshotDay: Codable, Hashable {
    var date: String
    var holiday: String?
    var lessons: [SnapshotLesson]
}

struct SnapshotTimeUnit: Codable, Hashable {
    var label: String
    var start: String
    var end: String
}

struct SnapshotTarget: Codable, Hashable {
    var type: String
    var id: String
    var label: String
}

struct Snapshot: Codable {
    var version: Int
    var generatedAt: String
    var school: String
    var user: String
    var target: SnapshotTarget
    var source: String?
    var timeGrid: [SnapshotTimeUnit]
    var days: [SnapshotDay]

    var generatedDate: Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: generatedAt) ?? ISO8601DateFormatter().date(from: generatedAt)
    }

    /// Alle stattfindenden Stunden, chronologisch
    var activeLessons: [SnapshotLesson] {
        days.flatMap(\.lessons)
            .filter { !$0.isCancelled }
            .sorted { ($0.date, $0.start) < ($1.date, $1.start) }
    }

    func current(at now: Date) -> SnapshotLesson? {
        activeLessons.first { l in
            guard let s = l.startDate, let e = l.endDate else { return false }
            return s <= now && now < e
        }
    }

    func next(after now: Date) -> SnapshotLesson? {
        activeLessons.first { ($0.startDate ?? .distantPast) > now }
    }

    /// Der Tag, den Widgets zeigen: heute, solange noch etwas kommt, sonst der nächste Schultag.
    func displayDay(at now: Date) -> SnapshotDay? {
        let today = SchoolTime.dayString(now)
        for day in days where day.date >= today {
            if day.date == today {
                if day.lessons.contains(where: { ($0.endDate ?? .distantPast) > now }) { return day }
            } else if !day.lessons.isEmpty {
                return day
            }
        }
        return days.first { $0.date == today }
    }

    func unitLabel(for lesson: SnapshotLesson) -> String? {
        timeGrid.first { $0.start == lesson.start }?.label
    }

    /// Satz für Siri/Kurzbefehle
    func describeNext(at now: Date) -> String {
        if let cur = current(at: now) {
            var s = "Gerade: \(cur.longTitle) bis \(cur.end)"
            if !cur.rooms.isEmpty { s += " in \(cur.roomText)" }
            if let nxt = next(after: now), nxt.date == cur.date {
                s += ". Danach ab \(nxt.start): \(nxt.longTitle)"
                if !nxt.rooms.isEmpty { s += " in \(nxt.roomText)" }
            }
            return s + "."
        }
        guard let nxt = next(after: now) else { return "In den nächsten Tagen steht nichts im Stundenplan." }
        let today = SchoolTime.dayString(now)
        let when = nxt.date == today ? "Heute" : SchoolTime.relativeDayName(nxt.date, from: now)
        var s = "\(when) ab \(nxt.start): \(nxt.longTitle)"
        if !nxt.rooms.isEmpty { s += " in \(nxt.roomText)" }
        if !nxt.teachers.isEmpty { s += " bei \(nxt.teacherText)" }
        if nxt.isChanged { s += " (\(nxt.changeLabel))" }
        return s + "."
    }
}

enum SchoolTime {
    static let timeZone = TimeZone(identifier: "Europe/Berlin") ?? .current

    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        c.locale = Locale(identifier: "de_DE")
        c.firstWeekday = 2
        return c
    }

    static func date(_ day: String, _ time: String) -> Date? {
        let d = day.split(separator: "-").compactMap { Int($0) }
        let t = time.split(separator: ":").compactMap { Int($0) }
        guard d.count == 3, t.count >= 2 else { return nil }
        return calendar.date(from: DateComponents(year: d[0], month: d[1], day: d[2], hour: t[0], minute: t[1]))
    }

    static func dayString(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func timeString(_ date: Date) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    static func weekdayShort(_ day: String) -> String {
        guard let d = date(day, "12:00") else { return "" }
        let names = ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"]
        return names[(calendar.component(.weekday, from: d) - 1) % 7]
    }

    static func weekdayLong(_ day: String) -> String {
        guard let d = date(day, "12:00") else { return "" }
        let names = ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"]
        return names[(calendar.component(.weekday, from: d) - 1) % 7]
    }

    /// "04.11."
    static func shortDate(_ day: String) -> String {
        let p = day.split(separator: "-")
        guard p.count == 3 else { return day }
        return "\(p[2]).\(p[1])."
    }

    static func relativeDayName(_ day: String, from now: Date) -> String {
        let today = dayString(now)
        if day == today { return "Heute" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), day == dayString(tomorrow) { return "Morgen" }
        return "\(weekdayLong(day)), \(shortDate(day))"
    }
}

/// Kurzform einer Arbeit für knappe Stellen: Klassen-/Kursarbeit → „KA“, Klausur → „KL“
func examShort(_ label: String) -> String {
    let l = label.lowercased()
    if l.contains("lernkontrolle") { return "LK" }
    if l.contains("nachschreib") { return "NS" }
    return "KA"
}

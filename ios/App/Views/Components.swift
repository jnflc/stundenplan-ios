import SwiftUI

// MARK: - Datum

extension SchoolTime {
    private static let monthNames = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli",
                                     "August", "September", "Oktober", "November", "Dezember"]

    static func addDays(_ day: String, _ n: Int) -> String {
        guard let d = date(day, "12:00"), let r = calendar.date(byAdding: .day, value: n, to: d) else { return day }
        return dayString(r)
    }

    /// 0 = Montag … 6 = Sonntag
    static func weekdayIndex(_ day: String) -> Int {
        guard let d = date(day, "12:00") else { return 0 }
        return (calendar.component(.weekday, from: d) + 5) % 7
    }

    static func monday(of day: String) -> String {
        addDays(day, -weekdayIndex(day))
    }

    static func dayNumber(_ day: String) -> String {
        String(Int(day.suffix(2)) ?? 0)
    }

    static func monthYear(_ day: String) -> String {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]) else { return day }
        return "\(monthNames[p[1] - 1]) \(p[0])"
    }

    /// "Mittwoch, 4. November"
    static func longDate(_ day: String) -> String {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]) else { return day }
        return "\(weekdayLong(day)), \(p[2]). \(monthNames[p[1] - 1])"
    }

    static func minutes(_ hhmm: String) -> Int {
        let p = hhmm.split(separator: ":").compactMap { Int($0) }
        return p.count >= 2 ? p[0] * 60 + p[1] : 0
    }

    static func minutesNow(_ date: Date = Date()) -> Int {
        minutes(timeString(date))
    }

    /// Heute – am Wochenende der nächste Montag
    static func defaultSchoolDay(from now: Date = Date()) -> String {
        let today = dayString(now)
        let wd = weekdayIndex(today)
        return wd >= 5 ? addDays(today, 7 - wd) : today
    }

    static func isToday(_ day: String) -> Bool {
        day == dayString(Date())
    }
}

// MARK: - Farben

enum Palette {
    private static let colors: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .indigo, .mint, .cyan, .brown, .red, .yellow]

    /// Gleiche Farbe für dasselbe Fach – wie Kalenderfarben
    static func color(for text: String) -> Color {
        guard !text.isEmpty else { return .gray }
        var hash: UInt64 = 5381
        for scalar in text.unicodeScalars { hash = (hash &<< 5) &+ hash &+ UInt64(scalar.value) }
        return colors[Int(hash % UInt64(colors.count))]
    }
}

// MARK: - Stunden

extension Ref {
    var name: String { display.isEmpty ? short : display }
    var isRemoved: Bool { state == "removed" }
}

extension Lesson {
    var isCancelled: Bool { status == "CANCELLED" }
    /// Klassen-/Kursarbeit (deutlich hervorheben)
    var isExam: Bool { !isCancelled && (!exam.isEmpty || type == "EXAM") }
    var examLabel: String { exam.isEmpty ? "Prüfung" : exam }
    var examShortLabel: String { examShort(examLabel) }
    var hasSubstitute: Bool { teachers.contains { !$0.replaced.isEmpty } }
    var hasRoomChange: Bool { rooms.contains { !$0.replaced.isEmpty } }
    var isChanged: Bool { status != "REGULAR" || hasSubstitute || hasRoomChange || !moved.isEmpty }
    var startMinutes: Int { SchoolTime.minutes(start) }
    var endMinutes: Int { SchoolTime.minutes(end) }

    var displayTitle: String {
        if !title.isEmpty { return title }
        return SnapshotLesson.typeLabel(type)
    }

    var tint: Color {
        if isCancelled { return .red }
        if type == "EXAM" { return .purple }
        if type == "BREAK_SUPERVISION" || type == "STAND_BY_PERIOD" { return .gray }
        return Palette.color(for: subject.isEmpty ? displayTitle : subject)
    }

    var badge: (text: String, color: Color)? {
        if isCancelled { return ("Entfall", .red) }
        if isExam { return (examLabel, .purple) }
        if hasSubstitute { return ("Vertretung", .orange) }
        if hasRoomChange { return ("Raumänderung", .orange) }
        if !moved.isEmpty || statusDetail == "MOVED" { return ("Verlegt", .orange) }
        if status == "ADDITIONAL" { return ("Zusatzstunde", .orange) }
        if status == "CHANGED" { return ("Geändert", .orange) }
        return nil
    }

    /// Wichtigster Hinweis zur Stunde
    var hint: String {
        [texts.substitution, texts.lesson, texts.info].first { !$0.isEmpty } ?? ""
    }

    /// "104 · MÜL · 7b" – ersetzte Angaben als „statt …“, eigene Ressource ausgeblendet
    func detailLine(hiding key: String? = nil) -> String {
        func text(_ refs: [Ref]) -> String {
            refs.filter { !$0.isRemoved && $0.key != key }
                .map { $0.replaced.isEmpty ? $0.short : "\($0.short) statt \($0.replaced)" }
                .joined(separator: ", ")
        }
        return [text(rooms), text(teachers), text(classes.count > 4 ? Array(classes.prefix(4)) : classes)]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    func isNow(_ now: Date = Date()) -> Bool {
        guard date == SchoolTime.dayString(now) else { return false }
        let m = SchoolTime.minutesNow(now)
        return startMinutes <= m && m < endMinutes
    }
}

/// Zeile in einer Tagesliste: Stunde oder Freistunde
enum DayItem: Identifiable {
    case lesson(Lesson)
    case gap(start: String, end: String)

    var id: String {
        switch self {
        case .lesson(let l): return l.id
        case .gap(let s, let e): return "gap|\(s)|\(e)"
        }
    }

    /// Stunden in Reihenfolge, dazwischen Freistunden ab 25 Minuten
    static func build(_ lessons: [Lesson], gaps: Bool = true) -> [DayItem] {
        var items: [DayItem] = []
        var lastEnd: Int?
        for lesson in lessons.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            if gaps, !lesson.isCancelled, let end = lastEnd, lesson.startMinutes - end >= 25 {
                items.append(.gap(start: fmt(end), end: lesson.start))
            }
            items.append(.lesson(lesson))
            if !lesson.isCancelled { lastEnd = max(lastEnd ?? 0, lesson.endMinutes) }
        }
        return items
    }

    static func fmt(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}

/// Freistunden zwischen erster und letzter Stunde eines Tages
struct FreeWindows {
    var first: String?
    var last: String?
    var gaps: [(start: String, end: String)]

    init(_ lessons: [Lesson]) {
        let active = lessons.filter { !$0.isCancelled }.sorted { $0.start < $1.start }
        first = active.first?.start
        gaps = []
        var end: Int?
        for l in active {
            if let e = end, l.startMinutes - e >= 25 { gaps.append((DayItem.fmt(e), l.start)) }
            end = max(end ?? 0, l.endMinutes)
        }
        last = end.map(DayItem.fmt)
    }
}

// MARK: - Status einer Lehrkraft

enum PresenceStatus {
    case busy(Lesson)
    case free(next: Lesson)
    case notYet(next: Lesson)
    case done(last: Lesson)
    case none

    init(lessons: [Lesson], minute: Int) {
        let active = lessons.filter { !$0.isCancelled }.sorted { $0.start < $1.start }
        if let cur = active.first(where: { $0.startMinutes <= minute && minute < $0.endMinutes }) {
            self = .busy(cur)
        } else if let next = active.first(where: { $0.startMinutes > minute }) {
            self = active.contains(where: { $0.endMinutes <= minute }) ? .free(next: next) : .notYet(next: next)
        } else if let last = active.last {
            self = .done(last: last)
        } else {
            self = .none
        }
    }

    var color: Color {
        switch self {
        case .busy: return .red
        case .free: return .green
        default: return .secondary
        }
    }

    var isFree: Bool { if case .free = self { return true } else { return false } }
    var isBusy: Bool { if case .busy = self { return true } else { return false } }

    func text(hiding key: String? = nil) -> String {
        switch self {
        case .busy(let l):
            let what = l.type == "BREAK_SUPERVISION" ? "Aufsicht" : "Unterricht"
            return ["\(what) bis \(l.end)", l.detailLine(hiding: key)].filter { !$0.isEmpty }.joined(separator: " · ")
        case .free(let n):
            return ["Frei bis \(n.start)", n.rooms.first.map { "dann \($0.short)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        case .notYet(let n):
            return "Unterricht ab \(n.start)"
        case .done(let l):
            return "Kein Unterricht mehr (bis \(l.end))"
        case .none:
            return "Heute kein Unterricht"
        }
    }
}

// MARK: - Bausteine

func initials(_ name: String) -> String {
    let words = name.replacingOccurrences(of: ",", with: " ").split(separator: " ").filter { !$0.isEmpty }
    if words.count >= 2 {
        // "Müller, Anna" → "AM", "Anna Müller" → "AM"
        let firstLast = name.contains(",") ? [words[1], words[0]] : [words[0], words[words.count - 1]]
        return firstLast.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }
    return String(name.prefix(3)).uppercased()
}

struct AvatarView: View {
    let text: String
    var color: Color = .accentColor
    var size: CGFloat = 40

    var body: some View {
        Circle()
            .fill(color.gradient)
            .frame(width: size, height: size)
            .overlay {
                Text(text)
                    .font(.system(size: size * 0.36, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .padding(size * 0.12)
            }
            .accessibilityHidden(true)
    }
}

/// Auffällige Kennzeichnung einer Klassen-/Kursarbeit
struct ExamBadge: View {
    let text: String
    var compact = false

    var body: some View {
        Label(text, systemImage: "pencil.and.list.clipboard")
            .labelStyle(.titleAndIcon)
            .font((compact ? Font.caption2 : Font.caption).weight(.bold))
            .padding(.horizontal, compact ? 5 : 8)
            .padding(.vertical, compact ? 1 : 3)
            .foregroundStyle(.white)
            .background(Color.purple, in: Capsule())
            .lineLimit(1)
            .accessibilityLabel(text)
    }
}

struct StatusBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: Capsule())
    }
}

struct TypeIcon: View {
    let type: String
    var size: CGFloat = 32

    static func symbol(_ type: String) -> String {
        switch type {
        case "TEACHER": return "person.fill"
        case "CLASS": return "person.3.fill"
        case "ROOM": return "door.left.hand.closed"
        case "SUBJECT": return "book.closed.fill"
        case "STUDENT": return "graduationcap.fill"
        default: return "calendar"
        }
    }

    static func color(_ type: String) -> Color {
        switch type {
        case "TEACHER": return .blue
        case "CLASS": return .orange
        case "ROOM": return .teal
        case "SUBJECT": return .purple
        case "STUDENT": return .green
        default: return .gray
        }
    }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
            .fill(Self.color(type).gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: Self.symbol(type))
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .accessibilityHidden(true)
    }
}

enum Labels {
    static func type(_ type: String, plural: Bool = false) -> String {
        switch type {
        case "TEACHER": return plural ? "Lehrkräfte" : "Lehrkraft"
        case "CLASS": return plural ? "Klassen" : "Klasse"
        case "ROOM": return plural ? "Räume" : "Raum"
        case "SUBJECT": return plural ? "Fächer" : "Fach"
        case "STUDENT": return plural ? "Schüler" : "Schüler/in"
        case "PARENT": return "Eltern"
        default: return type
        }
    }
}

extension CatalogEntry: Identifiable {
    var id: String { "\(type)|\(key)" }
    var target: PlanTarget { PlanTarget(type: type, key: key, title: short.isEmpty ? display : short) }
    /// Langer Name für Listen ("Anna Müller", "Raum 104")
    var title: String {
        if type == "TEACHER" { return long.isEmpty ? display : long }
        return short
    }
    var subtitle: String {
        if type == "TEACHER" { return short }
        return long == short ? "" : long
    }
}

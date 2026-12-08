import SwiftUI
import EventKit
import UniformTypeIdentifiers

struct CalendarEvent: Hashable {
    var uid: String
    var title: String
    var start: Date
    var end: Date
    var location: String
    var notes: String
    /// öffnet die Stunde in der App
    var link: String = ""
}

/// Stunden in den iOS-Kalender übernehmen oder als .ics teilen
enum CalendarExport {
    /// - Parameter ownTeacherPlan: Plan einer Lehrkraft – dann steht die Klasse im Titel statt der Lehrkraft
    static func events(from lessons: [Lesson], ownTeacherPlan: Bool = false) -> [CalendarEvent] {
        lessons.filter { !$0.isCancelled }.compactMap { l in
            guard let start = SchoolTime.date(l.date, l.start), let end = SchoolTime.date(l.date, l.end) else { return nil }
            let active: ([Ref]) -> [Ref] = { $0.filter { !$0.isRemoved } }
            let shorts: ([Ref]) -> String = { active($0).map(\.short).joined(separator: ", ") }
            let teachers = active(l.teachers)
            // „Mathematik · MÜL“ – im Plan einer Lehrkraft „Mathematik · 7b“
            let who = ownTeacherPlan || teachers.isEmpty ? shorts(l.classes) : shorts(l.teachers)
            let base = [l.displayTitle, who].filter { !$0.isEmpty }.joined(separator: " · ")
            let title = l.isExam ? "📝 \(l.examShortLabel): \(base)" : base
            var notes: [String] = []
            if !teachers.isEmpty {
                let list = teachers.map { t in
                    let name = t.long.isEmpty ? t.display : t.long
                    return name.isEmpty || name == t.short ? t.short : "\(name) (\(t.short))"
                }
                notes.append((teachers.count == 1 ? "Lehrkraft: " : "Lehrkräfte: ") + list.joined(separator: ", "))
            }
            if !ownTeacherPlan && !l.classes.isEmpty { notes.append("Klasse: " + shorts(l.classes)) }
            if l.hasSubstitute {
                notes.append("Vertretung (statt \(l.teachers.compactMap { $0.replaced.isEmpty ? nil : $0.replaced }.joined(separator: ", ")))")
            }
            notes += [l.texts.substitution, l.texts.lesson, l.texts.info].filter { !$0.isEmpty }
            return CalendarEvent(uid: "\(l.date)-\(l.start)-\(l.periodIds.map(String.init).joined(separator: "-"))@stundenplan",
                                 title: title, start: start, end: end, location: shorts(l.rooms), notes: notes.joined(separator: "\n"),
                                 link: "stundenplan://lesson?d=\(l.date)&t=\(l.start)")
        }
    }


    static func add(_ events: [CalendarEvent]) async throws -> String {
        guard !events.isEmpty else { return "Keine Stunden zum Übernehmen." }
        let store = EKEventStore()
        let granted = try await store.requestWriteOnlyAccessToEvents()
        guard granted else { throw AppError("Kein Zugriff auf den Kalender – bitte in den iOS-Einstellungen erlauben.") }
        guard let calendar = store.defaultCalendarForNewEvents else { throw AppError("Kein Standardkalender eingerichtet.") }
        for e in events {
            let event = EKEvent(eventStore: store)
            event.calendar = calendar
            event.title = e.title
            event.startDate = e.start
            event.endDate = e.end
            event.timeZone = SchoolTime.timeZone
            event.location = e.location.isEmpty ? nil : e.location
            event.notes = e.notes.isEmpty ? nil : e.notes
            event.url = URL(string: e.link)
            try store.save(event, span: .thisEvent, commit: false)
        }
        try store.commit()
        return events.count == 1 ? "Die Stunde wurde in den Kalender „\(calendar.title)“ übernommen."
                                 : "\(events.count) Stunden wurden in den Kalender „\(calendar.title)“ übernommen."
    }

    static func ics(_ events: [CalendarEvent], title: String) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: ";", with: "\\;")
                .replacingOccurrences(of: ",", with: "\\,")
                .replacingOccurrences(of: "\n", with: "\\n")
        }
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.timeZone = SchoolTime.timeZone
        local.dateFormat = "yyyyMMdd'T'HHmmss"
        let utc = DateFormatter()
        utc.locale = Locale(identifier: "en_US_POSIX")
        utc.timeZone = TimeZone(identifier: "UTC")
        utc.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let tz = SchoolTime.timeZone.identifier
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Stundenplan iOS//DE", "CALSCALE:GREGORIAN", "X-WR-CALNAME:\(esc(title))"]
        let stamp = utc.string(from: Date())
        for e in events {
            lines += ["BEGIN:VEVENT", "UID:\(e.uid)", "DTSTAMP:\(stamp)",
                      "DTSTART;TZID=\(tz):\(local.string(from: e.start))", "DTEND;TZID=\(tz):\(local.string(from: e.end))",
                      "SUMMARY:\(esc(e.title))", "LOCATION:\(esc(e.location))", "DESCRIPTION:\(esc(e.notes))"]
            if !e.link.isEmpty { lines.append("URL:\(e.link)") }
            lines.append("END:VEVENT")
        }
        lines.append("END:VCALENDAR")
        return lines.joined(separator: "\r\n")
    }
}

/// Kalenderdatei für ShareLink (Teilen-Blatt von iOS)
struct ICSDocument: Transferable {
    var title: String
    var events: [CalendarEvent]

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .calendarEvent) { doc in
            Data(CalendarExport.ics(doc.events, title: doc.title).utf8)
        }
        .suggestedFileName("Stundenplan.ics")
    }
}

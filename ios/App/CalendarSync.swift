import Foundation
import EventKit
import CoreGraphics

/// Hält den Stundenplan im iOS-Kalender aktuell (je Konto ein Ziel). Ziel ist entweder ein eigener Kalender
/// „Stundenplan“ in einem Konto nach Wahl (iCloud, Auf meinem iPhone …) oder ein bestehender Kalender
/// (z. B. Google). Die App erkennt ihre Termine an einer Markierung (URL `stundenplan://event/<Konto>` und
/// einer Zeile in den Notizen) und ändert oder löscht nur diese – andere Termine im Kalender bleiben unberührt.
/// Läuft nach jeder Aktualisierung, auch im Hintergrund. Nur Termine ab heute werden angepasst.
enum CalendarSync {
    static var isEnabled: Bool { AppGroup.defaults.bool(forKey: Settings.calendarSync) }

    static var hasAccess: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    /// Fragt nach Vollzugriff (nötig, um eigene Einträge wiederzufinden und zu ändern)
    static func requestAccess() async throws -> Bool {
        try await EKEventStore().requestFullAccessToEvents()
    }

    // MARK: - Gespeicherte Ziele

    /// Konto → Kalender-ID
    private static var calendarIDs: [String: String] {
        get { AppGroup.defaults.dictionary(forKey: Settings.calendarIDs) as? [String: String] ?? [:] }
        set { AppGroup.defaults.set(newValue, forKey: Settings.calendarIDs) }
    }

    /// Konto → Kalender wurde von der App angelegt (darf als Ganzes gelöscht werden)
    private static var owned: [String: Bool] {
        get { AppGroup.defaults.dictionary(forKey: "calendarOwned") as? [String: Bool] ?? [:] }
        set { AppGroup.defaults.set(newValue, forKey: "calendarOwned") }
    }

    /// Konto → gewünschtes Kalenderkonto (EKSource) für einen neuen Kalender
    private static var preferredSources: [String: String] {
        get { AppGroup.defaults.dictionary(forKey: "calendarSources") as? [String: String] ?? [:] }
        set { AppGroup.defaults.set(newValue, forKey: "calendarSources") }
    }

    /// Konto → Hinweis, falls iOS den Kalender nicht im gewünschten Konto anlegen konnte
    private static var notices: [String: String] {
        get { AppGroup.defaults.dictionary(forKey: "calendarNotices") as? [String: String] ?? [:] }
        set { AppGroup.defaults.set(newValue, forKey: "calendarNotices") }
    }

    /// Kalender, die vor der Markierung von der App angelegt wurden, gelten als eigene
    private static func isOwned(_ accountID: String) -> Bool {
        owned[accountID] ?? (calendarIDs[accountID] != nil)
    }

    static func calendarTitle(for account: Account, accountCount: Int) -> String {
        accountCount > 1 ? "Stundenplan – \(account.title)" : "Stundenplan"
    }

    // MARK: - Markierung

    private static func marker(_ accountID: String) -> URL? {
        URL(string: "stundenplan://event/\(accountID)")
    }

    /// Link des Termins: öffnet in der App den Tag und die Stunde
    static func link(_ accountID: String, date: String, start: String) -> URL? {
        var c = URLComponents()
        c.scheme = "stundenplan"
        c.host = "event"
        c.path = "/\(accountID)"
        c.queryItems = [URLQueryItem(name: "d", value: date), URLQueryItem(name: "t", value: start)]
        return c.url
    }

    private static func noteMarker(_ accountID: String) -> String {
        "— Stundenplan-App (\(accountID.prefix(8)))"
    }

    /// Termin gehört der App (für dieses Konto)?
    private static func isOurs(_ e: EKEvent, accountID: String, ownedCalendar: Bool) -> Bool {
        if let url = e.url?.absoluteString, url.hasPrefix("stundenplan://event/") {
            let base = marker(accountID)?.absoluteString ?? ""
            return url == base || url.hasPrefix(base + "?")
        }
        if let notes = e.notes, notes.contains(noteMarker(accountID)) { return true }
        // eigener Kalender aus früheren Versionen: dort stehen nur Termine der App
        return ownedCalendar
    }

    // MARK: - Ziel wählen

    /// Mögliche Konten für einen neuen Kalender „Stundenplan“
    static func sources() -> [EKSource] {
        guard hasAccess else { return [] }
        let store = EKEventStore()
        return store.sources
            .filter { [.local, .calDAV, .exchange, .mobileMe].contains($0.sourceType) }
            .filter { $0.sourceType == .local || !$0.calendars(for: .event).isEmpty }
            .sorted { rank($0) < rank($1) }
    }

    private static func rank(_ s: EKSource) -> Int {
        if s.title.lowercased().contains("icloud") { return 0 }
        if s.sourceType == .local { return 2 }
        return 1
    }

    static func sourceLabel(_ s: EKSource) -> String {
        s.sourceType == .local ? "Auf meinem iPhone" : s.title
    }

    /// Bestehende Kalender, in die geschrieben werden darf (ohne Abos/Geburtstage)
    static func writableCalendars() -> [EKCalendar] {
        guard hasAccess else { return [] }
        let ownIDs = Set(calendarIDs.filter { isOwned($0.key) }.values)
        return EKEventStore().calendars(for: .event)
            .filter { $0.allowsContentModifications && $0.type != .birthday && $0.type != .subscription && !ownIDs.contains($0.calendarIdentifier) }
            .sorted { ($0.source.title, $0.title) < ($1.source.title, $1.title) }
    }

    enum Target {
        /// eigener Kalender „Stundenplan“ im angegebenen Konto (nil = Standardkonto)
        case newCalendar(sourceID: String?)
        /// bestehender Kalender
        case existing(calendarID: String)
    }

    /// Aktuelles Ziel eines Kontos für die Anzeige, z. B. „iCloud – Stundenplan“
    static func targetDescription(accountID: String) -> String? {
        guard hasAccess, let id = calendarIDs[accountID], let cal = EKEventStore().calendar(withIdentifier: id) else { return nil }
        let source = cal.source.map(sourceLabel) ?? "?"
        return "\(source) – \(cal.title)"
    }

    /// Liegt der Kalender nur auf diesem iPhone?
    static func isLocalOnly(accountID: String) -> Bool {
        guard hasAccess, let id = calendarIDs[accountID], let cal = EKEventStore().calendar(withIdentifier: id) else { return false }
        return cal.source?.sourceType == .local
    }

    static func usesExistingCalendar(accountID: String) -> Bool {
        calendarIDs[accountID] != nil && !isOwned(accountID)
    }

    static func currentCalendarID(accountID: String) -> String? { calendarIDs[accountID] }

    static func notice(accountID: String) -> String? { notices[accountID] }

    /// Ziel ändern: Termine der App am alten Ziel entfernen, beim nächsten Abgleich ins neue schreiben
    static func setTarget(_ target: Target, accountID: String) {
        removeCalendar(accountID: accountID)
        var n = notices
        n[accountID] = nil
        notices = n
        switch target {
        case .newCalendar(let sourceID):
            var p = preferredSources
            p[accountID] = sourceID
            preferredSources = p
        case .existing(let calendarID):
            var ids = calendarIDs
            ids[accountID] = calendarID
            calendarIDs = ids
            var o = owned
            o[accountID] = false
            owned = o
        }
    }

    // MARK: - Kalender holen

    private static func calendar(for account: Account, store: EKEventStore) throws -> EKCalendar {
        let title = calendarTitle(for: account, accountCount: AccountStore.all().count)
        if let id = calendarIDs[account.id], let cal = store.calendar(withIdentifier: id) {
            if isOwned(account.id), cal.title != title, cal.allowsContentModifications {
                cal.title = title
                try? store.saveCalendar(cal, commit: true)
            }
            return cal
        }
        if calendarIDs[account.id] != nil && !isOwned(account.id) {
            throw AppError("Der gewählte Kalender existiert nicht mehr. Bitte in den Einstellungen ein neues Ziel wählen.")
        }
        // Neuer eigener Kalender – im gewählten Konto, sonst im Konto des Standardkalenders
        let cal = EKCalendar(for: .event, eventStore: store)
        cal.title = title
        cal.cgColor = CGColor(red: 0.20, green: 0.47, blue: 0.96, alpha: 1)
        let sources = store.sources
        let wanted = preferredSources[account.id].flatMap { id in sources.first { $0.sourceIdentifier == id } }
        cal.source = wanted
            ?? store.defaultCalendarForNewEvents?.source
            ?? sources.first(where: { $0.title.lowercased().contains("icloud") })
            ?? sources.first(where: { $0.sourceType == .local })
            ?? sources.first
        guard let chosen = cal.source else { throw AppError("Kein Kalenderkonto gefunden.") }
        var n = notices
        n[account.id] = nil
        do {
            try store.saveCalendar(cal, commit: true)
        } catch {
            // Manche Konten (z. B. Google, Exchange) erlauben keine neuen Kalender → auf dem iPhone anlegen
            guard let local = sources.first(where: { $0.sourceType == .local }), local != chosen else { throw error }
            cal.source = local
            try store.saveCalendar(cal, commit: true)
            n[account.id] = "„\(sourceLabel(chosen))“ erlaubt keine neuen Kalender. Der Kalender liegt deshalb nur auf diesem iPhone. Wähle stattdessen einen bestehenden Kalender dieses Kontos."
        }
        notices = n
        var ids = calendarIDs
        ids[account.id] = cal.calendarIdentifier
        calendarIDs = ids
        var o = owned
        o[account.id] = true
        owned = o
        return cal
    }

    // MARK: - Abgleich

    private struct Wanted: Hashable {
        var title: String
        var start: Date
        var end: Date
        var location: String
        var notes: String
        var link: URL? = nil

        var key: String { "\(title)|\(start.timeIntervalSince1970)|\(end.timeIntervalSince1970)|\(location)|\(notes)" }
    }

    private static func wanted(_ snapshot: Snapshot, accountID: String) -> [Wanted] {
        let ownTeacherPlan = snapshot.target.type == "TEACHER"
        return snapshot.days.flatMap(\.lessons).filter { !$0.isCancelled }.compactMap { l in
            guard let s = l.startDate, let e = l.endDate else { return nil }
            // Titel wie im Kalender lesbar: „Mathematik · MÜL“ (Lehrerplan: „Mathematik · 7b“)
            let who = ownTeacherPlan || l.teachers.isEmpty ? l.classes.prefix(4).joined(separator: ", ") : l.teacherText
            let base = [l.longTitle, who].filter { !$0.isEmpty }.joined(separator: " · ")
            let title = l.isExam ? "📝 \(l.examShortLabel): \(base)" : base
            var notes: [String] = []
            if !l.teachers.isEmpty {
                let names = l.teacherNames ?? []
                let list = l.teachers.enumerated().map { i, short in
                    i < names.count && names[i] != short ? "\(names[i]) (\(short))" : short
                }
                notes.append((l.teachers.count == 1 ? "Lehrkraft: " : "Lehrkräfte: ") + list.joined(separator: ", "))
            }
            if !l.classes.isEmpty && !ownTeacherPlan { notes.append("Klasse: " + l.classes.prefix(6).joined(separator: ", ")) }
            if l.hasSubstitute { notes.append("Vertretung (statt \(l.oldTeachers.joined(separator: ", ")))") }
            if l.hasRoomChange { notes.append("Raumänderung (statt \(l.oldRooms.joined(separator: ", ")))") }
            if !l.text.isEmpty { notes.append(l.text) }
            notes.append(noteMarker(accountID))
            return Wanted(title: title, start: s, end: e, location: l.roomText, notes: notes.joined(separator: "\n"),
                          link: link(accountID, date: l.date, start: l.start))
        }
    }

    /// Kalender eines Kontos an den Schnappschuss angleichen. Gibt die Zahl der Änderungen zurück.
    @discardableResult
    static func sync(_ snapshot: Snapshot, account: Account) throws -> Int {
        guard isEnabled, hasAccess else { return 0 }
        let store = EKEventStore()
        let cal = try calendar(for: account, store: store)
        let ownedCal = isOwned(account.id)
        let today = Calendar.current.startOfDay(for: Date())
        let lastDay = snapshot.days.map(\.date).max() ?? SchoolTime.dayString(Date())
        guard let endDay = SchoolTime.date(lastDay, "23:59") else { return 0 }
        let predicate = store.predicateForEvents(withStart: today, end: endDay, calendars: [cal])
        var existing: [String: [EKEvent]] = [:]
        for e in store.events(matching: predicate) where e.startDate >= today && isOurs(e, accountID: account.id, ownedCalendar: ownedCal) {
            let w = Wanted(title: e.title ?? "", start: e.startDate, end: e.endDate,
                           location: e.location ?? "", notes: e.notes ?? "")
            existing[w.key, default: []].append(e)
        }
        var changes = 0
        for w in wanted(snapshot, accountID: account.id) {
            if var list = existing[w.key], !list.isEmpty {
                let kept = list.removeFirst()
                existing[w.key] = list
                // Markierung nachtragen (Termine älterer Versionen)
                // Link nachtragen bzw. aktualisieren (ältere Termine: ohne Tag und Stunde)
                if let url = w.link, kept.url != url {
                    kept.url = url
                    try? store.save(kept, span: .thisEvent, commit: false)
                }
                continue
            }
            let event = EKEvent(eventStore: store)
            event.calendar = cal
            event.title = w.title
            event.startDate = w.start
            event.endDate = w.end
            event.timeZone = SchoolTime.timeZone
            event.location = w.location.isEmpty ? nil : w.location
            event.notes = w.notes
            event.url = w.link ?? marker(account.id)
            try store.save(event, span: .thisEvent, commit: false)
            changes += 1
        }
        for e in existing.values.flatMap({ $0 }) {
            try store.remove(e, span: .thisEvent, commit: false)
            changes += 1
        }
        try store.commit()
        return changes
    }

    /// Ziel eines Kontos aufgeben: eigenen Kalender löschen bzw. im bestehenden Kalender nur die Termine der App
    static func removeCalendar(accountID: String) {
        var ids = calendarIDs
        guard let id = ids[accountID] else { return }
        if hasAccess {
            let store = EKEventStore()
            if let cal = store.calendar(withIdentifier: id) {
                if isOwned(accountID) {
                    try? store.removeCalendar(cal, commit: true)
                } else {
                    // nur eigene Termine entfernen (ein Jahr zurück bis zwei Jahre voraus)
                    let from = Calendar.current.date(byAdding: .year, value: -1, to: Date()) ?? Date()
                    let to = Calendar.current.date(byAdding: .year, value: 2, to: Date()) ?? Date()
                    var cursor = from
                    // EventKit sucht höchstens 4 Jahre auf einmal – in Jahresschritten
                    while cursor < to {
                        let next = min(Calendar.current.date(byAdding: .year, value: 1, to: cursor) ?? to, to)
                        let predicate = store.predicateForEvents(withStart: cursor, end: next, calendars: [cal])
                        for e in store.events(matching: predicate) where isOurs(e, accountID: accountID, ownedCalendar: false) {
                            try? store.remove(e, span: .thisEvent, commit: false)
                        }
                        cursor = next
                    }
                    try? store.commit()
                }
            }
        }
        ids[accountID] = nil
        calendarIDs = ids
        var o = owned
        o[accountID] = nil
        owned = o
    }

    static func removeAll() {
        for id in calendarIDs.keys { removeCalendar(accountID: id) }
    }
}

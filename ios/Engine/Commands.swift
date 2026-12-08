import Foundation

// Einstieg der Engine: Befehle der Oberfläche, Ergebnisse als JSON (Formen in Models.swift und
// Shared/Snapshot.swift).
//
//   schools     { term }                                   Schulsuche
//   login       { mode, server, school, user, password, otp, qr }   → { creds, profile }
//   profile     { creds, refresh }                         Benutzerdaten, Zeitraster, Ferien
//   myTimetable { creds, start, end, childKey }            eigener Plan (bzw. Kind/Klasse)
//   timetable   { creds, type, key, start, end }           Plan einer Lehrkraft/Klasse/…
//   overview    { creds, type, date }                      alle Lehrkräfte bzw. Räume eines Tages
//   freeRooms   { creds, start, end }                      freie Räume (JJJJ-MM-TTTHH:MM)
//   period      { creds, ids }                             Lehrstoff/Hausaufgaben zu Stunden
//   messages    { creds, date }                            Nachrichten des Tages
//   catalog     { creds, refresh }                         Lehrkräfte, Klassen, Räume, Fächer, Schüler
//   snapshot    { creds, days }                            kompakter eigener Plan (Widgets/Mitteilungen)
//   whereIs     { creds, query, date, time }               Satz für Siri
//   links       { creds }                                  Links/Anwendungen der Schule (z. B. Klassengeld)
//   openLink    { creds, url }                             Link mit Anmeldung (SSO) → { url }
//   changePassword { creds, current, next }                Passwort ändern → { ok, creds }
//   roomAfter   { creds, date, rooms, after, periodIds }   Wer hat danach noch Unterricht im Raum? → { rooms }
//   chairs      { creds, start, end }                      Eigene Stunden, nach denen ein Raum frei bleibt
//   upcomingExams { creds, days }                         anstehende Klassen-/Kursarbeiten des eigenen Plans
//   diagnoseTeachers { creds, date }                       Fehlersuche: Lehrkräfte im eigenen Plan → { text }
//   logout      { creds? }                                 Zwischenspeicher verwerfen

@EngineActor
final class EngineCore {
    static let shared = EngineCore()

    /// Netzwerkzugang (die App erlaubt im Debug-Build zusätzlich den Demo-Server auf 127.0.0.1)
    var transport: HTTPTransport = URLSessionTransport()

    // Eine Sitzung je Konto (mehrere Konten/Schulen), höchstens 4, älteste fliegt raus
    private var sessions: [(key: String, service: UntisService, at: Date)] = []

    init() {}

    /// Führt einen Befehl aus und liefert das Ergebnis als JSON-Daten.
    func run(_ command: String, _ args: JSON) async throws -> Data {
        let enc = JSONEncoder()
        func out<T: Encodable>(_ v: T) throws -> Data { try enc.encode(v) }
        switch command {
        case "schools": return try out(try await schools(args))
        case "login": return try out(try await login(args))
        case "profile": return try out(try await profile(args))
        case "myTimetable": return try out(try await myTimetable(args))
        case "timetable": return try out(try await timetable(args))
        case "overview": return try out(try await overview(args))
        case "freeRooms": return try out(try await freeRooms(args))
        case "period": return try out(try await period(args))
        case "messages": return try out(try await messages(args))
        case "catalog": return try out(try await catalog(args))
        case "snapshot": return try out(try await snapshot(args))
        case "whereIs": return try out(try await whereIs(args))
        case "links": return try out(try await links(args))
        case "openLink": return try out(try await openLink(args))
        case "changePassword": return try out(try await changePassword(args))
        case "roomAfter": return try out(try await roomAfter(args))
        case "chairs": return try out(try await chairs(args))
        case "upcomingExams": return try out(try await upcomingExams(args))
        case "diagnoseTeachers": return try out(try await diagnoseTeachers(args))
        case "logout": return try out(logout(args))
        default: throw UntisError("Unbekannter Befehl \(command)", kind: "error")
        }
    }

    func reset() { sessions.removeAll() }

    // MARK: Sitzungen

    private func sessionKey(_ creds: JSON) -> String {
        JSON.array([creds["server"], creds["school"], creds["user"], creds["secret"]]).serialized
    }

    func service(_ creds: JSON, refresh: Bool = false) async throws -> UntisService {
        guard creds["server"].truthy, creds["school"].truthy else { throw UntisError("Nicht angemeldet", kind: "session") }
        let key = sessionKey(creds)
        if !refresh, let i = sessions.firstIndex(where: { $0.key == key }), Date().timeIntervalSince(sessions[i].at) < 6 * 3600 {
            let hit = sessions.remove(at: i)
            sessions.append(hit)
            return hit.service
        }
        let client = try UntisClient(server: creds["server"].str, school: creds["school"].str, user: creds["user"].string,
                                     secret: creds["secret"].string, transport: transport)
        let service = UntisService(client: client)
        try await service.initialize()
        sessions.removeAll { $0.key == key }
        sessions.append((key, service, Date()))
        while sessions.count > 4 { sessions.removeFirst() }
        return service
    }

    // MARK: Befehle

    private func schools(_ a: JSON) async throws -> [School] {
        let list = try await searchSchools(a["term"].str, transport: transport, url: a["url"].nonEmpty ?? schoolSearchURL)
        return list.map { School(displayName: $0.displayName, loginName: $0.loginName, address: $0.address, server: $0.server) }
    }

    private func login(_ a: JSON) async throws -> LoginResult {
        let mode = a["mode"].nonEmpty ?? "password"
        var creds: JSON
        if mode == "qr" {
            let q = try parseQrLink(a["qr"].string)
            creds = ["server": .string(q.server), "school": .string(q.school), "user": .string(q.user), "secret": .string(q.secret)]
        } else if mode == "anonymous" {
            creds = ["server": a["server"], "school": a["school"], "user": nil, "secret": nil]
        } else {
            guard let user = a["user"].nonEmpty else { throw UntisError("Benutzername fehlt", kind: "input") }
            guard let password = a["password"].nonEmpty else { throw UntisError("Passwort fehlt", kind: "input") }
            let c = try UntisClient(server: a["server"].str, school: a["school"].str, user: user, secret: nil, transport: transport)
            let secret = try await c.fetchSharedSecret(password, twoFactorToken: a["otp"].nonEmpty)
            creds = ["server": .string(c.server), "school": a["school"], "user": .string(user), "secret": .string(secret)]
        }
        if !creds["server"].truthy || !creds["school"].truthy { throw UntisError("Schule fehlt", kind: "input") }
        let s = try await service(creds, refresh: true)
        let c = s.client
        return LoginResult(creds: Creds(server: c.server, school: c.school, user: c.anonymous ? nil : c.user, secret: c.secret), profile: uiProfile(s))
    }

    private func profile(_ a: JSON) async throws -> Profile {
        let refresh = a["refresh"].truthy
        let s = try await service(a["creds"], refresh: refresh)
        if refresh { s.clearCache() }
        return uiProfile(s)
    }

    private func myTimetable(_ a: JSON) async throws -> Timetable {
        let s = try await service(a["creds"])
        let p = s.profile()
        var target = myTarget(p.me)
        if let childKey = a["childKey"].nonEmpty, let id = parseKey(childKey).id {
            target = Target(type: "STUDENT", id: id, my: false, label: "")
        }
        guard let target else { throw UntisError("Für dieses Konto ist kein eigener Stundenplan hinterlegt.", kind: "no_target") }
        let start = a["start"].str, end = a["end"].str
        let tt = try await s.timetable(.init(type: target.type, id: target.id, start: start, end: end, my: target.my))
        await markExams(s, tt, target, start, end)
        return uiTimetable(tt, p, target.type)
    }

    private func timetable(_ a: JSON) async throws -> Timetable {
        let s = try await service(a["creds"])
        let k = parseKey(a["key"].str)
        let type = a["type"].str.uppercased()
        let tt = try await s.timetable(.init(type: type, id: k.id, short: k.short, start: a["start"].str, end: a["end"].str))
        return uiTimetable(tt, s.profile(), type)
    }

    private func overview(_ a: JSON) async throws -> Overview {
        let s = try await service(a["creds"])
        let type = (a["type"].nonEmpty ?? "TEACHER").uppercased()
        let d = a["date"].nonEmpty ?? Dates.today()
        let ov = try await s.overview(type: type, start: d, end: d)
        return Overview(source: ov.source, notice: ov.notice ?? "", items: ov.resources.map { r in
            OverviewItem(resource: ref(r.resource, type), lessons: r.lessons.filter { $0.date == d }.map(uiLesson).stableSorted { $0.start < $1.start })
        })
    }

    private func freeRooms(_ a: JSON) async throws -> FreeRooms {
        let s = try await service(a["creds"])
        let r = try await s.freeRooms(a["start"].str, a["end"].str)
        return FreeRooms(source: r.source, notice: r.notice ?? "", rooms: r.rooms.map { x in
            FreeRoom(type: "ROOM", key: resKey(x.id, x.short), id: x.id, short: x.short, long: x.long,
                     display: [x.display, x.long, x.short].first { !$0.isEmpty } ?? "", state: "regular", replaced: "",
                     building: x.building ?? "", capacity: x.capacity)
        })
    }

    struct PeriodResult: Encodable { var details: [PeriodDetail] }

    private func period(_ a: JSON) async throws -> PeriodResult {
        let s = try await service(a["creds"])
        let list = Array(a["ids"].array.map(\.str).filter { Pattern("^\\d+$").test($0) }.compactMap { Int($0) }.prefix(50))
        if list.isEmpty { return PeriodResult(details: []) }
        let det = try await s.periodDetails(list)
        return PeriodResult(details: det.map { id, d in
            PeriodDetail(id: Int(id) ?? 0, topic: d["topic"]["text"].str, info: d["text"]["info"].str,
                         homework: d["homeWorks"].array.map { Homework(text: $0["text"].str, due: $0["endDate"].str.slice(0, 10)) })
        })
    }

    struct MessagesResult: Encodable { var messages: [DayMessage] }

    private func messages(_ a: JSON) async throws -> MessagesResult {
        let s = try await service(a["creds"])
        let list = try await s.messagesOfDay(a["date"].nonEmpty ?? Dates.today())
        return MessagesResult(messages: list.map { DayMessage(subject: plainText($0.subject), body: plainText($0.body)) })
    }

    private func catalog(_ a: JSON) async throws -> Catalog {
        let s = try await service(a["creds"])
        let entries = try await s.catalog(refresh: a["refresh"].truthy).entries
        let list = entries.filter { ["TEACHER", "CLASS", "ROOM", "SUBJECT", "STUDENT"].contains($0.type) }
        // Gleiche Kürzel mehrfach (z. B. Kurs „ML1“ in jeder MSS-Stufe): Abteilung anhängen, damit man sie unterscheiden kann
        var count: [String: Int] = [:]
        for e in list { count["\(e.type)|\(e.short.lowercased())", default: 0] += 1 }
        return Catalog(entries: list.map { e in
            let dup = (count["\(e.type)|\(e.short.lowercased())"] ?? 0) > 1
            let deps = dup ? (e.departments ?? []).filter { !$0.isEmpty }.joined(separator: ", ") : ""
            let long = deps.isEmpty ? e.long : "\(e.long.isEmpty ? e.display : e.long) · \(deps)"
            return CatalogEntry(type: e.type, key: resKey(e.id, e.short), short: e.short, long: long, display: e.display.isEmpty ? e.short : e.display)
        })
    }

    private func snapshot(_ a: JSON) async throws -> Snapshot {
        let creds = a["creds"]
        let s = try await service(creds)
        let p = s.profile()
        guard let target = myTarget(p.me) else { throw UntisError("Für dieses Konto ist kein eigener Stundenplan hinterlegt.", kind: "no_target") }
        let start = Dates.today()
        let days = a["days"].int ?? 7
        let end = Dates.addDays(start, max(1, min(14, days)) - 1)
        let tt = try await s.timetable(.init(type: target.type, id: target.id, start: start, end: end, my: target.my))
        await markExams(s, tt, target, start, end)
        let units = p.timeGrid.first { !$0.units.isEmpty }?.units ?? []
        let school = p.me?.schoolName.nonEmptyOr(nil) ?? creds["school"].str
        let user = p.me?.displayName.nonEmptyOr(nil) ?? creds["user"].nonEmpty ?? ""
        return Snapshot(
            version: 1, generatedAt: isoTimestamp(), school: school, user: user,
            target: SnapshotTarget(type: target.type, id: String(target.id), label: target.label),
            source: tt.source,
            timeGrid: units.map { SnapshotTimeUnit(label: $0.label, start: $0.start, end: $0.end) },
            days: tt.days.map { d in
                let h = holidayOf(d, p)
                return SnapshotDay(date: d.date, holiday: h.isEmpty ? nil : h,
                                   lessons: mergeExamBlocks(d.lessons).map(mini).stableSorted { $0.start < $1.start })
            }
        )
    }

    struct WhereIsTeacher: Encodable { var key: String; var short: String; var display: String }
    struct WhereIsResult: Encodable {
        var found: Bool
        var teacher: WhereIsTeacher?
        var date: String?
        var status: String?
        var current: SnapshotLesson?
        var next: SnapshotLesson?
        var source: String?
        var sentence: String
    }

    private func whereIs(_ a: JSON) async throws -> WhereIsResult {
        let s = try await service(a["creds"])
        let entries = try await s.catalog().entries
        let query = a["query"].str
        let q = query.trimmed.lowercased()
        func score(_ e: CatEntry) -> Int {
            let f = [e.short, e.long, e.display].map { $0.lowercased() }
            if f[0] == q { return 4 }
            if f.contains(q) { return 3 }
            if f.contains(where: { $0.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init).contains(q) }) { return 2 }
            if f.contains(where: { $0.contains(q) }) { return 1 }
            return 0
        }
        let best = entries.filter { $0.type == "TEACHER" }.map { ($0, score($0)) }.filter { $0.1 > 0 }.stableSorted { $0.1 > $1.1 }.first?.0
        guard let best else { return WhereIsResult(found: false, sentence: "Ich habe keine Lehrkraft „\(query)“ gefunden.") }
        let d = a["date"].nonEmpty ?? Dates.today()
        let tt = try await s.timetable(.init(type: "TEACHER", id: best.id, short: best.id == nil ? best.short : nil, start: d, end: d))
        let lessons = tt.days.flatMap(\.lessons).filter { $0.date == d && $0.status != "CANCELLED" }.stableSorted { $0.start < $1.start }
        let now = a["time"].nonEmpty.map(toMinutes) ?? Dates.nowMinutes()
        let cur = lessons.first { toMinutes($0.start) <= now && now < toMinutes($0.end) }
        let next = lessons.first { toMinutes($0.start) > now }
        let prev = lessons.reversed().first { toMinutes($0.end) <= now }
        let who = !best.long.isEmpty && best.long != best.short ? "\(best.short) (\(best.long))" : (best.short.isEmpty ? best.display : best.short)
        func whereText(_ l: RawLesson) -> String {
            let m = mini(l)
            let room = m.rooms.isEmpty ? "" : "in \(m.rooms.joined(separator: ", "))"
            let info = [m.classes.prefix(3).joined(separator: ", "), m.subject].filter { !$0.isEmpty }.joined(separator: ", ")
            return [room, info.isEmpty ? "" : "(\(info))"].filter { !$0.isEmpty }.joined(separator: " ")
        }
        var status: String
        var sentence: String
        if let cur {
            status = "busy"
            sentence = "\(who) ist bis \(cur.end) \(whereText(cur))."
        } else if let next, prev != nil {
            status = "free"
            sentence = "\(who) hat gerade frei. Nächste Stunde ab \(next.start) \(whereText(next))."
        } else if let next {
            status = "notyet"
            sentence = "\(who) hat erst ab \(next.start) Unterricht, \(whereText(next))."
        } else if let prev {
            status = "done"
            sentence = "\(who) hat heute keinen Unterricht mehr (zuletzt bis \(prev.end))."
        } else {
            status = "none"
            sentence = "\(who) hat an diesem Tag keinen Unterricht."
        }
        if tt.source == "derived" { sentence += " (aus den Klassenplänen ermittelt)" }
        return WhereIsResult(found: true, teacher: WhereIsTeacher(key: resKey(best.id, best.short), short: best.short, display: best.display.isEmpty ? best.short : best.display),
                             date: d, status: status, current: cur.map(mini), next: next.map(mini), source: tt.source, sentence: sentence)
    }

    private func links(_ a: JSON) async throws -> SchoolLinks {
        let s = try await service(a["creds"])
        if s.client.anonymous { throw UntisError("Links der Schule gibt es nur mit Anmeldung.", kind: "anonymous") }
        let home = try await s.client.home()
        let list = home["integrationsSection"].array
        let keys = home.keys
        return SchoolLinks(
            schoolName: home["schoolName"].str,
            // Für die Fehlersuche, falls nichts kommt: welche Felder die Antwort hatte
            info: list.isEmpty ? "Antwort von WebUntis ohne Links (Felder: \(keys.isEmpty ? "keine" : keys.joined(separator: ", ")))." : "",
            // Manche Schulen liefern keine oder doppelte IDs → in der App eindeutige Nummer je Eintrag
            links: list.enumerated().map { i, x in
                let type = (x["type"].nonEmpty ?? "WEB").uppercased()
                let icon = x["iconName"].str
                let url = x["url"].str.trimmed
                let isMoney = Pattern("klassengeld|classmoney|class.?money", ignoreCase: true).test("\(icon) \(x["name"].str) \(url)")
                return SchoolLink(
                    id: i + 1, name: x["name"].str, icon: icon, url: url, type: type, appId: x["appId"].str,
                    // WEB → Anmeldelink mit redirect_uri = url (auch relativ); APP → nur über die URL, falls vorhanden
                    usable: isLinkTarget(url),
                    kind: isMoney ? "classMoney" : type == "APP" ? "app" : "web"
                )
            }
        )
    }

    struct URLResult: Encodable { var url: String }

    private func openLink(_ a: JSON) async throws -> URLResult {
        let s = try await service(a["creds"])
        let target = a["url"].str.trimmed
        if !isLinkTarget(target) { throw UntisError("Ungültiger Link", kind: "input") }
        return URLResult(url: try await s.client.platformLink(target))
    }

    struct PasswordResult: Encodable { var ok: Bool; var creds: Creds }

    private func changePassword(_ a: JSON) async throws -> PasswordResult {
        guard let current = a["current"].nonEmpty, let next = a["next"].nonEmpty else {
            throw UntisError("Bitte beide Passwörter eingeben.", kind: "input")
        }
        let s = try await service(a["creds"])
        let c = s.client
        if c.anonymous { throw UntisError("Ohne Anmeldung gibt es kein Passwort.", kind: "anonymous") }
        do {
            try await c.changePassword(current: current, new: next)
        } catch {
            let u = error as? UntisError
            let type = u.map { $0.data["type"].or($0.data["errorType"]).str } ?? ""
            let known = [
                "PASSWORD_CHANGE_NOT_ALLOWED": "Die Schule erlaubt keine Passwortänderung in der App.",
                "NO_VALID_USER_PROFILE_EMAIL": "Im Profil ist keine gültige E-Mail-Adresse hinterlegt.",
                "UNKNOWN_USERNAME": "Benutzername unbekannt.",
            ]
            let msg = known[type] ?? (errMsg(error).isEmpty ? "Passwort nicht geändert" : errMsg(error))
            throw UntisError(msg, kind: !type.isEmpty ? type : (u?.kind ?? "error"))
        }
        // Der App-Schlüssel bleibt normalerweise gültig. Falls nicht: mit dem neuen Passwort neu holen.
        var creds = Creds(server: c.server, school: c.school, user: c.user, secret: c.secret)
        func json(_ c: Creds) -> JSON { ["server": .string(c.server), "school": .string(c.school), "user": JSON(c.user), "secret": JSON(c.secret)] }
        do {
            _ = try await service(json(creds), refresh: true)
        } catch {
            let fresh = try UntisClient(server: creds.server, school: creds.school, user: creds.user, secret: nil, transport: transport)
            creds.secret = try await fresh.fetchSharedSecret(next)
            _ = try await service(json(creds), refresh: true)
        }
        return PasswordResult(ok: true, creds: creds)
    }

    struct RoomAfterResult: Encodable { var rooms: [RoomAfter] }

    /// „Stühle hochstellen?“ – Folgt am selben Tag noch Unterricht in diesen Räumen nach der Uhrzeit?
    /// Raumplan per REST, sonst aus den Klassen-/Stufenplänen zusammengesetzt.
    private func roomAfter(_ a: JSON) async throws -> RoomAfterResult {
        let s = try await service(a["creds"])
        var out: [RoomAfter] = []
        let own = a["periodIds"].array.compactMap(\.int)
        for short in a["rooms"].array.map(\.str).filter({ !$0.isEmpty }).prefix(4) {
            let next = try await nextInRoom(s, short, a["date"].str, a["after"].str, own)
            out.append(RoomAfter(room: short, last: next.lesson == nil, next: next.lesson.map(mini), source: next.source))
        }
        return RoomAfterResult(rooms: out)
    }

    struct ChairsResult: Encodable { var lessons: [ChairLesson] }

    /// Eigene Stunden im Zeitraum, nach denen der Raum am selben Tag frei bleibt (für Anzeige und Erinnerung)
    private func chairs(_ a: JSON) async throws -> ChairsResult {
        let s = try await service(a["creds"])
        guard let target = myTarget(s.profile().me) else { return ChairsResult(lessons: []) }
        let tt = try await s.timetable(.init(type: target.type, id: target.id, start: a["start"].str, end: a["end"].str, my: target.my))
        let lessons = tt.days.flatMap(\.lessons).filter { $0.status != "CANCELLED" && $0.type != "BREAK_SUPERVISION" }
        var out: [ChairLesson] = []
        for l in lessons {
            let rooms = names(l.rooms)
            if rooms.isEmpty { continue }
            // nur die jeweils letzte eigene Stunde des Tages in diesem Raum ist interessant
            let laterOwn = lessons.contains { o in o !== l && o.date == l.date && o.start >= l.end && names(o.rooms).contains { rooms.contains($0) } }
            if laterOwn { continue }
            var free: [String] = []
            for room in rooms {
                let next = try await nextInRoom(s, room, l.date, l.end, l.periodIds)
                if next.lesson == nil { free.append(room) }
            }
            if !free.isEmpty {
                let m = mini(l)
                out.append(ChairLesson(date: l.date, start: l.start, end: l.end, rooms: free, subject: m.subjectLong.isEmpty ? m.subject : m.subjectLong, key: l.key))
            }
        }
        return ChairsResult(lessons: out)
    }

    struct ExamsResult: Encodable { var exams: [Lesson] }

    /// Anstehende Klassen-/Kursarbeiten im eigenen Plan (Standard: 6 Wochen)
    private func upcomingExams(_ a: JSON) async throws -> ExamsResult {
        let s = try await service(a["creds"])
        guard let target = myTarget(s.profile().me) else { return ExamsResult(exams: []) }
        let start = Dates.today()
        let end = Dates.addDays(start, max(1, min(42, a["days"].int ?? 42)) - 1)
        let tt = try await s.timetable(.init(type: target.type, id: target.id, start: start, end: end, my: target.my))
        await markExams(s, tt, target, start, end)
        let exams = tt.days.flatMap { mergeExamBlocks($0.lessons) }.filter { $0.status != "CANCELLED" && !examLabel($0).isEmpty }.map(uiLesson)
        return ExamsResult(exams: exams)
    }

    struct TextResult: Encodable { var text: String }

    /// Fehlersuche: Wie werden die Lehrkräfte im eigenen Plan ergänzt? Bericht als Text zum Kopieren.
    private func diagnoseTeachers(_ a: JSON) async throws -> TextResult {
        let s = try await service(a["creds"])
        let c = s.client
        let p = s.profile()
        let target = myTarget(p.me)
        var lines: [String] = []
        let host = URLComponents(string: c.server).map { comp in "\(comp.host ?? c.server)\(comp.port.map { ":\($0)" } ?? "")" } ?? c.server
        lines.append("Stundenplan – Fehlersuche Lehrkräfte (\(isoTimestamp().slice(0, 16).replacingOccurrences(of: "T", with: " ")) UTC)")
        lines.append("Schule: \(c.school) · Server: \(host)")
        let plan = target.map { "\($0.type) #\($0.id)\($0.my ? " (eigener)" : "")" } ?? "keiner"
        lines.append("Konto: \(p.me?.type ?? "?") #\(p.me?.id.map(String.init) ?? "?") · klassenIds [\((p.me?.klassenIds ?? []).map(String.init).joined(separator: ","))] · Plan: \(plan)")
        guard let target else { return TextResult(text: lines.joined(separator: "\n")) }
        // Woche des Tages, am Wochenende die nächste
        let day = a["date"].nonEmpty ?? Dates.today()
        let mon = Dates.weekdayIndex(day) >= 5 ? Dates.addDays(Dates.mondayOf(day), 7) : Dates.mondayOf(day)
        let end = Dates.addDays(mon, 4)
        lines.append("Woche: \(mon) bis \(end)")
        lines.append("")
        s.trace = []
        do {
            let tt = try await s.timetableUncached(.init(type: target.type, id: target.id, start: mon, end: end, my: target.my))
            lines += s.trace ?? []
            lines.append("Quelle des Plans: \(tt.source)\(tt.attempts.isEmpty ? "" : " (Versuche: \(tt.attempts.joined(separator: " | ")))")")
            lines.append("REST: \(c.restDisabledReason.map { "aus (\($0))" } ?? "an") · nur ein Plan je Anfrage: \(c.restSingleOnly ? "ja" : "nein")")
            if let n = tt.notice { lines.append("Hinweis im Plan: \(n)") }
        } catch {
            lines += s.trace ?? []
            lines.append("Fehler beim Laden: \(errMsg(error))")
        }
        s.trace = nil
        // Rohdaten (gekürzt): so liefert WebUntis eine Stunde im eigenen Plan und im Plan der ersten Klasse
        func sample(_ label: String, _ type: String, _ id: Int, _ timetableType: String) async {
            do {
                let raw = try await c.timetableEntries(start: mon, end: end, resourceType: type, resources: [id], timetableType: timetableType)
                let days = raw["days"].array
                let day1 = days.first { !$0["gridEntries"].array.isEmpty }
                lines.append("")
                lines.append("Rohdaten \(label) (\(day1?["date"].nonEmpty ?? "–"), Status \(day1?["status"].nonEmpty ?? "–")):")
                for e in (day1?["gridEntries"].array ?? []).prefix(2) { lines.append(e.serialized.slice(0, 1400)) }
                if day1 == nil {
                    let st = days.map { $0["status"].str }.joined(separator: ",")
                    lines.append("keine Einträge (\(st.isEmpty ? "keine Tage" : st))")
                }
            } catch {
                lines.append("")
                lines.append("Rohdaten \(label): nicht abrufbar – \(errMsg(error))")
            }
        }
        await sample("eigener Plan", target.type, target.id, target.my ? "MY_TIMETABLE" : "STANDARD")
        if let cls = s.lastTeacherClasses.first { await sample("Klasse #\(cls)", "CLASS", cls, "STANDARD") }
        return TextResult(text: lines.joined(separator: "\n"))
    }

    struct OKResult: Encodable { var ok: Bool }

    private func logout(_ a: JSON) -> OKResult {
        if a["creds"].truthy {
            let key = sessionKey(a["creds"])
            sessions.removeAll { $0.key == key }
        } else {
            sessions.removeAll()
        }
        return OKResult(ok: true)
    }

    // MARK: Hilfen

    /// Nächste Stunde im Raum am selben Tag ab einer Uhrzeit (ohne Entfall und ohne die eigene Stunde)
    private func nextInRoom(_ s: UntisService, _ short: String, _ date: String, _ after: String, _ ownPeriodIds: [Int]) async throws -> (lesson: RawLesson?, source: String) {
        let entries = (try? await s.catalog().entries) ?? []
        let e = entries.first { $0.type == "ROOM" && $0.short.lowercased() == short.lowercased() }
        let tt = try await s.timetable(.init(type: "ROOM", id: e?.id, short: e?.id == nil ? short : nil, start: date, end: date))
        let own = Set(ownPeriodIds)
        let lesson = tt.days.flatMap(\.lessons)
            .filter { $0.date == date && $0.status != "CANCELLED" && $0.start >= after && own.isDisjoint(with: $0.periodIds) }
            .stableSorted { $0.start < $1.start }.first
        return (lesson, tt.source)
    }
}

// MARK: - Ziel des eigenen Plans

struct Target {
    var type: String
    var id: Int
    var my: Bool
    var label: String
}

/// Eigener Plan: Ziel des angemeldeten Kontos
func myTarget(_ me: Me?) -> Target? {
    guard let me else { return nil }
    if let type = me.type, let id = me.id, ["STUDENT", "TEACHER", "CLASS"].contains(type) {
        return Target(type: type, id: id, my: true, label: me.displayName)
    }
    if let child = me.children.first, let id = child.id { return Target(type: "STUDENT", id: id, my: false, label: child.display) }
    if let k = me.klassenIds.first { return Target(type: "CLASS", id: k, my: false, label: "Meine Klasse") }
    return nil
}

func resKey(_ id: Int?, _ short: String) -> String {
    id.map { "i:\($0)" } ?? "n:\(short.uriComponentEncoded)"
}

func parseKey(_ key: String) -> (id: Int?, short: String?) {
    if key.hasPrefix("i:") { return (Int(key.dropFirst(2)), nil) }
    if key.hasPrefix("n:") { return (nil, String(key.dropFirst(2)).uriComponentDecoded) }
    return Pattern("^\\d+$").test(key) ? (Int(key), nil) : (nil, key)
}

/// Ziel eines Schul-Links: http(s)-Adresse oder Pfad auf dem WebUntis-Server (kein javascript: o. Ä.)
func isLinkTarget(_ u: String) -> Bool {
    Pattern("^https?://", ignoreCase: true).test(u) || (Pattern("^/(?!/)").test(u) && !Pattern("\\s").test(u))
}

/// HTML aus WebUntis-Mitteilungen als Klartext: Umbrüche erhalten, Tags entfernen, Entities auflösen
func plainText(_ html: String) -> String {
    let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "auml": "ä", "ouml": "ö", "uuml": "ü",
                 "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß", "euro": "€", "ndash": "–", "mdash": "—", "bdquo": "„", "ldquo": "“", "rdquo": "”"]
    var s = Pattern("<\\s*br\\s*/?\\s*>", ignoreCase: true).replace(html, with: "\n")
    s = Pattern("<\\s*/\\s*(p|div|li|tr|h[1-6])\\s*>", ignoreCase: true).replace(s, with: "\n")
    s = Pattern("<\\s*li[^>]*>", ignoreCase: true).replace(s, with: "• ")
    s = Pattern("<[^>]*>").replace(s, with: "")
    s = Pattern("&(#x?[0-9a-f]+|[a-z]+);", ignoreCase: true).replace(s) { g in
        let m = g[0] ?? ""
        guard let e = g[1] else { return m }
        if e.hasPrefix("#") {
            let hex = e.dropFirst().first.map { $0 == "x" || $0 == "X" } ?? false
            let n = hex ? Int(e.dropFirst(2), radix: 16) : Int(e.dropFirst())
            if let n, let u = Unicode.Scalar(n) { return String(Character(u)) }
            return m
        }
        return named[e] ?? m
    }
    s = Pattern("[ \\t]+\\n").replace(s, with: "\n")
    s = Pattern("\\n{3,}").replace(s, with: "\n\n")
    return s.trimmed
}

// MARK: - Klassen-/Kursarbeiten

private let examWords = Pattern("(klassenarbeit|kursarbeit|klausur|lernkontrolle|leistungsnachweis|schulaufgabe|nachschreibe?termin|nachschreiben)", ignoreCase: true)

/// Bezeichnung der Arbeit („Kursarbeit“, „Klausur“ …) oder "" – Typ EXAM, Prüfungsliste oder Stichwort im Text
func examLabel(_ l: RawLesson) -> String {
    if let label = l.examLabel, !label.isEmpty { return label }
    let text = [l.texts["exam"], l.texts["lesson"], l.texts["info"], l.texts["substitution"], l.texts["notes"], l.name]
        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    let m = examWords.exec(text)?[1] ?? nil
    if l.type == "EXAM" || l.icons.contains("EXAM") {
        if let e = l.texts["exam"], !e.isEmpty { return e }
        return m?.capitalizedFirst ?? "Prüfung"
    }
    return m?.capitalizedFirst ?? ""
}

/// Prüfungsliste von WebUntis (getExams2017) in den Plan übernehmen: passende Stunden markieren, Arbeiten
/// außerhalb des Unterrichts als eigene Einträge ergänzen. Fehler (z. B. keine Berechtigung) werden ignoriert.
@EngineActor
func markExams(_ s: UntisService, _ tt: TimetableResult, _ target: Target, _ start: String, _ end: String) async {
    guard let exams = try? await s.exams(type: target.type, id: target.id, start: start, end: end) else { return }
    for x in exams {
        guard let date = x.date, let xs = x.start, let xe = x.end, !xs.isEmpty, !xe.isEmpty,
              let day = tt.days.first(where: { $0.date == date }) else { continue }
        // Eigener Name der Arbeit („Klausur“) statt Art + Name – die Art ist oft nur der Schul-Präfix („Klassenarbeit/SÜ“)
        let label = [x.name.trimmed, x.type.trimmed].first { !$0.isEmpty } ?? "Prüfung"
        let hits = day.lessons.filter { l in
            l.status != "CANCELLED" && l.start < xe && l.end > xs
                && (x.subject.map { sub in l.subjects.contains { $0.short.lowercased() == sub.lowercased() } } ?? true)
        }
        if !hits.isEmpty {
            for l in hits {
                l.examLabel = label
                if !x.text.isEmpty, !(l.texts["exam"] ?? "").contains(x.text) {
                    l.texts["exam"] = [l.texts["exam"] ?? "", x.text].filter { !$0.isEmpty }.joined(separator: " · ")
                }
            }
        } else if !day.lessons.contains(where: { $0.key == "exam:\(x.id)" }) {
            func refOf(_ type: String, _ short: String) -> Res { Res(type: type, id: nil, short: short, display: short) }
            let l = RawLesson(source: "exam")
            l.key = "exam:\(x.id)"
            l.date = date
            l.start = xs
            l.end = xe
            l.type = "EXAM"
            l.subjects = x.subject.map { [refOf("SUBJECT", $0)] } ?? []
            l.teachers = x.teachers.map { refOf("TEACHER", $0) }
            l.rooms = x.rooms.map { refOf("ROOM", $0) }
            if !x.text.isEmpty { l.texts["exam"] = x.text }
            l.name = x.name.isEmpty ? nil : x.name
            l.examLabel = label
            day.lessons.append(l)
            day.lessons = day.lessons.stableSorted { $0.start < $1.start }
        }
    }
}

/// Arbeiten werden oft je Unterrichtsstunde eingetragen, geschrieben wird aber durch die Pause.
/// Aufeinanderfolgende Einträge derselben Arbeit (gleiches Fach, höchstens 15 Minuten Pause) werden zu
/// einem Block zusammengefasst – Lehrkräfte (Aufsicht) und Räume vereinigt. Andere Stunden bleiben, wie sie sind.
func mergeExamBlocks(_ lessons: [RawLesson]) -> [RawLesson] {
    func subj(_ l: RawLesson) -> String { l.subjects.filter { !$0.isRemoved }.map { $0.short.lowercased() }.sorted().joined(separator: ",") }
    let sorted = lessons.stableSorted { ($0.date, $0.start) < ($1.date, $1.start) }
    var out: [RawLesson] = []
    func union(_ a: [Res], _ b: [Res]) -> [Res] { a + b.filter { r in !a.contains { $0.short == r.short && $0.state == r.state } } }
    for l in sorted {
        let isExam = l.status != "CANCELLED" && !examLabel(l).isEmpty
        // vorige Arbeit desselben Fachs (es kann parallel andere Stunden geben)
        let target = isExam ? out.reversed().first { p in
            let gap = toMinutes(l.start) - toMinutes(p.end)
            return p.date == l.date && p.status != "CANCELLED" && !examLabel(p).isEmpty && subj(p) == subj(l) && !subj(l).isEmpty && gap >= 0 && gap <= 15
        } : nil
        if let target {
            target.end = l.end
            target.teachers = union(target.teachers, l.teachers)
            target.rooms = union(target.rooms, l.rooms)
            target.classes = union(target.classes, l.classes)
            target.periodIds = (target.periodIds + l.periodIds).uniqued()
            continue
        }
        out.append(isExam ? l.shallowCopy() : l)
    }
    return out
}

// MARK: - Formen für die Oberfläche

private func names(_ list: [Res]) -> [String] { list.filter { !$0.isRemoved }.map(\.short).filter { !$0.isEmpty } }

private func oldNames(_ list: [Res]) -> [String] {
    list.compactMap { r in
        if let s = r.replaced?.short, !s.isEmpty { return s }
        return r.isRemoved && !r.short.isEmpty ? r.short : nil
    }
}

func ref(_ r: Res, _ fallbackType: String = "OTHER") -> Ref {
    Ref(type: r.type.isEmpty ? fallbackType : r.type, key: resKey(r.id, r.short), id: r.id, short: r.short, long: r.long,
        display: [r.display, r.long, r.short].first { !$0.isEmpty } ?? "", state: r.state.isEmpty ? "regular" : r.state,
        replaced: r.replaced.map { $0.short.isEmpty ? $0.display : $0.short } ?? "")
}

func ref(_ e: CatEntry, _ fallbackType: String) -> Ref {
    Ref(type: e.type.isEmpty ? fallbackType : e.type, key: resKey(e.id, e.short), id: e.id, short: e.short, long: e.long,
        display: [e.display, e.long, e.short].first { !$0.isEmpty } ?? "", state: "regular", replaced: "")
}

func uiLesson(_ l: RawLesson) -> Lesson {
    let movedText: String = l.moved.map { m in
        let range = (m.start ?? "").isEmpty || (m.end ?? "").isEmpty ? "" : "\(m.start!)–\(m.end!)"
        return [m.date ?? "", range].filter { !$0.isEmpty }.joined(separator: " ")
    } ?? ""
    let title = l.subjects.map { $0.long.isEmpty ? $0.short : $0.long }.filter { !$0.isEmpty }.joined(separator: ", ")
    let subject = l.subjects.map(\.short).filter { !$0.isEmpty }.joined(separator: ", ")
    return Lesson(
        key: l.key, date: l.date, start: l.start, end: l.end, type: l.type.isEmpty ? "NORMAL_TEACHING_PERIOD" : l.type,
        status: l.status.isEmpty ? "REGULAR" : l.status, statusDetail: l.statusDetail ?? "",
        title: title.isEmpty ? (l.name ?? "") : title, subject: subject.isEmpty ? (l.name ?? "") : subject,
        subjects: l.subjects.map { ref($0, "SUBJECT") }, teachers: l.teachers.map { ref($0, "TEACHER") },
        rooms: l.rooms.map { ref($0, "ROOM") }, classes: l.classes.map { ref($0, "CLASS") }, others: l.others.map { ref($0) },
        texts: LessonTexts(substitution: l.texts["substitution"] ?? "", lesson: l.texts["lesson"] ?? "", info: l.texts["info"] ?? "",
                           notes: l.texts["notes"] ?? "", exam: l.texts["exam"] ?? "", bookedBy: l.texts["bookedBy"] ?? ""),
        color: l.color ?? "", icons: l.icons, periodIds: l.periodIds, link: l.link ?? "", moved: movedText,
        homework: l.homeWorks.map { Homework(text: $0.text, due: $0.endDate.slice(0, 10)) },
        exam: examLabel(l)
    )
}

func holidayOf(_ day: RawDay, _ p: ProfileData) -> String {
    if let be = day.backEntries.first(where: { $0.type == "HOLIDAY" }) { return be.name.isEmpty ? "Ferien" : be.name }
    return p.holidays.first { !$0.start.isEmpty && !$0.end.isEmpty && day.date >= $0.start && day.date <= $0.end }?.name ?? ""
}

private func uiDay(_ d: RawDay, _ p: ProfileData) -> PlanDay {
    PlanDay(date: d.date, status: d.status.isEmpty ? "REGULAR" : d.status, holiday: holidayOf(d, p),
            lessons: mergeExamBlocks(d.lessons).map(uiLesson).stableSorted { ($0.start, $0.end) < ($1.start, $1.end) },
            entries: d.dayEntries.filter { !$0.isEmpty })
}

private func uiTimetable(_ tt: TimetableResult, _ p: ProfileData, _ fallbackType: String) -> Timetable {
    Timetable(source: tt.source, notice: tt.notice ?? "", resource: ref(tt.resource, fallbackType), days: tt.days.map { uiDay($0, p) })
}

@EngineActor
private func uiProfile(_ s: UntisService) -> Profile {
    let p = s.profile()
    let t = myTarget(p.me)
    let units = p.timeGrid.first { !$0.units.isEmpty }?.units ?? []
    return Profile(
        displayName: p.me?.displayName.nonEmptyOr(nil) ?? p.user ?? "Anonym",
        schoolName: p.me?.schoolName.nonEmptyOr(nil) ?? p.school,
        user: p.user ?? "",
        anonymous: p.anonymous,
        role: p.me?.type ?? "",
        target: t.map { ProfileTarget(type: $0.type, key: "i:\($0.id)", label: $0.label, mine: $0.my) },
        children: (p.me?.children ?? []).compactMap { c in c.id.map { ProfileChild(key: "i:\($0)", display: c.display) } },
        units: units.map { TimeUnit(label: $0.label, start: $0.start, end: $0.end) },
        holidays: p.holidays.map { Holiday(name: $0.name, start: $0.start, end: $0.end) }
    )
}

/// Kompakte Stunde für Widgets, Mitteilungen und Siri
func mini(_ l: RawLesson) -> SnapshotLesson {
    let subject = l.subjects.map(\.short).filter { !$0.isEmpty }.joined(separator: ", ")
    let subjectLong = l.subjects.map { $0.long.isEmpty ? $0.short : $0.long }.filter { !$0.isEmpty }.joined(separator: ", ")
    let text = [l.texts["substitution"], l.texts["lesson"], l.texts["info"]].compactMap { $0 }.first { !$0.isEmpty } ?? ""
    return SnapshotLesson(
        date: l.date, start: l.start, end: l.end, type: l.type.isEmpty ? "NORMAL_TEACHING_PERIOD" : l.type,
        status: l.status.isEmpty ? "REGULAR" : l.status,
        subject: subject.isEmpty ? (l.name ?? "") : subject, subjectLong: subjectLong.isEmpty ? (l.name ?? "") : subjectLong,
        teachers: names(l.teachers),
        teacherNames: l.teachers.filter { !$0.isRemoved }.compactMap { [$0.long, $0.display, $0.short].first { !$0.isEmpty } },
        chairsUp: nil,
        rooms: names(l.rooms), classes: names(l.classes), oldTeachers: oldNames(l.teachers), oldRooms: oldNames(l.rooms),
        text: text, exam: examLabel(l)
    )
}

extension String {
    /// Leer → anderer Wert
    func nonEmptyOr(_ other: String?) -> String? { isEmpty ? other : self }
}

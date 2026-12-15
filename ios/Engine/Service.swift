import Foundation

// Fachlogik pro angemeldeter Sitzung: Stammdaten, Stundenpläne mit Ausweichwegen, Lehrer-Übersicht,
// freie Räume.
//
// Reihenfolge beim Laden eines Stundenplans:
//   1. REST  view/v1/timetable/entries   (so lädt die aktuelle App ihre Pläne)
//   2. JSON-RPC getTimetable2017          (ältere App-Schnittstelle, gleiche Rechte)
//   3. Nur für Lehrer/Räume/Fächer: aus allen für dich sichtbaren Klassen-, Fach- und Raumplänen
//      zusammengesetzt (Fachpläne sind wichtig für die Oberstufe/MSS: dort hängen Kurse nicht an
//      einer Klasse, sind aber je Kurs ein eigenes Fach).
//      Dabei werden ausschließlich Daten verwendet, die dein Konto ohnehin abrufen darf –
//      es wird keine Berechtigung umgangen. Fehlt z. B. eine Klasse, fehlen auch deren Stunden.

private enum TTL {
    static let catalog: Double = 6 * 3600
    static let timetable: Double = 5 * 60
    static let index: Double = 10 * 60
}

private let maxRangeDays = 42
private let restBatch = 10
private let concurrency = 4

/// Server lehnt mehrere Pläne in einer Anfrage ab
private func isSingleOnlyError(_ e: Error) -> Bool {
    Pattern("exactly one resource|only one resource|genau ein", ignoreCase: true).test(errMsg(e)) || (e as? UntisError)?.status == 400
}

/// Keine Berechtigung (z. B. „No sufficient rights to access Timetable Data“) – kein vorübergehender Fehler
func isForbidden(_ e: Error) -> Bool {
    guard let u = e as? UntisError else { return false }
    return u.kind == "NoRight" || u.kind == "NoPublicAccess" || u.status == 403
}

private func isNoRight(_ e: Error) -> Bool {
    isForbidden(e) || Pattern("no (sufficient )?rights?|not allowed|keine berechtigung", ignoreCase: true).test(errMsg(e))
}

private func checkRange(_ start: String, _ end: String) throws {
    guard Dates.isDate(start), Dates.isDate(end) else { throw UntisError("start/end müssen im Format JJJJ-MM-TT sein", kind: "input") }
    if end < start { throw UntisError("end liegt vor start", kind: "input") }
    if Dates.range(start, end).count > maxRangeDays { throw UntisError("Maximal \(maxRangeDays) Tage auf einmal", kind: "input") }
}

private func allDaysForbidden(_ days: [RawDay]) -> Bool { !days.isEmpty && days.allSatisfy(\.notAllowed) }

struct Me {
    var displayName: String
    var schoolName: String
    var type: String?
    var id: Int?
    var klassenIds: [Int]
    var children: [(id: Int?, display: String)]
}

struct ProfileData {
    var user: String?
    var anonymous: Bool
    var school: String
    var me: Me?
    var timeGrid: [TimeGridDay]
    var holidays: [(name: String, start: String, end: String)]
}

/// Ergebnis eines Stundenplans
final class TimetableResult {
    var days: [RawDay]
    var source: String
    var resource: Res
    var attempts: [String]
    var notice: String?
    /// Lehrkräfte konnten wegen Fehlern nicht ergänzt werden – bald neu laden
    var retrySoon = false

    init(days: [RawDay], source: String, resource: Res, attempts: [String] = [], notice: String? = nil) {
        self.days = days
        self.source = source
        self.resource = resource
        self.attempts = attempts
        self.notice = notice
    }
}

struct CatalogResult {
    var entries: [CatEntry]
    var notes: [String]
}

struct ClassIndex {
    var lessons: [RawLesson]
    var backEntries: [String: [BackEntry]]
    var classCount: Int
    var subjectCount: Int
    var roomCount: Int
    var failed: [String]

    /// Text für Hinweise: „12 Klassen-, 80 Fach- und 30 Raumplänen“
    var sources: String {
        var parts = ["\(classCount) Klassen"]
        if subjectCount > 0 { parts.append("\(subjectCount) Fach") }
        if roomCount > 0 { parts.append("\(roomCount) Raum") }
        let last = parts.removeLast()
        return "\(parts.isEmpty ? "" : "\(parts.joined(separator: "-, "))- und ")\(last)plänen"
    }
}

struct OverviewResult {
    var source: String
    var notice: String?
    var resources: [(resource: CatEntry, lessons: [RawLesson])]
}

struct RoomInfo {
    var id: Int?
    var short: String
    var long: String
    var display: String
    var building: String?
    var capacity: Int?
}

struct FreeRoomsResult {
    var source: String
    var notice: String?
    var rooms: [RoomInfo]
}

struct ExamInfo {
    var id: String
    var name: String
    var type: String
    var text: String
    var date: String?
    var start: String?
    var end: String?
    var subject: String?
    var teachers: [String]
    var rooms: [String]
}

struct PlansWeek {
    var plans: [Int: [RawDay]]
    var failed: [Int]
    var error: String?
    var forbidden: Bool
}

@EngineActor
final class UntisService {
    let client: UntisClient
    private var cache: [String: (t: Date, token: UUID, task: Any)] = [:]
    private var cacheOrder: [String] = []
    /// Pläne einzelner Klassen/Fächer/Räume je Woche – gemeinsam genutzt von Lehrerplänen,
    /// „Wer ist wo?“ und dem Ergänzen von Lehrkräften im eigenen Plan (spart viele Anfragen)
    private var planCache: [String: (t: Date, days: [RawDay])] = [:]
    private var planCacheOrder: [String] = []
    private var typeDenied = Set<String>()
    /// Fehlersuche: Protokollzeilen (nil = aus)
    var trace: [String]?
    var me: Me?
    var master: JSON = .null
    var masterIdx = MasterIndex()
    var menu: JSON = .null
    var timeGrid: [TimeGridDay] = []
    var warnings: [String] = []
    /// Zuletzt für die Lehrkräfte verwendete Klassen (Fehlersuche)
    var lastTeacherClasses: [Int] = []

    init(client: UntisClient) {
        self.client = client
    }

    // MARK: Zwischenspeicher

    private func cached<T>(_ key: String, ttl: Double, _ fn: @escaping @EngineActor () async throws -> T) async throws -> T {
        if let hit = cache[key], Date().timeIntervalSince(hit.t) < ttl, let task = hit.task as? Task<T, Error> {
            return try await task.value
        }
        let token = UUID()
        let task = Task { @EngineActor in try await fn() }
        if cache[key] == nil { cacheOrder.append(key) }
        cache[key] = (Date(), token, task)
        if cache.count > 500, let oldest = cacheOrder.first {
            cacheOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
        do {
            return try await task.value
        } catch {
            if cache[key]?.token == token { removeCache(key) }
            throw error
        }
    }

    private func removeCache(_ key: String) {
        cache.removeValue(forKey: key)
        cacheOrder.removeAll { $0 == key }
    }

    func clearCache() {
        cache.removeAll()
        cacheOrder.removeAll()
        planCache.removeAll()
        planCacheOrder.removeAll()
    }

    /// Wochenpläne mehrerer Elemente eines Typs (REST, gebündelt), je Element und Woche zwischengespeichert.
    /// Liefert Kopien (dürfen verändert werden).
    func plansWeek(_ type: String, _ ids: [Int], _ monday: String) async -> PlansWeek {
        let ttl = TTL.index * 3
        var plans: [Int: [RawDay]] = [:]
        var todo: [Int] = []
        for id in ids {
            if let hit = planCache["\(type):\(id):\(monday)"], Date().timeIntervalSince(hit.t) < ttl {
                plans[id] = hit.days
            } else {
                todo.append(id)
            }
        }
        var error: String?
        var forbidden = false
        if !todo.isEmpty, typeDenied.contains(type) {
            forbidden = true // in dieser Sitzung schon abgelehnt – nicht erneut fragen
        } else if !todo.isEmpty {
            if let reason = client.restDisabledReason {
                error = reason
            } else {
                do {
                    let byId = try await restMulti(type, todo, monday, Dates.addDays(monday, 6)).byId
                    for id in todo {
                        guard let days = byId[id] else { continue }
                        let allowed = days.filter { !$0.notAllowed }
                        let key = "\(type):\(id):\(monday)"
                        if planCache[key] == nil { planCacheOrder.append(key) }
                        planCache[key] = (Date(), allowed)
                        plans[id] = allowed
                    }
                } catch let e {
                    if isNoRight(e) {
                        forbidden = true
                        if plans.isEmpty { typeDenied.insert(type) }
                    } else {
                        error = errMsg(e)
                    }
                }
                if planCache.count > 4000, let oldest = planCacheOrder.first {
                    planCacheOrder.removeFirst()
                    planCache.removeValue(forKey: oldest)
                }
            }
        }
        let copies = plans.mapValues { $0.map { $0.deepCopy() } }
        return PlansWeek(plans: copies, failed: ids.filter { plans[$0] == nil }, error: error, forbidden: forbidden)
    }

    // MARK: Profil

    func initialize() async throws {
        warnings = []
        do {
            let ud = try await client.getUserData()
            master = ud["masterData"]
            masterIdx.merge(master)
            let u = ud["userData"]
            me = Me(
                displayName: u["displayName"].nonEmpty ?? client.user,
                schoolName: u["schoolName"].nonEmpty ?? client.school,
                type: u["elemType"].nonEmpty,
                id: u["elemId"].int.flatMap { $0 == 0 ? nil : $0 },
                klassenIds: u["klassenIds"].array.compactMap(\.int),
                children: u["children"].array.map { c in
                    (c["id"].int, [c["lastName"], c["firstName"]].compactMap(\.nonEmpty).joined(separator: ", "))
                }
            )
            timeGrid = timeGridFromMasterData(master)
        } catch {
            if !client.anonymous { throw error }
            warnings.append("Benutzerdaten: \(errMsg(error))")
            me = Me(displayName: "Anonym", schoolName: client.school, type: nil, id: nil, klassenIds: [], children: [])
        }
        do {
            menu = try await client.timetableMenu()
            let my = menu["myTimetable"]
            if let rid = my["resource"]["id"].int, rid != 0, me?.id == nil {
                me?.type = my["type"].nonEmpty
                me?.id = rid
            }
            let deps = menu["dependents"].array
            if !deps.isEmpty, me?.children.isEmpty ?? false {
                me?.children = deps.map { d in (d["resource"]["id"].int, d["resource"]["displayName"].or(d["resource"]["longName"]).str) }
            }
        } catch {
            warnings.append("REST-Menü: \(errMsg(error))")
        }
        if timeGrid.isEmpty || timeGrid.allSatisfy({ $0.units.isEmpty }) {
            do {
                timeGrid = timeGridFromConfig(try await client.timetableGrid())
            } catch {
                warnings.append("Zeitraster: \(errMsg(error))")
            }
        }
    }

    func profile() -> ProfileData {
        ProfileData(
            user: client.anonymous ? nil : client.user,
            anonymous: client.anonymous,
            school: client.school,
            me: me,
            timeGrid: timeGrid,
            holidays: master["holidays"].array.map { h in
                (h["longName"].or(h["name"]).str, h["startDate"].str.slice(0, 10), h["endDate"].str.slice(0, 10))
            }
        )
    }

    // MARK: Katalog (Lehrkräfte, Klassen, Räume …)

    /// Stammdaten (JSON-RPC) + REST-Filterlisten – ohne Ableitung. Grundlage für classIndex().
    func baseCatalog() async throws -> CatalogResult {
        try await cached("catalogBase", ttl: TTL.catalog) { [self] in
            var lists = [catalogFromMasterData(master)]
            var notes: [String] = []
            if client.restDisabledReason == nil {
                // Der Filter wird für ALLE Typen abgefragt, nicht nur die aus dem Menü: Schülerkonten bekommen
                // dort oft kein TEACHER angeboten, der Filter liefert die Lehrerliste aber trotzdem.
                let mon = Dates.mondayOf(Dates.today())
                let client = self.client
                let res = await pool(resourceTypes, concurrency) { t, _ in
                    try await client.timetableFilter(resourceType: t, start: mon, end: Dates.addDays(mon, 6))
                }
                for (i, r) in res.enumerated() {
                    if let v = r.value { lists.append(catalogFromFilter(v)) } else if let e = r.error, !isForbidden(e) {
                        notes.append("\(resourceTypes[i]): \(errMsg(e))")
                    }
                }
            }
            return CatalogResult(entries: mergeCatalog(lists), notes: notes)
        }
    }

    /// Vollständiger Katalog; fehlt die Lehrerliste (typisch für Schülerkonten), wird sie aus den Klassenplänen gesammelt.
    func catalog(refresh: Bool = false) async throws -> CatalogResult {
        if refresh {
            removeCache("catalog")
            removeCache("catalogBase")
        }
        return try await cached("catalog", ttl: TTL.catalog) { [self] in
            let base = try await baseCatalog()
            var entries = base.entries
            var notes = base.notes
            // Fehlen Lehrer, Räume oder Fächer (Konto bekommt die Listen nicht), werden sie aus den
            // sichtbaren Klassenplänen gesammelt. In jedem Klassenplan stehen Lehrkraft und Raum jeder Stunde.
            let missing = ["TEACHER", "ROOM", "SUBJECT"].filter { t in !entries.contains { $0.type == t } }
            if !missing.isEmpty {
                do {
                    let mon = Dates.mondayOf(Dates.today())
                    let idx = try await classIndex(mon, Dates.addDays(mon, 4))
                    entries = mergeCatalog(entries, derivedCatalog(idx.lessons))
                    let label = ["TEACHER": "Lehrer", "ROOM": "Räume", "SUBJECT": "Fächer"]
                    notes.append("\(missing.compactMap { label[$0] }.joined(separator: ", ")) aus den Klassenplänen dieser Woche zusammengestellt.")
                } catch {
                    notes.append("Aus Klassenplänen ableiten: \(errMsg(error))")
                }
            }
            return CatalogResult(entries: entries, notes: notes)
        }
    }

    func findInCatalog(_ type: String, _ id: Int?, _ short: String?) async throws -> CatEntry? {
        let entries = try await catalog().entries
        return entries.first { e in
            guard e.type == type else { return false }
            if let id, e.id == id || (e.aliasIds ?? []).contains(id) { return true }
            if let short, !short.isEmpty, e.short.lowercased() == short.lowercased() { return true }
            return false
        }
    }

    // MARK: Stundenpläne

    func restTimetable(type: String, ids: [Int], start: String, end: String, timetableType: String = "STANDARD") async throws -> [RawDay] {
        let dto = try await client.timetableEntries(start: start, end: end, resourceType: type, resources: ids, timetableType: timetableType)
        return fromRestEntries(dto)
    }

    func rpcTimetable(type: String, id: Int, start: String, end: String) async throws -> [RawDay] {
        let r = try await client.getTimetable(type: type, id: id, startDate: start, endDate: end)
        if r["masterData"].truthy {
            masterIdx.merge(r["masterData"])
            if !master.truthy { master = r["masterData"] }
        }
        return fromRpcTimetable(r, masterIdx, start: start, end: end)
    }

    struct Query {
        var type: String
        var id: Int?
        var short: String?
        var start: String
        var end: String
        var my = false
    }

    /// Stundenplan eines Elements
    func timetable(_ q: Query) async throws -> TimetableResult {
        try checkRange(q.start, q.end)
        let key = "tt:\(q.type):\(q.id.map(String.init) ?? ""):\(q.short ?? ""):\(q.start):\(q.end):\(q.my ? 1 : 0)"
        let r = try await cached(key, ttl: TTL.timetable) { [self] in try await timetableUncached(q) }
        // Konnten Lehrkräfte wegen Fehlern nicht ergänzt werden: bald neu versuchen statt 5 Minuten festhalten
        if r.retrySoon, let token = cache[key]?.token {
            Task { @EngineActor [weak self] in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                if let self, self.cache[key]?.token == token { self.removeCache(key) }
            }
        }
        return r
    }

    /// Ohne Zwischenspeicher (Fehlersuche)
    func timetableUncached(_ q: Query) async throws -> TimetableResult {
        let r = try await timetableRaw(q)
        if r.source == "rest" || r.source == "rpc" {
            try? await nameRefs(r.days.flatMap(\.lessons))
            if q.type == "STUDENT" || q.type == "CLASS" {
                try? await teachersFromClasses(r, q)
            } else if q.type == "TEACHER" {
                try? await classesFromIndex(r, q)
            }
        }
        return r
    }

    /// Namen über den Katalog (Stammdaten, REST-Filterlisten) ergänzen:
    /// – Lehrkräfte/Räume …, die nur als Nummer kommen (JSON-RPC ohne passende Stammdaten),
    /// – fehlende lange Namen von Lehrkräften (REST-Einträge liefern oft nur das Kürzel bzw. den Nachnamen).
    func nameRefs(_ lessons: [RawLesson]) async throws {
        let refs = lessons.flatMap { l in (l.teachers + l.rooms + l.subjects + l.classes).flatMap { [$0] + ($0.replaced.map { [$0] } ?? []) } }
        let unnamed = refs.filter { $0.id != nil && Pattern("^#\\d+$").test($0.short) }
        // Lehrkräfte ohne langen Namen oder nur mit Nachnamen („Müller“ statt „Anna Müller“)
        let noLong = refs.filter { r in
            r.type == "TEACHER" && !r.short.isEmpty && !r.short.hasPrefix("#")
                && (r.long.isEmpty || r.long == r.short || !r.long.trimmed.contains(where: \.isWhitespace))
        }
        if unnamed.isEmpty && noLong.isEmpty { return }
        let entries = try await baseCatalog().entries
        var byId: [String: CatEntry] = [:]
        var byShort: [String: CatEntry] = [:]
        for e in entries {
            if let id = e.id { byId["\(e.type):\(id)"] = e }
            for a in e.aliasIds ?? [] { byId["\(e.type):\(a)"] = e }
            if !e.short.isEmpty { byShort["\(e.type):\(e.short.lowercased())"] = e }
        }
        for r in unnamed {
            guard let id = r.id, let e = byId["\(r.type):\(id)"] else { continue }
            r.short = e.short.isEmpty ? r.short : e.short
            r.long = e.long
            r.display = [e.display, e.long, e.short].first { !$0.isEmpty } ?? r.display
        }
        func words(_ v: String) -> [String] {
            v.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
        }
        for r in noLong {
            let e = (r.id.flatMap { byId["TEACHER:\($0)"] }) ?? byShort["TEACHER:\(r.short.lowercased())"]
            guard let e, !e.long.isEmpty, e.long != e.short else { continue }
            let had = !r.long.isEmpty && r.long != r.short ? r.long : ""
            // nur ergänzen, wenn der Katalogname den bisherigen Nachnamen enthält (also mehr weiß, nicht anders lautet)
            if !had.isEmpty, e.long.count <= had.count || !words(had).allSatisfy({ words(e.long).contains($0) }) { continue }
            let oldDisplay = r.display
            r.long = e.long
            if oldDisplay.isEmpty || oldDisplay == r.short || oldDisplay == had { r.display = e.display.isEmpty ? e.long : e.display }
        }
    }

    /// Eigener Plan (Schüler) ohne Lehrkräfte: Manche Schulen liefern im Schülerplan keine Lehrer. Die Lehrkräfte
    /// stehen aber im Plan der Klasse bzw. Jahrgangsstufe des Schülers (Oberstufe/MSS: der Stufe, nicht der
    /// Stammgruppe) – dort werden die Stunden des Schülers gesucht (REST; per JSON-RPC kommen keine
    /// Lehrkräfte). Was dann noch fehlt, wird in den Fachplänen der Kurse gesucht. Zuordnung exakt über die
    /// Period-ID, sonst über Zeit + Fach + Raum. Nur Pläne, die das Konto abrufen darf.
    func teachersFromClasses(_ result: TimetableResult, _ q: Query) async throws {
        let start = q.start, end = q.end
        func tr(_ line: String) { trace?.append(line) }
        func names(_ refs: [Res]) -> String {
            refs.map { r in
                let n = r.short.isEmpty ? (r.display.isEmpty ? "?" : r.display) : r.short
                return "\(n)\(r.id.map { "#\($0)" } ?? "")\(r.isRemoved ? "(entfällt)" : "")"
            }.joined(separator: ",")
        }
        func fmt(_ l: RawLesson) -> String {
            "\(l.date) \(l.start)–\(l.end) \(l.status != "REGULAR" ? "\(l.status) " : "")Fach[\(names(l.subjects))] Lk[\(names(l.teachers))] Raum[\(names(l.rooms))] Kl[\(names(l.classes))]"
                + "\(l.others.isEmpty ? "" : " Sonst[\(names(l.others))]") Period[\(l.periodIds.map(String.init).joined(separator: ","))]\(l.name.map { " Name[\($0)]" } ?? "")"
        }
        let lessons = result.days.flatMap(\.lessons)
        func hasTeacher(_ l: RawLesson) -> Bool { l.teachers.contains { !$0.isRemoved } }
        // Ohne Lehrkraft und mit etwas, woran man die Stunde wiederfindet (Fach oder Raum)
        func needs(_ l: RawLesson) -> Bool { !hasTeacher(l) && l.type != "BREAK_SUPERVISION" && (!l.subjects.isEmpty || !l.rooms.isEmpty) }
        let missingAtStart = lessons.filter(needs)
        tr("Eigener Plan: \(lessons.count) Stunden, \(lessons.filter(hasTeacher).count) mit Lehrkraft, \(missingAtStart.count) ohne (zu ergänzen).")
        for l in missingAtStart.prefix(4) { tr("  ohne Lk: \(fmt(l))") }
        if missingAtStart.isEmpty { return }
        let entries = (try? await baseCatalog().entries) ?? []
        func lc(_ v: String?) -> String { (v ?? "").lowercased() }
        func find(_ t: String, _ r: Res) -> CatEntry? {
            if let id = r.id, let e = entries.first(where: { $0.type == t && ($0.id == id || ($0.aliasIds ?? []).contains(id)) }) { return e }
            return entries.first { $0.type == t && !$0.short.isEmpty && !r.short.isEmpty && lc($0.short) == lc(r.short) }
        }
        let classes = entries.filter { $0.type == "CLASS" && $0.id != nil }

        // --- Klassen bzw. Jahrgangsstufe des Schülers
        var classIds: [Int] = []
        func addClass(_ id: Int?) { if let id, !classIds.contains(id) { classIds.append(id) } }
        for l in lessons { for c in l.classes { addClass(find("CLASS", c)?.id) } }
        func firstNumber(_ e: CatEntry) -> String? { Pattern("(\\d{1,2})").exec("\(e.short) \(e.long)")?[1] ?? nil }
        if q.type == "STUDENT" {
            for id in me?.klassenIds ?? [] { addClass(classes.first { $0.id == id }?.id ?? id) }
            // Klassen aus der Schülerliste (Feld classes)
            let mine = entries.first { $0.type == "STUDENT" && result.resource.id != nil && $0.id == result.resource.id }
            for short in mine?.classes ?? [] { addClass(classes.first { lc($0.short) == lc(short) }?.id) }
            // Jahrgangsstufe zur Stammgruppe: gleiche Stufennummer, Name wie „MSS 12“, „Jg 12“, „Stufe 12“, „12“
            let grades = classIds.compactMap { id in classes.first { $0.id == id } }.compactMap(firstNumber).uniqued()
            for g in grades {
                let re = Pattern("(^|\\D)\(g)(\\D|$)")
                for e in classes {
                    let name = "\(e.short) \(e.long)"
                    if re.test(name) && (Pattern("mss|stufe|jg|jahrgang|oberstufe|kurs", ignoreCase: true).test(name) || Pattern("^\\s*\(g)\\s*$").test(e.short)) {
                        addClass(e.id)
                    }
                }
            }
        }
        if q.type == "CLASS", let own = result.resource.id, let i = classIds.firstIndex(of: own) {
            classIds.remove(at: i)
        }
        let myClasses = Set((lessons.flatMap { $0.classes.map { lc($0.short) } }
            + classIds.map { id in lc(classes.first { $0.id == id }?.short) }).filter { !$0.isEmpty })
        tr("Katalog: \(classes.count) Klassen mit ID, \(entries.filter { $0.type == "SUBJECT" && $0.id != nil }.count) Fächer mit ID. klassenIds aus Benutzerdaten: [\((me?.klassenIds ?? []).map(String.init).joined(separator: ","))].")
        // Alle Stufen-Klassen („11“, „12“, „MSS 12“, „Jg 12“ …) als zweite Wahl: Ist nicht bekannt, in welcher
        // Stufe der Schüler ist, findet die Period-ID die richtige
        func gradeLike(_ e: CatEntry) -> Bool {
            Pattern("^\\s*\\d{1,2}\\s*$").test(e.short) || Pattern("mss|jahrgang|stufe|\\bjg\\b", ignoreCase: true).test("\(e.short) \(e.long)")
        }
        func num(_ e: CatEntry) -> Int { Int(firstNumber(e) ?? "") ?? 0 }
        let firstSix = Array(classIds.prefix(6))
        let gradeIds = Array(classes.filter { gradeLike($0) && !firstSix.contains($0.id!) }
            .stableSorted { num($0) > num($1) }.compactMap(\.id).prefix(8))
        lastTeacherClasses = firstSix + gradeIds
        func label(_ id: Int) -> String {
            let e = classes.first { $0.id == id }
            return "\(e?.short ?? "?")#\(id)\(e.map { $0.long.isEmpty ? "" : " „\($0.long)“" } ?? "")"
        }
        tr("Gewählte Klassen: \(firstSix.isEmpty ? "keine" : firstSix.map(label).joined(separator: ", ")) · Stufen als zweite Wahl: \(gradeIds.isEmpty ? "keine" : gradeIds.map(label).joined(separator: ", "))")

        var weeks: [String] = []
        var m = Dates.mondayOf(start)
        while m <= end {
            weeks.append(m)
            m = Dates.addDays(m, 7)
        }
        var errors: [String] = []
        var loaded = 0
        func take(_ days: [RawDay], _ owner: CatEntry?, _ into: inout [RawLesson]) {
            loaded += 1
            for d in days where !d.notAllowed && d.date >= start && d.date <= end {
                for l in d.lessons {
                    // Im Fachplan fehlt das Fach selbst oft in der Stunde – zuordnen, damit der Vergleich greift
                    if let owner, !l.subjects.contains(where: { !$0.short.isEmpty && lc($0.short) == lc(owner.short) }) {
                        l.subjects.append(Res(type: "SUBJECT", id: owner.id, short: owner.short, long: owner.long, display: owner.display))
                    }
                    into.append(l)
                }
            }
        }

        func shorts(_ refs: [Res]) -> Set<String> { Set(refs.filter { !$0.isRemoved }.map { lc($0.short) }.filter { !$0.isEmpty }) }
        func sig(_ c: RawLesson) -> String { c.teachers.filter { !$0.isRemoved }.map(\.short).sorted().joined(separator: ",") }
        func copyTeachers(_ l: RawLesson, _ from: RawLesson) { l.teachers = from.teachers.map { $0.copy() } }
        /// Lehrkräfte aus Kandidaten übernehmen; gibt die Zahl der ergänzten Stunden zurück.
        /// exactOnly: nur über die Period-ID (erst wenn alle Quellen geladen sind, wird geschätzt)
        func assign(_ candidates: [RawLesson], exactOnly: Bool = false) -> Int {
            // Exakt: dieselbe Stunde (Period-ID) steht im Schüler-, Klassen- und Fachplan mit derselben Nummer
            var byPeriod: [Int: RawLesson] = [:]
            for c in candidates where hasTeacher(c) { for id in c.periodIds where byPeriod[id] == nil { byPeriod[id] = c } }
            var n = 0
            for l in lessons.filter(needs) {
                if let exact = l.periodIds.lazy.compactMap({ byPeriod[$0] }).first {
                    copyTeachers(l, exact)
                    n += 1
                    continue
                }
                if exactOnly { continue }
                // Sonst Zeit + Fach; hat die eigene Stunde einen Raum, muss er passen (gleiches Kurskürzel gibt es
                // mehrfach, z. B. M_LK_1 in mehreren Stufen, auch gleichzeitig).
                // Haben beide Stunden Period-IDs und sind sie verschieden, ist es nicht dieselbe Stunde.
                func comparable(_ c: RawLesson) -> Bool { !(!l.periodIds.isEmpty && !c.periodIds.isEmpty) }
                let same = candidates.filter { $0.date == l.date && $0.start == l.start && $0.end == l.end && hasTeacher($0) && comparable($0) }
                let subj = shorts(l.subjects)
                let rooms = shorts(l.rooms)
                func inRoom(_ c: RawLesson) -> Bool { !shorts(c.rooms).isDisjoint(with: rooms) }
                var m = same.filter { !shorts($0.subjects).isDisjoint(with: subj) }
                if !rooms.isEmpty { m = m.filter(inRoom) }
                if Set(m.map(sig)).count > 1 {
                    let own = shorts(l.classes)
                    let wanted = own.isEmpty ? myClasses : own
                    let byClass = m.filter { !shorts($0.classes).isDisjoint(with: wanted) }
                    if !byClass.isEmpty { m = byClass }
                }
                // gleicher Raum zur gleichen Zeit ist dieselbe Stunde, auch wenn das Fach anders heißt (z. B. AG)
                if m.isEmpty && !rooms.isEmpty { m = same.filter(inRoom) }
                guard !m.isEmpty, Set(m.map(sig)).count == 1 else { continue } // nur eindeutige Zuordnung
                copyTeachers(l, m[0])
                n += 1
            }
            return n
        }

        // --- 1. Pläne der Klassen/Jahrgangsstufe (REST; JSON-RPC liefert Schülern keine Lehrkräfte)
        var filled = 0
        var fromClasses: [RawLesson] = []
        func loadClasses(_ list: [Int], _ what: String) async {
            for monday in weeks {
                let cls = await plansWeek("CLASS", list, monday)
                for id in list {
                    guard let days = cls.plans[id] else { continue }
                    let ls = days.flatMap(\.lessons)
                    tr("\(what) #\(id) Woche \(monday): \(days.count) Tage [\(days.map(\.status).uniqued().joined(separator: ","))], \(ls.count) Stunden, \(ls.filter(hasTeacher).count) mit Lehrkraft.")
                    take(days, nil, &fromClasses)
                }
                if !cls.failed.isEmpty {
                    tr("\(what) nicht geladen: #\(cls.failed.map(String.init).joined(separator: ", #"))\(cls.forbidden ? " – keine Berechtigung" : "")\(cls.error.map { " – \($0)" } ?? "")")
                }
                if let e = cls.error { errors.append(e) }
            }
        }
        func showSameTime() {
            for l in lessons.filter(needs).prefix(2) {
                let same = fromClasses.filter { $0.date == l.date && $0.start < l.end && $0.end > l.start }
                let exact = same.filter { !Set($0.periodIds).isDisjoint(with: l.periodIds) }
                tr("Zur Zeit von \(l.date) \(l.start): \(same.count) Stunden in den geladenen Plänen, \(exact.count) mit gleicher Period-ID")
                for c in (exact.isEmpty ? same : exact).prefix(5) { tr("    \(fmt(c))") }
            }
        }
        if !firstSix.isEmpty {
            await loadClasses(firstSix, "Klassenplan")
            showSameTime()
            let n = assign(fromClasses, exactOnly: true)
            filled += n
            tr("Zuordnung aus Klassenplänen (Period-ID): \(n) von \(missingAtStart.count).")
        }
        if lessons.contains(where: needs), !gradeIds.isEmpty {
            await loadClasses(gradeIds, "Stufenplan")
            showSameTime()
            let n = assign(fromClasses, exactOnly: true)
            filled += n
            tr("Zuordnung aus Stufenplänen (Period-ID): \(n).")
        }

        // --- 2. Was noch fehlt: Fachpläne der Kurse (alle mit dem Kürzel – „ML1“ gibt es in mehreren Stufen)
        let still = lessons.filter(needs)
        if !still.isEmpty {
            var subjectOrder: [Int] = []
            var subjectEntries: [Int: CatEntry] = [:]
            for l in still {
                for sub in l.subjects {
                    for e in entries where e.type == "SUBJECT" {
                        guard let eid = e.id else { continue }
                        let idMatch = sub.id.map { eid == $0 || (e.aliasIds ?? []).contains($0) } ?? false
                        if idMatch || (!sub.short.isEmpty && lc(e.short) == lc(sub.short)) {
                            if subjectEntries[eid] == nil { subjectOrder.append(eid) }
                            subjectEntries[eid] = e
                        }
                    }
                }
            }
            var fromSubjects: [RawLesson] = []
            let subjectList = Array(subjectOrder.prefix(60))
            if !subjectList.isEmpty {
                tr("Fachpläne für \(still.count) restliche Stunden: \(subjectList.count) Fächer (\(subjectList.prefix(12).map { "\(subjectEntries[$0]?.short ?? "")#\($0)" }.joined(separator: ", "))\(subjectList.count > 12 ? " …" : "")).")
                for monday in weeks {
                    let sub = await plansWeek("SUBJECT", subjectList, monday)
                    tr("Fachpläne Woche \(monday): \(sub.plans.count) geladen, \(sub.failed.count) nicht\(sub.forbidden ? " – keine Berechtigung (wird nicht erneut gefragt)" : "")\(sub.error.map { " – \($0)" } ?? "").")
                    for id in subjectList {
                        if let days = sub.plans[id] { take(days, subjectEntries[id], &fromSubjects) }
                    }
                    if let e = sub.error { errors.append(e) }
                }
                let n = assign(fromSubjects + fromClasses, exactOnly: true)
                filled += n
                tr("Zuordnung aus Fachplänen (Period-ID): \(n).")
            }
            fromClasses.append(contentsOf: fromSubjects)
        }
        // Zuletzt, für Stunden ohne passende Period-ID: Zeit + Fach + Raum
        if lessons.contains(where: needs) {
            let n = assign(fromClasses)
            filled += n
            tr("Zuordnung über Zeit, Fach und Raum: \(n).")
        }

        if filled > 0 {
            try? await nameRefs(missingAtStart)
        }
        let uniqueErrors = errors.uniqued()
        tr("Ergebnis: \(filled) von \(missingAtStart.count) ergänzt.\(uniqueErrors.isEmpty ? "" : " Fehler: \(uniqueErrors.joined(separator: " | "))")")
        for l in lessons.filter(needs).prefix(3) { tr("  weiter ohne Lk: \(fmt(l))") }
        if filled < missingAtStart.count {
            var msg: String?
            if let first = errors.first {
                result.retrySoon = true
                msg = "Lehrkräfte nur für \(filled) von \(missingAtStart.count) Stunden ergänzt – WebUntis antwortete nicht vollständig (\(first)). Bitte gleich nochmal aktualisieren."
            } else if filled == 0 {
                msg = "Dein Plan enthält keine Lehrkräfte, und sie stehen in keinem für dein Konto abrufbaren Klassen- oder Fachplan (\(loaded) Pläne geprüft)."
            }
            if let msg { result.notice = result.notice.map { "\($0) \(msg)" } ?? msg }
        }
    }

    func timetableRaw(_ q: Query) async throws -> TimetableResult {
        let type = q.type
        var attempts: [String] = []
        let found = try? await findInCatalog(type, q.id, q.short)
        let resource = found.map { Res(type: $0.type, id: $0.id, short: $0.short, long: $0.long, display: $0.display) }
            ?? Res(type: type, id: q.id, short: q.short ?? "", display: q.short ?? "")
        var forbidden = false

        if let id = q.id {
            // 1. REST
            do {
                let days = try await restTimetable(type: type, ids: [id], start: q.start, end: q.end, timetableType: q.my ? "MY_TIMETABLE" : "STANDARD")
                if !allDaysForbidden(days) { return TimetableResult(days: days, source: "rest", resource: resource, attempts: attempts) }
                forbidden = true
                attempts.append("REST: keine Berechtigung")
            } catch {
                if isForbidden(error) { forbidden = true }
                attempts.append("REST: \(errMsg(error))")
            }
            // 2. JSON-RPC
            if ["CLASS", "TEACHER", "SUBJECT", "ROOM", "STUDENT"].contains(type) {
                do {
                    let days = try await rpcTimetable(type: type, id: id, start: q.start, end: q.end)
                    return TimetableResult(days: days, source: "rpc", resource: resource, attempts: attempts)
                } catch {
                    if isForbidden(error) { forbidden = true }
                    attempts.append("JSON-RPC: \(errMsg(error))")
                }
            }
        }

        // 3. Abgeleitet aus den Klassenplänen
        if ["TEACHER", "ROOM", "SUBJECT"].contains(type) {
            let idx = try await classIndex(q.start, q.end)
            let match = resMatcher(q.id, resource.short.isEmpty ? q.short : resource.short)
            let lessons = idx.lessons.filter { $0.bucket(type).contains(where: match) }
            let days = Dates.range(q.start, q.end).map { date in
                RawDay(date: date, lessons: lessons.filter { $0.date == date }, backEntries: idx.backEntries[date] ?? [])
            }
            let notice = "\(forbidden ? "Dein Konto darf diesen Plan nicht direkt abrufen. " : "")Zusammengesetzt aus \(idx.sources)"
                + "\(idx.failed.isEmpty ? "" : " (\(idx.failed.count) Klassen nicht abrufbar)"). Aufsichten und Termine, die in keinem dieser Pläne stehen, fehlen hier."
            return TimetableResult(days: days, source: "derived", resource: resource, attempts: attempts, notice: notice)
        }
        throw UntisError("Stundenplan nicht verfügbar. \(attempts.joined(separator: " | "))", kind: forbidden ? "NoRight" : "unavailable")
    }

    /// Lädt mehrere Pläne per REST (`resources` als wiederholter Parameter). Ordnet der Server die Tage
    /// nicht eindeutig zu oder fehlen IDs, wird einzeln nachgeladen.
    func restMulti(_ type: String, _ ids: [Int], _ start: String, _ end: String) async throws -> (byId: [Int: [RawDay]], failedIds: Set<Int>) {
        var byId: [Int: [RawDay]] = [:]
        var failedIds = Set<Int>()
        // Gesperrter Plantyp (z. B. Fachpläne für Schüler): nach 3 Ablehnungen ohne Erfolg nicht weiterfragen
        var denied = 0
        var deniedError: Error?
        let single: @EngineActor (Int) async throws -> Void = { [self] id in
            if type != "CLASS", denied >= 3, byId.isEmpty, let deniedError { throw deniedError }
            do {
                byId[id] = try await restTimetable(type: type, ids: [id], start: start, end: end)
            } catch {
                if isNoRight(error) {
                    denied += 1
                    deniedError = error
                }
                throw error
            }
        }
        var missing = ids
        if !client.restSingleOnly, ids.count > 1 {
            let batches = ids.chunked(restBatch)
            let res = await pool(batches, concurrency) { [self] b, _ -> [Int] in
                if b.count == 1 {
                    try await single(b[0])
                    return []
                }
                let days = try await restTimetable(type: type, ids: b, start: start, end: end)
                let tagged = days.allSatisfy { $0.resourceId != nil }
                if tagged {
                    for d in days {
                        if let rid = d.resourceId, b.contains(rid) { byId[rid, default: []].append(d) }
                    }
                }
                return b.filter { byId[$0] == nil }
            }
            // Manche Server nehmen nur einen Plan je Anfrage an („Exactly one resource required“) –
            // dann für diese Sitzung nur noch einzeln fragen
            if res.contains(where: { $0.error.map(isSingleOnlyError) ?? false }) { client.restSingleOnly = true }
            if res.allSatisfy({ !$0.isOK }), !client.restSingleOnly, let e = res.first?.error { throw e }
            missing = res.enumerated().flatMap { i, r in r.value ?? batches[i] }
        }
        // einzelne Anfragen sind klein – etwas mehr parallel, damit z. B. „Wer ist wo?“ nicht zu lange lädt
        let again = await pool(missing, client.restSingleOnly ? concurrency + 2 : concurrency) { id, _ in try await single(id) }
        for (i, r) in again.enumerated() where !r.isOK { failedIds.insert(missing[i]) }
        if !missing.isEmpty, byId.isEmpty, again.allSatisfy({ !$0.isOK }), let e = again.first?.error { throw e }
        return (byId, failedIds)
    }

    /// Lehrerpläne nennen an manchen Schulen keine Klassen. Fehlen sie, kommen sie aus den Klassenplänen:
    /// gleiche Zeit und gleiche Lehrkraft, bei mehreren Treffern bevorzugt mit gleichem Fach bzw. Raum.
    func classesFromIndex(_ result: TimetableResult, _ q: Query) async throws {
        func live(_ refs: [Res]) -> [Res] { refs.filter { !$0.isRemoved } }
        func needs(_ l: RawLesson) -> Bool {
            live(l.classes).isEmpty && l.type != "BREAK_SUPERVISION" && (!l.subjects.isEmpty || !l.rooms.isEmpty)
        }
        let missing = result.days.flatMap(\.lessons).filter(needs)
        if missing.isEmpty { return }
        let me = try await findInCatalog("TEACHER", q.id, q.short)
        let myId = me?.id ?? q.id, myShort = (me?.short ?? q.short ?? "").lowercased()
        // auch als ersetzte Lehrkraft (Vertretung): die Stunde steht dann als Entfall im eigenen Plan
        func isMe(_ r: Res) -> Bool { (myId != nil && r.id == myId) || (!myShort.isEmpty && r.short.lowercased() == myShort) }
        let index = try await classIndex(result.days.first?.date ?? q.start, result.days.last?.date ?? q.end)
        var byTime: [String: [RawLesson]] = [:]
        for c in index.lessons where !live(c.classes).isEmpty { byTime["\(c.date) \(c.start)", default: []].append(c) }
        func shorts(_ refs: [Res]) -> Set<String> { Set(live(refs).map { $0.short.lowercased() }.filter { !$0.isEmpty }) }
        for l in missing {
            // Stunden der Lehrkraft (auch vertretene), notfalls nur über Fach/Raum zur selben Zeit
            let same = byTime["\(l.date) \(l.start)"] ?? []
            var hits = same.filter { $0.teachers.contains(where: isMe) }
            if hits.count > 1 {
                let subjects = shorts(l.subjects), rooms = shorts(l.rooms)
                let better = hits.filter { !shorts($0.subjects).isDisjoint(with: subjects) || !shorts($0.rooms).isDisjoint(with: rooms) }
                if !better.isEmpty { hits = better }
            }
            for h in hits {
                for c in live(h.classes) where !l.classes.contains(where: { ($0.id != nil && $0.id == c.id) || $0.short.lowercased() == c.short.lowercased() }) {
                    l.classes.append(c.copy())
                }
            }
            // Jahrgangsstufe („10“) neben der Klasse („10a“) weglassen: der Stufenplan enthält die Klassenstunden mit
            let names = l.classes.map { $0.short.lowercased() }
            l.classes.removeAll { c in
                let n = c.short.lowercased()
                return n.range(of: "^\\d{1,2}$", options: .regularExpression) != nil && names.contains { $0 != n && $0.hasPrefix(n) }
            }
        }
    }

    /// Alle sichtbaren Klassen-, Fach- und Raumpläne eines Zeitraums, zusammengeführt (Grundlage für
    /// Lehrer-/Raumsuche). Wird wochenweise geladen und zwischengespeichert.
    func classIndex(_ start: String, _ end: String) async throws -> ClassIndex {
        try checkRange(start, end)
        return try await cached("idx:\(start):\(end)", ttl: TTL.index) { [self] in
            var weeks: [String] = []
            var m = Dates.mondayOf(start)
            while m <= end {
                weeks.append(m)
                m = Dates.addDays(m, 7)
            }
            var parts: [ClassIndex] = []
            for w in weeks { parts.append(try await weekIndex(w)) }
            var backEntries: [String: [BackEntry]] = [:]
            for p in parts { for (k, v) in p.backEntries where k >= start && k <= end && backEntries[k] == nil { backEntries[k] = v } }
            let first = parts[0]
            return ClassIndex(
                lessons: sortLessons(parts.flatMap(\.lessons).filter { $0.date >= start && $0.date <= end }),
                backEntries: backEntries,
                classCount: first.classCount, subjectCount: first.subjectCount, roomCount: first.roomCount,
                failed: parts.flatMap(\.failed).uniqued()
            )
        }
    }

    private func weekIndex(_ monday: String) async throws -> ClassIndex {
        try await cached("widx:\(monday)", ttl: TTL.index * 3) { [self] in
            let start = monday
            let end = Dates.addDays(monday, 6)
            let entries = (try? await baseCatalog().entries) ?? catalogFromMasterData(master)
            let classes = entries.filter { $0.type == "CLASS" && $0.id != nil && $0.viewable != false }
            // Fach- und Raumpläne nur, wenn die Filterliste sie für das Konto anbietet (wie in der App)
            let subjects = Array(entries.filter { $0.type == "SUBJECT" && $0.id != nil && $0.viewable == true }.prefix(250))
            let rooms = Array(entries.filter { $0.type == "ROOM" && $0.id != nil && $0.viewable == true }.prefix(250))
            if classes.isEmpty && subjects.isEmpty && rooms.isEmpty { throw UntisError("Keine Klassenpläne sichtbar", kind: "unavailable") }
            var keyOrder: [String] = []
            var byKey: [String: RawLesson] = [:]
            var backEntries: [String: [BackEntry]] = [:]
            var failed: [String] = []
            func sameRef(_ a: Res, _ b: Res) -> Bool {
                (a.id != nil && b.id != nil && a.id == b.id) || (!a.short.isEmpty && !b.short.isEmpty && a.short.lowercased() == b.short.lowercased())
            }
            func add(_ days: [RawDay], _ owner: CatEntry?, _ ownerType: String) -> Int {
                var found = 0
                for d in days {
                    if !d.backEntries.isEmpty, backEntries[d.date] == nil { backEntries[d.date] = d.backEntries }
                    for l in d.lessons {
                        found += 1
                        // Der eigene Plan nennt das Element selbst oft nicht (Klasse im Klassenplan, Raum im Raumplan …)
                        if let owner {
                            let ownerRes = Res(type: ownerType, id: owner.id, short: owner.short, long: owner.long, display: owner.display)
                            let listType = ownerType == "CLASS" ? "CLASS" : ownerType == "SUBJECT" ? "SUBJECT" : "ROOM"
                            if !l.bucket(listType).contains(where: { sameRef($0, ownerRes) }) { l.append(ownerRes, to: listType) }
                            l.key = lessonKey(l)
                        }
                        guard let prev = byKey[l.key] else {
                            byKey[l.key] = l
                            keyOrder.append(l.key)
                            continue
                        }
                        for f in ["CLASS", "TEACHER", "ROOM", "SUBJECT"] {
                            for r in l.bucket(f) where !prev.bucket(f).contains(where: { sameRef($0, r) }) { prev.append(r, to: f) }
                        }
                    }
                }
                return found
            }

            // Klassen: erst REST, was dort fehlt per JSON-RPC
            var todo = classes
            if !classes.isEmpty {
                let w = await plansWeek("CLASS", classes.compactMap(\.id), monday)
                for c in classes { if let days = w.plans[c.id!] { _ = add(days, c, "CLASS") } }
                todo = classes.filter { w.failed.contains($0.id!) }
            }
            if !todo.isEmpty {
                let res = await pool(todo, concurrency) { [self] c, _ in try await rpcTimetable(type: "CLASS", id: c.id!, start: start, end: end) }
                for (i, r) in res.enumerated() {
                    if let days = r.value { _ = add(days, todo[i], "CLASS") } else { failed.append(todo[i].short) }
                }
            }
            // Fach- und Raumpläne (nur REST, mehrere je Anfrage): enthalten auch Kurse ohne Klasse (MSS)
            var counts = ["SUBJECT": 0, "ROOM": 0]
            for (type, list) in [("SUBJECT", subjects), ("ROOM", rooms)] {
                if list.isEmpty || client.restDisabledReason != nil { continue }
                // Raumpläne nur, wenn Fachpläne nichts liefern (spart viele Anfragen)
                if type == "ROOM", counts["SUBJECT"]! > 0 { continue }
                let w = await plansWeek(type, list.compactMap(\.id), monday)
                for e in list where add(w.plans[e.id!] ?? [], e, type) > 0 { counts[type]! += 1 }
            }
            if !classes.isEmpty, failed.count == classes.count, counts["SUBJECT"] == 0, counts["ROOM"] == 0 {
                throw UntisError("Klassenpläne nicht abrufbar", kind: "unavailable")
            }
            let lessons = keyOrder.map { byKey[$0]! }
            try? await nameRefs(lessons)
            return ClassIndex(lessons: sortLessons(lessons), backEntries: backEntries,
                              classCount: classes.count - failed.count, subjectCount: counts["SUBJECT"]!, roomCount: counts["ROOM"]!, failed: failed)
        }
    }

    /// Übersicht „Wer ist wann wo?“ für alle Lehrer (oder Räume) in einem Zeitraum
    func overview(type: String, start: String, end: String) async throws -> OverviewResult {
        try checkRange(start, end)
        return try await cached("ov:\(type):\(start):\(end)", ttl: TTL.index) { [self] in try await overviewUncached(type: type, start: start, end: end) }
    }

    private func overviewUncached(type: String, start: String, end: String) async throws -> OverviewResult {
        let entries = try await catalog().entries
        let list = entries.filter { $0.type == type }
        let direct = list.filter { $0.id != nil && $0.viewable == true }
        // Direkt über REST, wenn der Server die Pläne dieses Typs freigibt
        if client.restDisabledReason == nil, !direct.isEmpty, Double(direct.count) >= Double(list.count) * 0.8 {
            if let r = try? await restMulti(type, direct.compactMap(\.id), start, end) {
                let forbidden = r.byId.values.allSatisfy(allDaysForbidden)
                if r.failedIds.isEmpty, !r.byId.isEmpty, !forbidden {
                    return OverviewResult(source: "rest", notice: nil, resources: direct.map { d in
                        (d, sortLessons((r.byId[d.id!] ?? []).filter { !$0.notAllowed }.flatMap(\.lessons)))
                    })
                }
            }
        }
        // Sonst aus den Klassenplänen
        let idx = try await classIndex(start, end)
        var order: [String] = []
        var groups: [String: (resource: CatEntry, lessons: [RawLesson])] = [:]
        func groupKey(_ id: Int?, _ short: String) -> String { id.map { "i:\($0)" } ?? "n:\(short.lowercased())" }
        for e in list {
            let k = groupKey(e.id, e.short)
            if groups[k] == nil { order.append(k) }
            groups[k] = (e, [])
        }
        for l in idx.lessons {
            for r in l.bucket(type) where !r.isRemoved {
                var key: String?
                if let id = r.id, groups["i:\(id)"] != nil { key = "i:\(id)" }
                if key == nil {
                    key = order.first { k in
                        let s = groups[k]!.resource.short
                        return !s.isEmpty && s.lowercased() == r.short.lowercased()
                    }
                }
                if key == nil {
                    let k = groupKey(r.id, r.short)
                    let e = CatEntry(type: type, id: r.id, short: r.short, long: r.long, display: r.display.isEmpty ? r.short : r.display, source: "derived")
                    if groups[k] == nil { order.append(k) }
                    groups[k] = (e, [])
                    key = k
                }
                groups[key!]!.lessons.append(l)
            }
        }
        return OverviewResult(
            source: "derived",
            notice: "Aus \(idx.sources) zusammengesetzt\(idx.failed.isEmpty ? "" : " (\(idx.failed.count) Klassen nicht abrufbar)").",
            resources: order.map { (groups[$0]!.resource, sortLessons(groups[$0]!.lessons)) }
        )
    }

    // MARK: Weitere Funktionen

    func freeRooms(_ startDateTime: String, _ endDateTime: String) async throws -> FreeRoomsResult {
        let sdt = startDateTime.slice(0, 16)
        let edt = endDateTime.slice(0, 16)
        let entries = (try? await catalog().entries) ?? []
        var attempts: [String] = []
        func extra(_ id: Int?) -> (String?, Int?) {
            guard let m = entries.first(where: { $0.type == "ROOM" && $0.id == id && id != nil }) else { return (nil, nil) }
            return (m.building, m.capacity)
        }
        do {
            let rooms = try await client.availableRooms(sdt, edt)
            return FreeRoomsResult(source: "rest", notice: nil, rooms: uniqueRooms(rooms.array.map { r in
                let id = r["id"].int
                let x = extra(id)
                return RoomInfo(id: id, short: r["name"].str, long: r["longName"].str, display: r["displayName"].or(r["longName"]).or(r["name"]).str, building: x.0, capacity: x.1)
            }))
        } catch {
            attempts.append("REST: \(errMsg(error))")
        }
        do {
            let r = try await client.getAvailableRoomsRpc("\(sdt)Z", "\(edt)Z")
            let ids = r["roomIds"].array.compactMap(\.int)
            return FreeRoomsResult(source: "rpc", notice: nil, rooms: uniqueRooms(ids.map { id in
                let m = entries.first { $0.type == "ROOM" && ($0.id == id || ($0.aliasIds ?? []).contains(id)) }
                let x = extra(id)
                let short = m.map { $0.short.isEmpty ? "#\(id)" : $0.short } ?? "#\(id)"
                let display = m.flatMap { [$0.display, $0.short].first { !$0.isEmpty } } ?? "#\(id)"
                return RoomInfo(id: id, short: short, long: m?.long ?? "", display: display, building: x.0, capacity: x.1)
            }))
        } catch {
            attempts.append("JSON-RPC: \(errMsg(error))")
        }
        // Ableitung: Räume ohne Stunde laut Klassenplänen
        let date = sdt.slice(0, 10)
        let from = sdt.slice(11, 16)
        let to = edt.slice(11, 16)
        let idx = try await classIndex(date, date)
        var busy = Set<String>()
        for l in idx.lessons where l.date == date && l.status != "CANCELLED" && l.start < to && l.end > from {
            for r in l.rooms where !r.isRemoved { busy.insert(r.short.lowercased()) }
        }
        let rooms = entries.filter { $0.type == "ROOM" && !busy.contains($0.short.lowercased()) }
            .map { RoomInfo(id: $0.id, short: $0.short, long: $0.long, display: $0.display, building: $0.building, capacity: $0.capacity) }
        return FreeRoomsResult(source: "derived", notice: "Ohne Stunde laut Klassenplänen (Buchungen/Sperren unbekannt). \(attempts.joined(separator: " | "))", rooms: rooms)
    }

    func periodDetails(_ ids: [Int]) async throws -> [(id: String, data: JSON)] {
        let r = try await client.getPeriodData(ids)
        return r["dataByTTId"].fields
    }

    func messagesOfDay(_ date: String) async throws -> [(subject: String, body: String)] {
        let r = try await client.getMessagesOfDay(date)
        return r["messages"].array.map { ($0["subject"].str, $0["body"].str) }
    }

    func exams(type: String, id: Int, start: String, end: String) async throws -> [ExamInfo] {
        let r = try await client.getExams(type: type, id: id, startDate: start, endDate: end)
        return r["exams"].array.map { x in
            let sdt = x["startDateTime"].string, edt = x["endDateTime"].string
            return ExamInfo(
                id: x["id"].str, name: x["name"].str, type: x["examType"].str, text: x["text"].str,
                date: sdt.map { $0.slice(0, 10) }, start: sdt.map { $0.slice(11, 16) }, end: edt.map { $0.slice(11, 16) },
                subject: masterIdx.get("SUBJECT", x["subjectId"].int)["name"].string,
                teachers: x["teacherIds"].array.map { t in masterIdx.get("TEACHER", t.int)["name"].string ?? "#\(t.str)" },
                rooms: x["roomIds"].array.map { t in masterIdx.get("ROOM", t.int)["name"].string ?? "#\(t.str)" }
            )
        }
    }
}

/// Gleich benannte Räume (doppelt angelegt) nur einmal zeigen
private func uniqueRooms(_ rooms: [RoomInfo]) -> [RoomInfo] {
    func norm(_ v: String) -> String { Pattern("\\s+").replace(v, with: " ").trimmed.lowercased() }
    var seen = Set<String>()
    return rooms.filter { r in seen.insert("\(norm(r.short))|\(norm(r.long.isEmpty ? r.display : r.long))").inserted }
}

func resMatcher(_ id: Int?, _ short: String?) -> (Res) -> Bool {
    let s = (short ?? "").lowercased()
    return { r in !r.isRemoved && ((id != nil && r.id == id) || (!s.isEmpty && r.short.lowercased() == s)) }
}

/// Lehrer/Räume/Fächer, die in Klassenplänen vorkommen → Katalog-Einträge
func derivedCatalog(_ lessons: [RawLesson]) -> [CatEntry] {
    var order: [String] = []
    var seen: [String: CatEntry] = [:]
    for l in lessons {
        for r in l.teachers + l.rooms + l.subjects where !r.short.isEmpty {
            let k = "\(r.type):\(r.id.map(String.init) ?? "n:\(r.short)")"
            if seen[k] == nil {
                seen[k] = CatEntry(type: r.type, id: r.id, short: r.short, long: r.long, display: [r.display, r.long, r.short].first { !$0.isEmpty }, source: "derived")
                order.append(k)
            }
        }
    }
    return order.map { seen[$0]! }
}

import Foundation

// Wandelt die beiden Datenformate von WebUntis in ein gemeinsames Modell um:
//   REST  view/v1/timetable/entries → { days: [{ gridEntries: [...] }] }
//   RPC   getTimetable2017          → { periods: [...] } + Stammdaten
//
// Stunden und Elemente sind Klassen (Referenzen): Die Fachlogik ergänzt Namen und Lehrkräfte
// nachträglich an Ort und Stelle, auch in zwischengespeicherten Plänen.

let resourceTypes = ["CLASS", "TEACHER", "SUBJECT", "ROOM", "STUDENT", "RESOURCE"]

/// Lehrkraft, Klasse, Raum, Fach … in einer Stunde
final class Res {
    var type: String
    var id: Int?
    var short: String
    var long: String
    var display: String
    /// "regular", "added" oder "removed"
    var state: String
    var replaced: Res?

    init(type: String, id: Int?, short: String, long: String = "", display: String = "", state: String = "regular", replaced: Res? = nil) {
        self.type = type
        self.id = id
        self.short = short
        self.long = long
        self.display = display
        self.state = state
        self.replaced = replaced
    }

    func copy() -> Res {
        Res(type: type, id: id, short: short, long: long, display: display, state: state, replaced: replaced?.copy())
    }

    var isRemoved: Bool { state == "removed" }
}

struct RawHomework {
    var text: String
    var endDate: String
}

final class RawLesson {
    var key = ""
    var date = ""
    var start = ""
    var end = ""
    var type = "NORMAL_TEACHING_PERIOD"
    var status = "REGULAR"
    var statusDetail: String?
    var subjects: [Res] = []
    var teachers: [Res] = []
    var rooms: [Res] = []
    var classes: [Res] = []
    var others: [Res] = []
    /// lesson, info, substitution, notes, bookedBy, staffNotes, other, exam
    var texts: [String: String] = [:]
    var color: String?
    var icons: [String] = []
    var periodIds: [Int] = []
    var lessonId: Int?
    var moved: (date: String?, start: String?, end: String?)?
    var link: String?
    var name: String?
    var source: String
    var homeWorks: [RawHomework] = []
    /// Bezeichnung aus der Prüfungsliste („Klausur“)
    var examLabel: String?

    init(source: String) { self.source = source }

    /// Kopie mit eigenen Listen (Elemente geteilt) – wie `{ ...l, teachers: [...l.teachers] }`
    func shallowCopy() -> RawLesson {
        let l = RawLesson(source: source)
        l.key = key; l.date = date; l.start = start; l.end = end; l.type = type; l.status = status
        l.statusDetail = statusDetail; l.subjects = subjects; l.teachers = teachers; l.rooms = rooms
        l.classes = classes; l.others = others; l.texts = texts; l.color = color; l.icons = icons
        l.periodIds = periodIds; l.lessonId = lessonId; l.moved = moved; l.link = link; l.name = name
        l.homeWorks = homeWorks; l.examLabel = examLabel
        return l
    }

    /// Tiefe Kopie (wie `JSON.parse(JSON.stringify(l))`)
    func deepCopy() -> RawLesson {
        let l = shallowCopy()
        l.subjects = subjects.map { $0.copy() }
        l.teachers = teachers.map { $0.copy() }
        l.rooms = rooms.map { $0.copy() }
        l.classes = classes.map { $0.copy() }
        l.others = others.map { $0.copy() }
        return l
    }

    func bucket(_ type: String) -> [Res] {
        switch type {
        case "TEACHER": return teachers
        case "SUBJECT": return subjects
        case "ROOM": return rooms
        case "CLASS": return classes
        default: return others
        }
    }

    func append(_ r: Res, to type: String) {
        switch type {
        case "TEACHER": teachers.append(r)
        case "SUBJECT": subjects.append(r)
        case "ROOM": rooms.append(r)
        case "CLASS": classes.append(r)
        default: others.append(r)
        }
    }

    func setBucket(_ type: String, _ list: [Res]) {
        switch type {
        case "TEACHER": teachers = list
        case "SUBJECT": subjects = list
        case "ROOM": rooms = list
        case "CLASS": classes = list
        default: others = list
        }
    }
}

struct BackEntry {
    var type: String
    var name: String
}

final class RawDay {
    var date: String
    var status: String
    var resourceId: Int?
    var lessons: [RawLesson]
    var dayEntries: [String]
    var backEntries: [BackEntry]

    init(date: String, status: String = "REGULAR", resourceId: Int? = nil, lessons: [RawLesson] = [], dayEntries: [String] = [], backEntries: [BackEntry] = []) {
        self.date = date
        self.status = status
        self.resourceId = resourceId
        self.lessons = lessons
        self.dayEntries = dayEntries
        self.backEntries = backEntries
    }

    func deepCopy() -> RawDay {
        RawDay(date: date, status: status, resourceId: resourceId, lessons: lessons.map { $0.deepCopy() }, dayEntries: dayEntries, backEntries: backEntries)
    }

    var notAllowed: Bool { status.hasPrefix("NOT_ALLOWED") }
}

// MARK: - Zeiten

/// "2026-11-02T08:00", "2026-11-02T08:00Z", "2026-11-02T08:00:00+01:00" → Datum und Uhrzeit (Wanduhrzeit der Schule)
func splitDateTime(_ s: String?) -> (date: String?, time: String?) {
    guard let s, let m = Pattern("^(\\d{4}-\\d{2}-\\d{2})[T ](\\d{1,2}):(\\d{2})").exec(s), let d = m[1], let h = m[2], let mi = m[3] else {
        return (nil, nil)
    }
    return (d, "\(pad2(h)):\(mi)")
}

private func pad2(_ s: String) -> String { s.count < 2 ? String(repeating: "0", count: 2 - s.count) + s : s }

/// "T08:00", "08:00", "800", 800 → "08:00"
func normTime(_ t: JSON) -> String? {
    if t.isNull { return nil }
    let s = t.str
    if let m = Pattern("(\\d{1,2}):(\\d{2})").exec(s), let h = m[1], let mi = m[2] { return "\(pad2(h)):\(mi)" }
    let digits = s.filter(\.isNumber)
    if let m = Pattern("^(\\d{1,2})(\\d{2})$").exec(digits), let h = m[1], let mi = m[2] { return "\(pad2(h)):\(mi)" }
    return nil
}

func toMinutes(_ hhmm: String) -> Int {
    let p = hhmm.split(separator: ":").map { Int($0) ?? 0 }
    return (p.first ?? 0) * 60 + (p.count > 1 ? p[1] : 0)
}

// MARK: - REST

private let typeMap: [String: String] = [
    "TEACHER": "TEACHER", "SUBJECT": "SUBJECT", "ROOM": "ROOM", "CLASS": "CLASS", "KLASSE": "CLASS",
    "STUDENT_GROUP": "CLASS", "CLASS_STUDENT_GROUP": "CLASS", "STUDENT": "STUDENT", "RESOURCE": "RESOURCE",
    "INFO": "INFO", "DEPARTMENT": "OTHER",
]

private func restRes(_ dto: JSON, state: String? = nil) -> Res? {
    guard dto.truthy else { return nil }
    let type = typeMap[dto["type"].str] ?? "OTHER"
    let st = state ?? (dto["status"].string == "REMOVED" ? "removed" : dto["status"].string == "ADDED" ? "added" : "regular")
    return Res(
        type: type,
        id: dto["id"].int,
        short: dto["shortName"].or(dto["displayName"]).str,
        long: dto["longName"].str,
        display: dto["displayName"].or(dto["longName"]).or(dto["shortName"]).str,
        state: st
    )
}

/// REST-Eintrag (gridEntry) → Stunde
func fromRestGridEntry(_ e: JSON, dayDate: String?) -> RawLesson {
    let l = RawLesson(source: "rest")
    let s = splitDateTime(e["duration"]["start"].string)
    let en = splitDateTime(e["duration"]["end"].string)
    l.date = s.date ?? dayDate ?? ""
    l.start = s.time ?? ""
    l.end = en.time ?? ""
    l.type = e["type"].nonEmpty ?? "NORMAL_TEACHING_PERIOD"
    l.status = e["status"].nonEmpty ?? "REGULAR"
    l.statusDetail = e["statusDetail"].nonEmpty
    l.color = e["color"].nonEmpty
    l.icons = e["icons"].array.map(\.str)
    l.periodIds = e["ids"].array.compactMap(\.int)
    l.link = e["link"].nonEmpty
    l.name = e["name"].nonEmpty
    if e["moved"].truthy {
        let ms = splitDateTime(e["moved"]["start"].string)
        let me = splitDateTime(e["moved"]["end"].string)
        l.moved = (ms.date, ms.time, me.time)
    }
    var info = ""
    for i in 1...7 {
        for pair in e["position\(i)"].array {
            let cur = restRes(pair["current"])
            let rem = restRes(pair["removed"], state: "removed")
            if let cur, let rem {
                cur.state = "added"
                cur.replaced = rem
            }
            guard let res = cur ?? rem else { continue }
            if res.type == "INFO" {
                info = [info, res.display.isEmpty ? res.long : res.display].filter { !$0.isEmpty }.joined(separator: " · ")
                continue
            }
            l.append(res, to: res.type)
        }
    }
    var texts: [String: String] = [:]
    if let t = e["lessonText"].nonEmpty { texts["lesson"] = t }
    if let t = e["lessonInfo"].nonEmpty {
        texts["info"] = [info, t].filter { !$0.isEmpty }.joined(separator: " · ")
    } else if !info.isEmpty {
        texts["info"] = info
    }
    if let t = e["substitutionText"].nonEmpty { texts["substitution"] = t }
    if let t = e["notesAll"].nonEmpty { texts["notes"] = t }
    if let t = e["userName"].nonEmpty { texts["bookedBy"] = t }
    let kinds = ["LESSON_INFO": "info", "SUBSTITUTION_TEXT": "substitution", "NOTES_FOR_ALL": "notes", "NOTES_FOR_STAFF": "staffNotes", "BOOKING_USER": "bookedBy"]
    for t in e["texts"].array {
        guard let text = t["text"].nonEmpty else { continue }
        let k = kinds[t["type"].str] ?? "other"
        if let prev = texts[k], !prev.isEmpty {
            if !prev.contains(text) { texts[k] = "\(prev) · \(text)" }
        } else {
            texts[k] = text
        }
    }
    l.texts = texts
    l.key = lessonKey(l)
    return l
}

/// REST-Antwort timetable/entries → Tage
func fromRestEntries(_ dto: JSON) -> [RawDay] {
    dto["days"].array.map { d in
        let date: String? = d["date"].truthy ? d["date"].str.slice(0, 10) : nil
        let lessons = d["gridEntries"].array.map { fromRestGridEntry($0, dayDate: date) }.filter { !$0.start.isEmpty && !$0.end.isEmpty }
        return RawDay(
            date: date ?? "",
            status: d["status"].nonEmpty ?? "REGULAR",
            resourceId: d["resource"]["id"].int,
            lessons: lessons,
            dayEntries: d["dayEntries"].array.map { $0["name"].str },
            backEntries: d["backEntries"].array.map { BackEntry(type: $0["type"].str, name: $0["longName"].or($0["shortName"]).str) }
        )
    }
}

// MARK: - JSON-RPC

/// Stammdaten nach Typ und ID
struct MasterIndex {
    var byType: [String: [Int: JSON]] = ["TEACHER": [:], "CLASS": [:], "ROOM": [:], "SUBJECT": [:], "STUDENT": [:]]

    init() {}

    init(_ md: JSON) { merge(md) }

    mutating func merge(_ md: JSON) {
        let lists = [("TEACHER", "teachers"), ("CLASS", "klassen"), ("ROOM", "rooms"), ("SUBJECT", "subjects"), ("STUDENT", "students")]
        for (type, field) in lists {
            for x in md[field].array {
                if let id = x["id"].int { byType[type, default: [:]][id] = x }
            }
        }
    }

    func get(_ type: String, _ id: Int?) -> JSON {
        guard let id else { return .null }
        return byType[type]?[id] ?? .null
    }
}

private func rpcName(_ type: String, _ m: JSON, _ id: Int) -> (short: String, long: String, display: String) {
    guard m.truthy else {
        let s = id != 0 ? "#\(id)" : "?"
        return (s, "", s)
    }
    let first = m["firstName"].str, last = m["lastName"].str
    if type == "TEACHER" {
        let long = [first, last].filter { !$0.isEmpty }.joined(separator: " ")
        let display = !last.isEmpty ? "\(last)\(first.isEmpty ? "" : ", \(first)")" : m["name"].str
        return (m["name"].or(m["lastName"]).str, long.isEmpty ? m["longName"].str : long, display)
    }
    if type == "STUDENT" {
        return (last, [first, last].filter { !$0.isEmpty }.joined(separator: " "), [last, first].filter { !$0.isEmpty }.joined(separator: ", "))
    }
    return (m["name"].str, m["longName"].str, m["longName"].or(m["name"]).str)
}

private func rpcRes(_ type: String, _ id: Int, _ idx: MasterIndex, _ state: String) -> Res {
    let t = typeMap[type] ?? "OTHER"
    let n = rpcName(t, idx.get(t, id), id)
    return Res(type: t, id: id, short: n.short, long: n.long, display: n.display, state: state)
}

/// JSON-RPC-Stunde (period) → Stunde
func fromRpcPeriod(_ p: JSON, _ idx: MasterIndex) -> RawLesson {
    let l = RawLesson(source: "rpc")
    let s = splitDateTime(p["startDateTime"].string)
    let e = splitDateTime(p["endDateTime"].string)
    l.date = s.date ?? ""
    l.start = s.time ?? ""
    l.end = e.time ?? ""
    l.periodIds = p["id"].int.map { [$0] } ?? []
    l.lessonId = p["lessonId"].int.flatMap { $0 == 0 ? nil : $0 }
    l.color = p["backColor"].nonEmpty
    let flags = Set(p["is"].array.map(\.str))
    if flags.contains("CANCELLED") { l.status = "CANCELLED" } else if flags.contains("IRREGULAR") { l.status = "CHANGED" }
    if flags.contains("EXAM") || p["exam"].truthy { l.type = "EXAM" } else if flags.contains("BREAK_SUPERVISION") { l.type = "BREAK_SUPERVISION" }
    for el in p["elements"].array {
        let id = el["id"].int ?? 0
        let org = el["orgId"].int ?? 0
        let res: Res
        if id != 0, org != 0, org != id {
            res = rpcRes(el["type"].str, id, idx, "added")
            res.replaced = rpcRes(el["type"].str, org, idx, "removed")
        } else if id == 0, org != 0 {
            res = rpcRes(el["type"].str, org, idx, "removed")
        } else {
            res = rpcRes(el["type"].str, id, idx, "regular")
        }
        l.append(res, to: res.type)
    }
    var texts: [String: String] = [:]
    if let t = p["text"]["lesson"].nonEmpty { texts["lesson"] = t }
    if let t = p["text"]["substitution"].nonEmpty { texts["substitution"] = t }
    if let t = p["text"]["info"].nonEmpty { texts["info"] = t }
    if p["exam"].truthy {
        texts["exam"] = [p["exam"]["examtype"], p["exam"]["name"], p["exam"]["text"]].compactMap(\.nonEmpty).joined(separator: " – ")
    }
    l.texts = texts
    if !p["homeWorks"].array.isEmpty { l.icons.append("HOMEWORK") }
    if p["isOnlinePeriod"].truthy { l.icons.append("ONLINE") }
    l.homeWorks = p["homeWorks"].array.map { RawHomework(text: $0["text"].str, endDate: $0["endDate"].str) }
    l.key = lessonKey(l)
    return l
}

/// GetTimetableResponse → Tage (gleiche Form wie fromRestEntries)
func fromRpcTimetable(_ result: JSON, _ idx: MasterIndex, start: String, end: String) -> [RawDay] {
    var byDate: [String: RawDay] = [:]
    for d in Dates.range(start, end) { byDate[d] = RawDay(date: d) }
    for p in result["timetable"]["periods"].array {
        let l = fromRpcPeriod(p, idx)
        guard !l.date.isEmpty, !l.start.isEmpty else { continue }
        if byDate[l.date] == nil { byDate[l.date] = RawDay(date: l.date) }
        byDate[l.date]!.lessons.append(l)
    }
    for h in result["masterData"]["holidays"].array {
        let hs = h["startDate"].str.slice(0, 10), he = h["endDate"].str.slice(0, 10)
        guard !hs.isEmpty, !he.isEmpty else { continue }
        for (d, day) in byDate where d >= hs && d <= he {
            day.backEntries.append(BackEntry(type: "HOLIDAY", name: h["longName"].or(h["name"]).str))
        }
    }
    return byDate.values.sorted { $0.date < $1.date }
}

// MARK: - Hilfen

func lessonKey(_ l: RawLesson) -> String {
    func ids(_ a: [Res]) -> String {
        a.filter { !$0.isRemoved }.map { $0.short.isEmpty ? ($0.id.map(String.init) ?? "") : $0.short }.sorted().joined(separator: ",")
    }
    return [l.date, l.start, l.end, ids(l.subjects), ids(l.teachers), ids(l.rooms), l.status].joined(separator: "|")
}

func sortLessons(_ lessons: [RawLesson]) -> [RawLesson] {
    lessons.jsSorted { a, b in
        let c = jsCompare(a.date, b.date)
        if c != 0 { return c }
        let d = jsCompare(a.start, b.start)
        return d != 0 ? d : jsCompare(a.end, b.end)
    }
}

// MARK: - Katalog (Lehrkräfte, Klassen, Räume …)

final class CatEntry {
    var type: String
    var id: Int?
    var short: String
    var long: String
    var display: String
    /// true = laut Server abrufbar, nil = unbekannt
    var viewable: Bool?
    var source: String
    var sources: [String] = []
    var aliasIds: [Int]?
    var departments: [String]?
    /// Klassen eines Schülers (Kürzel)
    var classes: [String]?
    var building: String?
    var capacity: Int?

    init(type: String, id: Int?, short: String?, long: String?, display: String?, viewable: Bool? = nil, source: String) {
        self.type = type
        self.id = id
        self.short = short ?? ""
        self.long = long ?? ""
        let d = display ?? ""
        self.display = !d.isEmpty ? d : (!self.long.isEmpty ? self.long : self.short)
        self.viewable = viewable
        self.source = source
    }

    func copy() -> CatEntry {
        let c = CatEntry(type: type, id: id, short: short, long: long, display: display, viewable: viewable, source: source)
        c.sources = sources; c.aliasIds = aliasIds; c.departments = departments; c.classes = classes
        c.building = building; c.capacity = capacity
        return c
    }

    /// Leere Felder aus einem anderen Eintrag übernehmen (wie die Schleife über Object.entries)
    func fill(from o: CatEntry) {
        if id == nil { id = o.id }
        if short.isEmpty { short = o.short }
        if long.isEmpty { long = o.long }
        if display.isEmpty { display = o.display }
        if viewable == nil { viewable = o.viewable }
        if source.isEmpty { source = o.source }
        if aliasIds == nil, let a = o.aliasIds { aliasIds = a }
        if departments == nil { departments = o.departments }
        if classes == nil { classes = o.classes }
        if building == nil || building == "" { building = o.building }
        if capacity == nil { capacity = o.capacity }
    }
}

/// Stammdaten (JSON-RPC) → Katalog-Einträge
func catalogFromMasterData(_ md: JSON) -> [CatEntry] {
    var out: [CatEntry] = []
    // viewable bleibt bewusst nil (= unbekannt): Die App listet diese Elemente, also werden sie gezeigt.
    // Ob ein Plan wirklich ladbar ist, entscheidet der Server beim Abruf (sonst greift die Ableitung).
    for t in md["teachers"].array where t["active"].bool != false {
        let first = t["firstName"].str, last = t["lastName"].str
        let long = [first, last].filter { !$0.isEmpty }.joined(separator: " ")
        let display = !last.isEmpty ? "\(last)\(first.isEmpty ? "" : ", \(first)")" : t["name"].str
        out.append(CatEntry(type: "TEACHER", id: t["id"].int, short: t["name"].str, long: long, display: display, source: "rpc"))
    }
    for (type, field) in [("CLASS", "klassen"), ("ROOM", "rooms"), ("SUBJECT", "subjects")] {
        for k in md[field].array where k["active"].bool != false {
            let name = k["name"].str, long = k["longName"].str
            out.append(CatEntry(type: type, id: k["id"].int, short: name, long: long, display: !long.isEmpty ? "\(name) – \(long)" : name, source: "rpc"))
        }
    }
    return out
}

/// REST-Filterliste → Katalog-Einträge (alle sind laut Server einsehbar)
func catalogFromFilter(_ dto: JSON) -> [CatEntry] {
    var out: [CatEntry] = []
    func mk(_ type: String, _ r: JSON) -> CatEntry {
        let e = CatEntry(type: type, id: r["id"].int, short: r["shortName"].str, long: r["longName"].str,
                         display: r["displayName"].or(r["longName"]).or(r["shortName"]).str, viewable: true, source: "rest")
        out.append(e)
        return e
    }
    for t in dto["teachers"].array where t["teacher"].truthy {
        mk("TEACHER", t["teacher"]).departments = t["departments"].array.map { $0["displayName"].or($0["shortName"]).str }
    }
    for c in dto["classes"].array where c["class"].truthy { _ = mk("CLASS", c["class"]) }
    for r in dto["rooms"].array where r["room"].truthy {
        let e = mk("ROOM", r["room"])
        e.building = r["building"]["displayName"].nonEmpty
        e.capacity = r["capacity"].int
    }
    for s in dto["subjects"].array where s["subject"].truthy {
        mk("SUBJECT", s["subject"]).departments = s["departments"].array.compactMap { $0["displayName"].or($0["longName"]).or($0["shortName"]).nonEmpty }
    }
    for s in dto["students"].array where s["student"].truthy {
        mk("STUDENT", s["student"]).classes = s["classes"].array.compactMap { $0["class"]["shortName"].nonEmpty }
    }
    for r in dto["resources"].array where r["resource"].truthy { _ = mk("RESOURCE", r["resource"]) }
    return out
}

/// Fügt Katalog-Listen zusammen (frühere Listen haben Vorrang, spätere ergänzen fehlende Felder).
func mergeCatalog(_ lists: [CatEntry]...) -> [CatEntry] { mergeCatalog(lists) }

func mergeCatalog(_ lists: [[CatEntry]]) -> [CatEntry] {
    var order: [String] = []
    var map: [String: CatEntry] = [:]
    for list in lists {
        for e in list {
            let k = "\(e.type):\(e.id.map(String.init) ?? "n:\(e.short)")"
            if let prev = map[k] {
                prev.fill(from: e)
                if e.viewable == true { prev.viewable = true }
                if !prev.sources.contains(e.source) { prev.sources.append(e.source) }
            } else {
                let c = e.copy()
                c.sources = [e.source]
                map[k] = c
                order.append(k)
            }
        }
    }
    return dedupeCatalog(order.map { map[$0]! }).stableSorted { a, b in
        if a.type != b.type { return a.type < b.type }
        return a.display.germanCompare(b.display) == .orderedAscending
    }
}

/// Doppelte Einträge zusammenführen: gleicher Typ und gleiches Kürzel, wenn
/// – einer davon keine ID hat (nur aus Stundenplänen bekannt) oder
/// – es Räume mit gleichem Namen sind (in WebUntis doppelt angelegt; zeigen denselben Plan).
/// Fächer, Klassen und Lehrkräfte mit eigener ID bleiben immer getrennt: In der Oberstufe gibt es
/// z. B. in jeder Jahrgangsstufe einen Kurs „ML1“ – gleiches Kürzel, verschiedene Kurse.
/// Räume mit gleichem Kürzel, aber verschiedenem Namen (z. B. 002 in zwei Gebäuden) bleiben getrennt.
/// IDs der zusammengeführten Einträge stehen in `aliasIds`.
func dedupeCatalog(_ entries: [CatEntry]) -> [CatEntry] {
    func norm(_ v: String) -> String { Pattern("\\s+").replace(v, with: " ").trimmed.lowercased() }
    var order: [String] = []
    var groups: [String: [CatEntry]] = [:]
    for e in entries {
        var k = "\(e.type)|\(norm(e.short))"
        if norm(e.short).isEmpty { k += "|\(order.count)" }
        if groups[k] == nil {
            groups[k] = []
            order.append(k)
        }
        groups[k]!.append(e)
    }
    func merge(_ keep: CatEntry, _ other: CatEntry) {
        keep.fill(from: other)
        if other.viewable == true { keep.viewable = true }
        for src in other.sources where !keep.sources.contains(src) { keep.sources.append(src) }
        if let oid = other.id, oid != keep.id {
            keep.aliasIds = (keep.aliasIds ?? []) + [oid]
        }
        for a in other.aliasIds ?? [] where !(keep.aliasIds ?? []).contains(a) {
            keep.aliasIds = (keep.aliasIds ?? []) + [a]
        }
    }
    var out: [CatEntry] = []
    for k in order {
        let list = groups[k]!
        if list.count == 1 {
            out.append(list[0])
            continue
        }
        // bevorzugt: mit ID, abrufbar, aus mehr Quellen
        let ranked = list.jsSorted { a, b in
            let id = (b.id != nil ? 1 : 0) - (a.id != nil ? 1 : 0)
            if id != 0 { return id }
            let v = (b.viewable == true ? 1 : 0) - (a.viewable == true ? 1 : 0)
            if v != 0 { return v }
            return b.sources.count - a.sources.count
        }
        var kept: [CatEntry] = []
        for e in ranked {
            let same = kept.first { k in
                e.id == nil || k.id == nil
                    || (e.type == "ROOM" && norm(k.long.isEmpty ? k.display : k.long) == norm(e.long.isEmpty ? e.display : e.long))
            }
            if let same {
                merge(same, e)
            } else {
                let c = e.copy()
                kept.append(c)
            }
        }
        out.append(contentsOf: kept)
    }
    return out
}

struct TimeGridDay {
    var day: String
    var units: [(label: String, start: String, end: String)]
}

/// Zeitraster der Stammdaten
func timeGridFromMasterData(_ md: JSON) -> [TimeGridDay] {
    md["timeGrid"]["days"].array.map { d in
        TimeGridDay(day: d["day"].str, units: d["units"].array.compactMap { u in
            guard let s = normTime(u["startTime"]), let e = normTime(u["endTime"]) else { return nil }
            return (u["label"].str, s, e)
        })
    }
}

/// TimetableConfig (REST view/v1/timetable/grid) → gleiche Form
func timeGridFromConfig(_ cfg: JSON) -> [TimeGridDay] {
    let defs = cfg["formatDefinitions"].array
    guard let fd = defs.first(where: { !$0["timeGridSlots"].array.isEmpty }) ?? defs.first else { return [] }
    let map = ["MO": "MON", "TU": "TUE", "WE": "WED", "TH": "THU", "FR": "FRI", "SA": "SAT", "SU": "SUN"]
    let units: [(label: String, start: String, end: String)] = fd["timeGridSlots"].array.compactMap { s in
        guard let st = normTime(s["duration"]["start"]), let en = normTime(s["duration"]["end"]) else { return nil }
        let label = s["name"].nonEmpty ?? (s["number"].isNull ? "" : s["number"].str)
        return (label, st, en)
    }
    let days = fd["timeGridDays"].isArray ? fd["timeGridDays"].array.map(\.str) : ["MO", "TU", "WE", "TH", "FR"]
    return days.map { TimeGridDay(day: map[$0] ?? $0, units: units) }
}

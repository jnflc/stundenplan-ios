import Foundation

// MARK: - Fehler

/// Fehler der Engine mit Art (`kind`), z. B. "InvalidPassword", "Require2FactorAuthenticationToken",
/// "NoRight", "session". Die Oberfläche zeigt `message` an.
struct UntisError: Error, LocalizedError {
    var message: String
    var kind: String
    var code: Int?
    var status: Int?
    var data: JSON = .null

    init(_ message: String, kind: String = "untis", code: Int? = nil, status: Int? = nil, data: JSON = .null) {
        self.message = message
        self.kind = kind
        self.code = code
        self.status = status
        self.data = data
    }

    var errorDescription: String? { message }
}

func errMsg(_ e: Error) -> String {
    if let u = e as? UntisError { return u.message }
    return (e as? LocalizedError)?.errorDescription ?? String(describing: e)
}

// MARK: - Reguläre Ausdrücke

/// Kleine Hülle um NSRegularExpression (läuft auch unter Linux für die Tests)
struct Pattern {
    let re: NSRegularExpression

    init(_ pattern: String, ignoreCase: Bool = false) {
        // Muster sind fest im Code – ein Fehler hier ist ein Programmierfehler
        re = try! NSRegularExpression(pattern: pattern, options: ignoreCase ? [.caseInsensitive] : [])
    }

    func test(_ s: String) -> Bool {
        re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    /// Gruppen des ersten Treffers (0 = ganzer Treffer), fehlende Gruppen als nil
    func exec(_ s: String) -> [String?]? {
        guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            guard r.location != NSNotFound, let range = Range(r, in: s) else { return nil }
            return String(s[range])
        }
    }

    func replace(_ s: String, with template: String) -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    /// Ersetzen mit Funktion (Gruppen wie bei `exec`)
    func replace(_ s: String, _ fn: ([String?]) -> String) -> String {
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let groups: [String?] = (0..<m.numberOfRanges).map { i in
                let r = m.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            out += fn(groups)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }

    static func escape(_ s: String) -> String { NSRegularExpression.escapedPattern(for: s) }
}

// MARK: - Texte

extension String {
    /// Teilstring wie `slice(from, to)` in JavaScript (nach Zeichen)
    func slice(_ from: Int, _ to: Int? = nil) -> String {
        let chars = Array(self)
        let n = chars.count
        var a = from < 0 ? max(0, n + from) : min(from, n)
        var b = to.map { $0 < 0 ? max(0, n + $0) : min($0, n) } ?? n
        if b < a { b = a }
        a = min(a, n)
        return String(chars[a..<b])
    }

    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Wie `encodeURIComponent`
    var uriComponentEncoded: String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        return addingPercentEncoding(withAllowedCharacters: allowed) ?? self
    }

    /// Wie `decodeURIComponent` (bei ungültiger Kodierung unverändert)
    var uriComponentDecoded: String { removingPercentEncoding ?? self }

    /// Vergleich wie `localeCompare(…, 'de', { numeric: true })`
    func germanCompare(_ other: String) -> ComparisonResult {
        compare(other, options: [.caseInsensitive, .numeric, .diacriticInsensitive], range: nil, locale: Locale(identifier: "de_DE"))
    }

    /// Erster Buchstabe groß, Rest klein
    var capitalizedFirst: String {
        guard let f = first else { return self }
        return String(f).uppercased() + dropFirst().lowercased()
    }
}

/// Formularkodierung wie `URLSearchParams.toString()` (Leerzeichen → +)
func formEncode(_ s: String) -> String {
    let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789*-._ ")
    return (s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s).replacingOccurrences(of: " ", with: "+")
}

func formQuery(_ pairs: [(String, String)]) -> String {
    pairs.map { "\(formEncode($0.0))=\(formEncode($0.1))" }.joined(separator: "&")
}

/// Liest eine Formular-Query (`a=1&b=x+y`) wie `URLSearchParams`
func parseFormQuery(_ q: String) -> [(String, String)] {
    var s = q
    if s.hasPrefix("?") { s.removeFirst() }
    return s.split(separator: "&", omittingEmptySubsequences: true).map { part in
        let kv = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        let dec = { (x: Substring) in String(x).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String(x) }
        return (dec(kv[0]), kv.count > 1 ? dec(kv[1]) : "")
    }
}

// MARK: - Listen

extension Array {
    /// Stabil sortieren (wie `Array.prototype.sort` in JavaScript)
    func stableSorted(by less: (Element, Element) -> Bool) -> [Element] {
        enumerated().sorted { a, b in
            if less(a.element, b.element) { return true }
            if less(b.element, a.element) { return false }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// Stabil sortieren mit Vergleichsfunktion wie in JavaScript (< 0, 0, > 0)
    func jsSorted(_ cmp: (Element, Element) -> Int) -> [Element] {
        stableSorted { cmp($0, $1) < 0 }
    }

    func chunked(_ n: Int) -> [[Element]] {
        stride(from: 0, to: count, by: n).map { Array(self[$0..<Swift.min($0 + n, count)]) }
    }
}

extension Sequence where Element: Hashable {
    /// Doppelte entfernen, Reihenfolge erhalten
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}

/// Vergleich von Texten für `jsSorted` (wie `localeCompare` für einfache Texte)
func jsCompare(_ a: String, _ b: String) -> Int { a < b ? -1 : (a > b ? 1 : 0) }

// MARK: - Datum (immer als Text JJJJ-MM-TT)

enum Dates {
    private static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    static func parse(_ s: String) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return utc.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12))
    }

    static func format(_ d: Date) -> String {
        let c = utc.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func addDays(_ s: String, _ n: Int) -> String {
        guard let d = parse(s), let r = utc.date(byAdding: .day, value: n, to: d) else { return s }
        return format(r)
    }

    /// Wochentag 0 = Montag … 6 = Sonntag
    static func weekdayIndex(_ s: String) -> Int {
        guard let d = parse(s) else { return 0 }
        return (utc.component(.weekday, from: d) + 5) % 7
    }

    static func mondayOf(_ s: String) -> String { addDays(s, -weekdayIndex(s)) }

    static func range(_ start: String, _ end: String) -> [String] {
        guard !start.isEmpty, !end.isEmpty, parse(start) != nil, parse(end) != nil else { return [] }
        var out: [String] = []
        var d = start
        while d <= end, out.count < 4000 {
            out.append(d)
            d = addDays(d, 1)
        }
        return out
    }

    /// Zeitzone der Schule (für Tests über SCHOOL_TZ änderbar)
    static var schoolTimeZone: TimeZone {
        if let tz = ProcessInfo.processInfo.environment["SCHOOL_TZ"], let z = TimeZone(identifier: tz) { return z }
        return TimeZone(identifier: "Europe/Berlin") ?? .current
    }

    static func today(_ now: Date = Date()) -> String {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = schoolTimeZone
        let p = c.dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    /// Minuten seit Mitternacht in der Zeitzone der Schule
    static func nowMinutes(_ now: Date = Date()) -> Int {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = schoolTimeZone
        let p = c.dateComponents([.hour, .minute], from: now)
        return (p.hour ?? 0) * 60 + (p.minute ?? 0)
    }

    static func isDate(_ s: String) -> Bool { Pattern("^\\d{4}-\\d{2}-\\d{2}$").test(s) }
}

/// Millisekunden seit 1970 (wie `Date.now()`)
func nowMs() -> Double { (Date().timeIntervalSince1970 * 1000).rounded(.down) }

/// "2026-11-30T10:05:00.123Z"
func isoTimestamp(_ d: Date = Date()) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    f.timeZone = TimeZone(identifier: "UTC")
    return f.string(from: d)
}

// MARK: - Nebenläufigkeit

/// Alles in der Engine läuft auf diesem Actor – wie in JavaScript nacheinander, nur an `await`
/// verschränkt. So braucht der Zustand (Zwischenspeicher, Sitzungen) keine weiteren Sperren.
@globalActor
actor EngineActor {
    static let shared = EngineActor()
}

enum Outcome<T> {
    case ok(T)
    case failed(Error)

    var value: T? { if case let .ok(v) = self { return v } else { return nil } }
    var error: Error? { if case let .failed(e) = self { return e } else { return nil } }
    var isOK: Bool { value != nil }
}

/// Höchstens `limit` Aufgaben gleichzeitig; Ergebnisse in der Reihenfolge der Eingabe
@EngineActor
func pool<T, R>(_ items: [T], _ limit: Int, _ fn: @escaping @EngineActor (T, Int) async throws -> R) async -> [Outcome<R>] {
    var out = [Outcome<R>?](repeating: nil, count: items.count)
    var next = 0
    await withTaskGroup(of: (Int, Outcome<R>).self) { group in
        func start() {
            guard next < items.count else { return }
            let idx = next
            let item = items[idx]
            next += 1
            group.addTask { @EngineActor in
                do { return (idx, .ok(try await fn(item, idx))) } catch { return (idx, .failed(error)) }
            }
        }
        for _ in 0..<min(limit, items.count) { start() }
        while let (idx, r) = await group.next() {
            out[idx] = r
            start()
        }
    }
    return out.map { $0! }
}

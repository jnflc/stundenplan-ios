import Foundation

/// JSON-Wert wie in JavaScript: Antworten von WebUntis sind locker aufgebaut (Felder fehlen, mal Zahl,
/// mal Text). Zugriffe auf fehlende Felder liefern `.null` statt eines Fehlers. Die Reihenfolge der
/// Felder bleibt erhalten.
enum JSON: Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([(String, JSON)])

    static func == (a: JSON, b: JSON) -> Bool {
        switch (a, b) {
        case (.null, .null): return true
        case let (.bool(x), .bool(y)): return x == y
        case let (.number(x), .number(y)): return x == y
        case let (.string(x), .string(y)): return x == y
        case let (.array(x), .array(y)): return x == y
        case let (.object(x), .object(y)):
            return x.count == y.count && zip(x, y).allSatisfy { $0.0 == $1.0 && $0.1 == $1.1 }
        default: return false
        }
    }

    // MARK: Zugriff

    subscript(key: String) -> JSON {
        if case let .object(fields) = self { return fields.first { $0.0 == key }?.1 ?? .null }
        return .null
    }

    subscript(index: Int) -> JSON {
        if case let .array(items) = self, index >= 0, index < items.count { return items[index] }
        return .null
    }

    var isNull: Bool { if case .null = self { return true } else { return false } }

    /// Feld vorhanden (auch wenn null)? Wie `key in obj`.
    func has(_ key: String) -> Bool {
        if case let .object(fields) = self { return fields.contains { $0.0 == key } }
        return false
    }

    var keys: [String] {
        if case let .object(fields) = self { return fields.map(\.0) }
        return []
    }

    var fields: [(String, JSON)] {
        if case let .object(fields) = self { return fields }
        return []
    }

    /// Text, falls es ein Text ist
    var string: String? { if case let .string(s) = self { return s } else { return nil } }
    var number: Double? { if case let .number(n) = self { return n } else { return nil } }
    var bool: Bool? { if case let .bool(b) = self { return b } else { return nil } }

    /// Ganze Zahl (auch aus Text wie "42")
    var int: Int? {
        switch self {
        case let .number(n): return n.isFinite && n == n.rounded() && abs(n) < 9e15 ? Int(n) : nil
        case let .string(s): return Int(s.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    var array: [JSON] { if case let .array(a) = self { return a } else { return [] } }
    var isArray: Bool { if case .array = self { return true } else { return false } }
    var isObject: Bool { if case .object = self { return true } else { return false } }

    /// Wahrheitswert wie in JavaScript ("" , 0, null, false sind falsch; Objekte/Listen wahr)
    var truthy: Bool {
        switch self {
        case .null: return false
        case let .bool(b): return b
        case let .number(n): return n != 0 && !n.isNaN
        case let .string(s): return !s.isEmpty
        case .array, .object: return true
        }
    }

    /// `a || b`
    func or(_ other: @autoclosure () -> JSON) -> JSON { truthy ? self : other() }

    /// Text wie `String(v)` in JavaScript, null → ""
    var str: String {
        switch self {
        case .null: return ""
        case let .bool(b): return b ? "true" : "false"
        case let .number(n): return JSON.formatNumber(n)
        case let .string(s): return s
        case .array(let a): return a.map { $0.isNull ? "" : $0.str }.joined(separator: ",")
        case .object: return "[object Object]"
        }
    }

    /// Text, falls wahr (`x || null` für Texte)
    var nonEmpty: String? { truthy ? str : nil }

    // MARK: Erzeugen

    init(_ value: String?) { self = value.map { .string($0) } ?? .null }
    init(_ value: Int?) { self = value.map { .number(Double($0)) } ?? .null }
    init(_ value: Bool) { self = .bool(value) }

    static func obj(_ fields: [(String, JSON?)]) -> JSON {
        .object(fields.compactMap { k, v in v.map { (k, $0) } })
    }

    // MARK: Parsen und Ausgeben

    static func parse(_ text: String) throws -> JSON {
        var p = Parser(Array(text.utf8))
        p.skipWhitespace()
        let v = try p.value()
        p.skipWhitespace()
        guard p.atEnd else { throw ParseError() }
        return v
    }

    static func parse(_ data: Data) throws -> JSON {
        try parse(String(decoding: data, as: UTF8.self))
    }

    /// Wie `JSON.stringify`
    var serialized: String {
        var out = ""
        write(into: &out)
        return out
    }

    private func write(into out: inout String) {
        switch self {
        case .null: out += "null"
        case let .bool(b): out += b ? "true" : "false"
        case let .number(n): out += n.isFinite ? JSON.formatNumber(n) : "null"
        case let .string(s): JSON.quote(s, into: &out)
        case let .array(a):
            out += "["
            for (i, v) in a.enumerated() {
                if i > 0 { out += "," }
                v.write(into: &out)
            }
            out += "]"
        case let .object(fields):
            out += "{"
            for (i, (k, v)) in fields.enumerated() {
                if i > 0 { out += "," }
                JSON.quote(k, into: &out)
                out += ":"
                v.write(into: &out)
            }
            out += "}"
        }
    }

    static func formatNumber(_ n: Double) -> String {
        if n.isNaN { return "NaN" }
        if n == n.rounded(), abs(n) < 1e16 { return String(Int64(n)) }
        return String(n)
    }

    private static func quote(_ s: String, into out: inout String) {
        out += "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if u.value < 0x20 {
                    out += String(format: "\\u%04x", u.value)
                } else {
                    out.unicodeScalars.append(u)
                }
            }
        }
        out += "\""
    }

    struct ParseError: Error {}

    private struct Parser {
        let b: [UInt8]
        var i = 0
        init(_ bytes: [UInt8]) { b = bytes }

        var atEnd: Bool { i >= b.count }

        mutating func skipWhitespace() {
            while i < b.count, [0x20, 0x09, 0x0A, 0x0D].contains(b[i]) { i += 1 }
        }

        mutating func value() throws -> JSON {
            guard i < b.count else { throw ParseError() }
            switch b[i] {
            case UInt8(ascii: "{"): return try object()
            case UInt8(ascii: "["): return try array()
            case UInt8(ascii: "\""): return .string(try string())
            case UInt8(ascii: "t"): try literal("true"); return .bool(true)
            case UInt8(ascii: "f"): try literal("false"); return .bool(false)
            case UInt8(ascii: "n"): try literal("null"); return .null
            default: return try number()
            }
        }

        mutating func literal(_ word: String) throws {
            let w = Array(word.utf8)
            guard i + w.count <= b.count, Array(b[i..<i + w.count]) == w else { throw ParseError() }
            i += w.count
        }

        mutating func object() throws -> JSON {
            i += 1
            var fields: [(String, JSON)] = []
            skipWhitespace()
            if i < b.count, b[i] == UInt8(ascii: "}") { i += 1; return .object(fields) }
            while true {
                skipWhitespace()
                guard i < b.count, b[i] == UInt8(ascii: "\"") else { throw ParseError() }
                let key = try string()
                skipWhitespace()
                guard i < b.count, b[i] == UInt8(ascii: ":") else { throw ParseError() }
                i += 1
                skipWhitespace()
                let v = try value()
                if let idx = fields.firstIndex(where: { $0.0 == key }) { fields[idx].1 = v } else { fields.append((key, v)) }
                skipWhitespace()
                guard i < b.count else { throw ParseError() }
                if b[i] == UInt8(ascii: ",") { i += 1; continue }
                if b[i] == UInt8(ascii: "}") { i += 1; return .object(fields) }
                throw ParseError()
            }
        }

        mutating func array() throws -> JSON {
            i += 1
            var items: [JSON] = []
            skipWhitespace()
            if i < b.count, b[i] == UInt8(ascii: "]") { i += 1; return .array(items) }
            while true {
                skipWhitespace()
                items.append(try value())
                skipWhitespace()
                guard i < b.count else { throw ParseError() }
                if b[i] == UInt8(ascii: ",") { i += 1; continue }
                if b[i] == UInt8(ascii: "]") { i += 1; return .array(items) }
                throw ParseError()
            }
        }

        mutating func hex4() throws -> UInt32 {
            guard i + 4 <= b.count, let v = UInt32(String(decoding: b[i..<i + 4], as: UTF8.self), radix: 16) else { throw ParseError() }
            i += 4
            return v
        }

        mutating func string() throws -> String {
            i += 1
            var bytes: [UInt8] = []
            while i < b.count {
                let c = b[i]
                if c == UInt8(ascii: "\"") {
                    i += 1
                    return String(decoding: bytes, as: UTF8.self)
                }
                if c == UInt8(ascii: "\\") {
                    i += 1
                    guard i < b.count else { throw ParseError() }
                    let e = b[i]
                    i += 1
                    switch e {
                    case UInt8(ascii: "n"): bytes.append(0x0A)
                    case UInt8(ascii: "t"): bytes.append(0x09)
                    case UInt8(ascii: "r"): bytes.append(0x0D)
                    case UInt8(ascii: "b"): bytes.append(0x08)
                    case UInt8(ascii: "f"): bytes.append(0x0C)
                    case UInt8(ascii: "u"):
                        var code = try hex4()
                        if (0xD800..<0xDC00).contains(code), i + 6 <= b.count, b[i] == UInt8(ascii: "\\"), b[i + 1] == UInt8(ascii: "u") {
                            i += 2
                            let low = try hex4()
                            if (0xDC00..<0xE000).contains(low) {
                                code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                            }
                        }
                        let scalar = Unicode.Scalar(code) ?? "\u{FFFD}"
                        bytes.append(contentsOf: Array(String(Character(scalar)).utf8))
                    default: bytes.append(e)
                    }
                    continue
                }
                bytes.append(c)
                i += 1
            }
            throw ParseError()
        }

        mutating func number() throws -> JSON {
            let start = i
            while i < b.count, "+-0123456789.eE".utf8.contains(b[i]) { i += 1 }
            guard i > start, let n = Double(String(decoding: b[start..<i], as: UTF8.self)) else { throw ParseError() }
            return .number(n)
        }
    }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
    ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral {
    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int) { self = .number(Double(value)) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(arrayLiteral elements: JSON...) { self = .array(elements) }
    init(dictionaryLiteral elements: (String, JSON)...) { self = .object(elements) }
    init(nilLiteral: ()) { self = .null }
}

extension JSON {
    /// Aus Swift-Werten (z. B. Argumenten der Oberfläche: [String: Any])
    static func from(any value: Any?) -> JSON {
        switch value {
        case nil: return .null
        case let v as JSON: return v
        case is NSNull: return .null
        case let v as String: return .string(v)
        case let v as Bool where type(of: v) == Bool.self: return .bool(v)
        case let v as Int: return .number(Double(v))
        case let v as Double: return .number(v)
        case let v as NSNumber:
            #if canImport(ObjectiveC)
            if CFGetTypeID(v) == CFBooleanGetTypeID() { return .bool(v.boolValue) }
            #endif
            return .number(v.doubleValue)
        case let v as [Any?]: return .array(v.map { from(any: $0) })
        case let v as [Any]: return .array(v.map { from(any: $0) })
        case let v as [String: Any?]: return .object(v.sorted { $0.key < $1.key }.map { ($0.key, from(any: $0.value)) })
        case let v as [String: Any]: return .object(v.sorted { $0.key < $1.key }.map { ($0.key, from(any: $0.value)) })
        default: return .null
        }
    }
}

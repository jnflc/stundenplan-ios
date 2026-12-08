import Foundation

/// Fächerfilter für einen Stundenplan: nur bestimmte Fächer zeigen (Whitelist) oder bestimmte
/// ausblenden (Blacklist). Gilt je Konto und Plan; für den eigenen Plan auch für Widgets,
/// Mitteilungen und den Kalender-Abgleich. Stunden ohne Fach (z. B. Veranstaltungen) bleiben sichtbar.
struct SubjectFilter: Codable, Hashable {
    enum Mode: String, Codable, CaseIterable {
        case off, include, exclude
    }

    var mode: Mode = .off
    /// Fachkürzel, z. B. "D", "M", "REV"
    var subjects: [String] = []

    var isActive: Bool { mode != .off && (mode == .include || !subjects.isEmpty) }

    /// Soll eine Stunde mit diesen Fächern gezeigt werden?
    func shows(_ lessonSubjects: [String]) -> Bool {
        let names = lessonSubjects.filter { !$0.isEmpty }
        guard isActive, !names.isEmpty else { return true }
        let hit = names.contains { subjects.contains($0) }
        return mode == .include ? hit : !hit
    }
}

enum SubjectFilterStore {
    private static let key = "subjectFilters"

    static func id(accountID: String, type: String, key: String) -> String {
        "\(accountID)|\(type)|\(key)"
    }

    private static var all: [String: Data] {
        get { AppGroup.defaults.dictionary(forKey: key) as? [String: Data] ?? [:] }
        set { AppGroup.defaults.set(newValue, forKey: key) }
    }

    static func load(_ id: String) -> SubjectFilter {
        guard let data = all[id], let f = try? JSONDecoder().decode(SubjectFilter.self, from: data) else { return SubjectFilter() }
        return f
    }

    static func save(_ filter: SubjectFilter, _ id: String) {
        var dict = all
        if filter.mode == .off && filter.subjects.isEmpty {
            dict[id] = nil
        } else if let data = try? JSONEncoder().encode(filter) {
            dict[id] = data
        }
        all = dict
    }

    /// Raumfilter (Karteileichen ausblenden) – einer je Konto
    static func roomFilterID(accountID: String) -> String {
        id(accountID: accountID, type: "ROOMS", key: "*")
    }

    static func removeAll(accountID: String) {
        all = all.filter { !$0.key.hasPrefix("\(accountID)|") }
    }

    /// Filter auf den Schnappschuss des eigenen Plans anwenden (vor dem Speichern für Widgets & Co.)
    static func apply(to snapshot: Snapshot, accountID: String) -> Snapshot {
        let filter = load(id(accountID: accountID, type: snapshot.target.type, key: "i:\(snapshot.target.id)"))
        guard filter.isActive else { return snapshot }
        var s = snapshot
        for i in s.days.indices {
            s.days[i].lessons = s.days[i].lessons.filter { lesson in
                filter.shows(lesson.subject.components(separatedBy: ", "))
            }
        }
        return s
    }
}

extension Lesson {
    var subjectShorts: [String] { subjects.map(\.short).filter { !$0.isEmpty } }
}

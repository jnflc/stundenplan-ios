import Foundation

enum SnapshotStore {
    static var fileURL: URL { AppGroup.containerURL.appendingPathComponent("snapshot.json") }

    static func load() -> Snapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    static func save(_ data: Data) throws {
        try FileManager.default.createDirectory(at: AppGroup.containerURL, withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }
}

extension Snapshot {
    /// Beispieldaten für die Widget-Galerie
    static var preview: Snapshot {
        let today = SchoolTime.dayString(Date())
        func l(_ s: String, _ e: String, _ subj: String, _ long: String, _ t: String, _ r: String, status: String = "REGULAR", old: [String] = []) -> SnapshotLesson {
            SnapshotLesson(date: today, start: s, end: e, type: "NORMAL_TEACHING_PERIOD", status: status, subject: subj, subjectLong: long,
                           teachers: [t], rooms: [r], classes: ["7b"], oldTeachers: old, oldRooms: [], text: "")
        }
        return Snapshot(version: 1, generatedAt: ISO8601DateFormatter().string(from: Date()), school: "Demo-Schule", user: "Beispiel",
                        target: SnapshotTarget(type: "STUDENT", id: "0", label: "Beispiel"), source: "rest",
                        timeGrid: [SnapshotTimeUnit(label: "1", start: "08:00", end: "08:45"), SnapshotTimeUnit(label: "2", start: "08:50", end: "09:35"),
                                   SnapshotTimeUnit(label: "3", start: "09:55", end: "10:40"), SnapshotTimeUnit(label: "4", start: "10:45", end: "11:30")],
                        days: [SnapshotDay(date: today, holiday: nil, lessons: [
                            l("08:00", "08:45", "M", "Mathematik", "MÜL", "104"),
                            l("08:50", "09:35", "D", "Deutsch", "SCH", "104", status: "CHANGED", old: ["WEB"]),
                            l("09:55", "10:40", "E", "Englisch", "WEB", "201", status: "CANCELLED"),
                            l("10:45", "11:30", "BIO", "Biologie", "FIS", "BIO1"),
                        ])])
    }
}

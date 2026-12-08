import Foundation

// Aufrufe der Engine für die Oberfläche. Die Datenmodelle stehen in Engine/Models.swift.

// MARK: - Aufrufe der Engine

enum API {
    static func call<T: Decodable>(_ command: String, _ args: [String: Any] = [:], timeout: TimeInterval = 120) async throws -> T {
        let data = try await Engine.shared.call(command, args, timeout: timeout)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw AppError("Antwort von „\(command)“ nicht lesbar: \(error.localizedDescription)")
        }
    }

    /// Wie `call`, aber mit den gespeicherten Zugangsdaten
    static func authed<T: Decodable>(_ command: String, _ args: [String: Any] = [:], timeout: TimeInterval = 120) async throws -> T {
        guard let creds = Keychain.credsObject() else { throw AppError("Nicht angemeldet", kind: "session") }
        var all = args
        all["creds"] = creds
        return try await call(command, all, timeout: timeout)
    }

    static func schools(_ term: String) async throws -> [School] {
        try await call("schools", ["term": term], timeout: 30)
    }

    static func login(_ args: [String: Any]) async throws -> LoginResult {
        try await call("login", args, timeout: 60)
    }

    static func profile(refresh: Bool = false) async throws -> Profile {
        try await authed("profile", ["refresh": refresh], timeout: 60)
    }

    static func myTimetable(start: String, end: String, childKey: String?) async throws -> Timetable {
        var args: [String: Any] = ["start": start, "end": end]
        if let childKey { args["childKey"] = childKey }
        return try await authed("myTimetable", args)
    }

    static func timetable(_ target: PlanTarget, start: String, end: String) async throws -> Timetable {
        try await authed("timetable", ["type": target.type, "key": target.key, "start": start, "end": end], timeout: 180)
    }

    static func overview(type: String, date: String) async throws -> Overview {
        try await authed("overview", ["type": type, "date": date], timeout: 180)
    }

    static func freeRooms(start: String, end: String) async throws -> FreeRooms {
        try await authed("freeRooms", ["start": start, "end": end], timeout: 180)
    }

    static func period(ids: [Int]) async throws -> [PeriodDetail] {
        struct Result: Decodable { var details: [PeriodDetail] }
        let r: Result = try await authed("period", ["ids": ids])
        return r.details
    }

    static func messages(date: String) async throws -> [DayMessage] {
        struct Result: Decodable { var messages: [DayMessage] }
        let r: Result = try await authed("messages", ["date": date])
        return r.messages
    }

    static func catalog(refresh: Bool = false) async throws -> [CatalogEntry] {
        let r: Catalog = try await authed("catalog", ["refresh": refresh], timeout: 240)
        return r.entries
    }

    /// Sitzung eines Kontos in der Engine verwerfen
    static func logout(_ account: Account? = nil) async {
        var args: [String: Any] = [:]
        if let account { args["creds"] = account.credsObject }
        let _: [String: Bool]? = try? await call("logout", args)
    }

    static func links() async throws -> SchoolLinks {
        try await authed("links", [:], timeout: 60)
    }

    /// Link mit Anmeldung (Single Sign-on) für eine Anwendung der Schule
    static func openLink(_ link: SchoolLink) async throws -> URL {
        struct Result: Decodable { var url: String }
        let r: Result = try await authed("openLink", ["url": link.url], timeout: 60)
        guard let url = URL(string: r.url), url.scheme?.lowercased() == "https" || NativeHTTP.isTestServer(url) else {
            throw AppError("Der Link ist ungültig oder unverschlüsselt.")
        }
        return url
    }

    /// Eigene Stunden, nach denen der Raum am selben Tag frei bleibt (Stühle hochstellen)
    static func chairs(start: String, end: String) async throws -> [ChairLesson] {
        struct Result: Decodable { var lessons: [ChairLesson] }
        let r: Result = try await authed("chairs", ["start": start, "end": end], timeout: 180)
        return r.lessons
    }

    /// Folgt nach der Stunde noch Unterricht in ihren Räumen?
    static func roomAfter(_ lesson: Lesson) async throws -> [RoomAfter] {
        struct Result: Decodable { var rooms: [RoomAfter] }
        let rooms = lesson.rooms.filter { !$0.isRemoved }.map(\.short)
        let r: Result = try await authed("roomAfter", ["date": lesson.date, "rooms": rooms, "after": lesson.end, "periodIds": lesson.periodIds], timeout: 120)
        return r.rooms
    }

    /// Anstehende Klassen-/Kursarbeiten des eigenen Plans
    static func upcomingExams(days: Int = 42) async throws -> [Lesson] {
        struct Result: Decodable { var exams: [Lesson] }
        let r: Result = try await authed("upcomingExams", ["days": days], timeout: 180)
        return r.exams
    }

    /// Fehlersuche: Bericht, wie die Lehrkräfte im eigenen Plan ergänzt werden
    static func diagnoseTeachers(date: String? = nil) async throws -> String {
        struct Result: Decodable { var text: String }
        var args: [String: Any] = [:]
        if let date { args["date"] = date }
        let r: Result = try await authed("diagnoseTeachers", args, timeout: 300)
        return r.text
    }

    /// Passwort ändern. Gibt die (meist unveränderten) Zugangsdaten zurück.
    static func changePassword(current: String, next: String) async throws -> Creds {
        struct Result: Decodable { var ok: Bool; var creds: Creds }
        let r: Result = try await authed("changePassword", ["current": current, "next": next], timeout: 60)
        return r.creds
    }
}

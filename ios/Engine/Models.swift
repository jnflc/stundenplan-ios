import Foundation

// Datenmodelle, die die Engine liefert und die Oberfläche anzeigt.

struct School: Codable, Hashable, Identifiable {
    var displayName: String
    var loginName: String
    var address: String
    var server: String
    var id: String { "\(server)|\(loginName)" }
}

struct Creds: Codable, Hashable {
    var server: String
    var school: String
    var user: String?
    var secret: String?
}

/// Lehrkraft, Klasse, Raum oder Fach in einer Stunde
struct Ref: Codable, Hashable {
    var type: String
    var key: String
    var id: Int?
    var short: String
    var long: String
    var display: String
    /// "regular", "added" (z. B. Vertretung) oder "removed" (entfällt/ersetzt)
    var state: String
    /// Kürzel des ersetzten Elements, z. B. die ursprüngliche Lehrkraft
    var replaced: String
}

struct LessonTexts: Codable, Hashable {
    var substitution: String
    var lesson: String
    var info: String
    var notes: String
    var exam: String
    var bookedBy: String
}

struct Homework: Codable, Hashable {
    var text: String
    var due: String
}

struct Lesson: Codable, Hashable, Identifiable {
    var key: String
    var date: String
    var start: String
    var end: String
    var type: String
    var status: String
    var statusDetail: String
    var title: String
    var subject: String
    var subjects: [Ref]
    var teachers: [Ref]
    var rooms: [Ref]
    var classes: [Ref]
    var others: [Ref]
    var texts: LessonTexts
    var color: String
    var icons: [String]
    var periodIds: [Int]
    var link: String
    var moved: String
    var homework: [Homework]
    /// Klassen-/Kursarbeit („Kursarbeit“, „Klausur“ …), sonst leer
    var exam: String

    var id: String { "\(key)|\(date)|\(start)" }
}

struct PlanDay: Codable, Hashable, Identifiable {
    var date: String
    var status: String
    var holiday: String
    var lessons: [Lesson]
    var entries: [String]
    var id: String { date }
}

struct Timetable: Codable {
    var source: String
    var notice: String
    var resource: Ref
    var days: [PlanDay]
}

struct ProfileTarget: Codable, Hashable {
    var type: String
    var key: String
    var label: String
    var mine: Bool
}

struct ProfileChild: Codable, Hashable, Identifiable {
    var key: String
    var display: String
    var id: String { key }
}

struct TimeUnit: Codable, Hashable {
    var label: String
    var start: String
    var end: String
}

struct Holiday: Codable, Hashable {
    var name: String
    var start: String
    var end: String
}

struct Profile: Codable {
    var displayName: String
    var schoolName: String
    var user: String
    var anonymous: Bool
    var role: String
    var target: ProfileTarget?
    var children: [ProfileChild]
    var units: [TimeUnit]
    var holidays: [Holiday]
}

struct LoginResult: Codable {
    var creds: Creds
    var profile: Profile
}

struct OverviewItem: Codable, Identifiable {
    var resource: Ref
    var lessons: [Lesson]
    var id: String { resource.key }
}

struct Overview: Codable {
    var source: String
    var notice: String
    var items: [OverviewItem]
}

struct FreeRoom: Codable, Hashable, Identifiable {
    var type: String
    var key: String
    var id: Int?
    var short: String
    var long: String
    var display: String
    var state: String
    var replaced: String
    var building: String
    var capacity: Int?
}

struct FreeRooms: Codable {
    var source: String
    var notice: String
    var rooms: [FreeRoom]
}

struct PeriodDetail: Codable, Hashable {
    var id: Int
    var topic: String
    var info: String
    var homework: [Homework]
}

struct DayMessage: Codable, Hashable {
    var subject: String
    var body: String
}

/// Link bzw. Anwendung der Schule (PlatformIntegration aus view/v2/home), z. B. Klassengeld
struct SchoolLink: Codable, Hashable, Identifiable {
    var id: Int
    var name: String
    var icon: String
    var url: String
    /// "WEB" oder "APP"
    var type: String
    var appId: String
    /// auf dem iPhone zu öffnen (hat eine Web-Adresse)
    var usable: Bool
    /// "classMoney", "web" oder "app"
    var kind: String
}

struct SchoolLinks: Codable {
    var schoolName: String
    /// Hinweis für die Fehlersuche, wenn WebUntis keine Links liefert
    var info: String?
    var links: [SchoolLink]
}

/// Eigene Stunde, nach der der Raum am selben Tag frei bleibt
struct ChairLesson: Codable, Hashable {
    var date: String
    var start: String
    var end: String
    var rooms: [String]
    var subject: String
    var key: String
}

/// Unterricht im Raum nach einer Stunde
struct RoomAfter: Codable, Hashable {
    var room: String
    var last: Bool
    var next: SnapshotLesson?
    var source: String
}

/// Ziel eines Stundenplans (für Navigation und Favoriten)
struct PlanTarget: Codable, Hashable {
    var type: String
    var key: String
    var title: String
}

/// Lehrkraft, Klasse, Raum oder Fach für Suche, Spotlight und Siri
struct CatalogEntry: Codable, Hashable {
    var type: String
    var key: String
    var short: String
    var long: String
    var display: String
}

struct Catalog: Codable {
    var entries: [CatalogEntry]
}

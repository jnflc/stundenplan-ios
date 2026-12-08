import AppIntents
import Foundation

// Siri, Kurzbefehle-App, Spotlight-Aktionen und Action-Button.

/// Lehrkraft als Parameter – Vorschläge kommen aus dem zwischengespeicherten Katalog
struct TeacherEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Lehrkraft"
    static let defaultQuery = TeacherQuery()

    var id: String
    var short: String
    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(short)", subtitle: "\(name)")
    }

    init(_ entry: CatalogEntry) {
        id = entry.key
        short = entry.short
        name = entry.long.isEmpty ? entry.display : entry.long
    }
}

struct TeacherQuery: EntityStringQuery {
    func entities(for identifiers: [TeacherEntity.ID]) async throws -> [TeacherEntity] {
        CatalogStore.teachers().filter { identifiers.contains($0.key) }.map(TeacherEntity.init)
    }

    func entities(matching string: String) async throws -> [TeacherEntity] {
        let q = string.lowercased().trimmingCharacters(in: .whitespaces)
        return CatalogStore.teachers()
            .filter { [$0.short, $0.long, $0.display].contains { $0.lowercased().contains(q) } }
            .map(TeacherEntity.init)
    }

    func suggestedEntities() async throws -> [TeacherEntity] {
        CatalogStore.teachers().map(TeacherEntity.init)
    }
}

struct WhereIsResult: Decodable {
    let found: Bool
    let sentence: String
}

struct NextLessonIntent: AppIntent {
    static let title: LocalizedStringResource = "Nächste Stunde"
    static let description: IntentDescription? = IntentDescription("Sagt, welche Stunde gerade läuft oder als Nächstes kommt.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await Refresher.shared.refresh(reason: .intent)
        guard let snapshot = SnapshotStore.load() else {
            return .result(dialog: "Bitte zuerst in der Stundenplan-App anmelden.")
        }
        let text = snapshot.describeNext(at: Date())
        return .result(dialog: "\(text)")
    }
}

struct WhereIsTeacherIntent: AppIntent {
    static let title: LocalizedStringResource = "Wo ist die Lehrkraft?"
    static let description: IntentDescription? = IntentDescription("Sagt, wo eine Lehrkraft gerade Unterricht hat oder wann sie frei ist.")

    @Parameter(title: "Lehrkraft")
    var teacher: TeacherEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Wo ist \(\.$teacher)?")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let creds = Keychain.credsObject() else {
            return .result(dialog: "Bitte zuerst in der Stundenplan-App anmelden.")
        }
        let result = try await Engine.shared.decode(WhereIsResult.self, "whereIs", ["creds": creds, "query": teacher.short])
        let text = result.sentence
        return .result(dialog: "\(text)")
    }
}

struct OpenTeacherPlanIntent: AppIntent {
    static let title: LocalizedStringResource = "Stundenplan einer Lehrkraft öffnen"
    static let description: IntentDescription? = IntentDescription("Öffnet den Stundenplan der Lehrkraft in der App.")
    static let openAppWhenRun = true

    @Parameter(title: "Lehrkraft")
    var teacher: TeacherEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.open(.plan(PlanTarget(type: "TEACHER", key: teacher.id, title: teacher.short)))
        return .result()
    }
}

struct OpenFinderIntent: AppIntent {
    static let title: LocalizedStringResource = "Lehrer finden öffnen"
    static let description: IntentDescription? = IntentDescription("Zeigt, wo alle Lehrkräfte gerade sind.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.open(.finder)
        return .result()
    }
}

struct StundenplanShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: NextLessonIntent(),
                    phrases: ["Nächste Stunde in \(.applicationName)",
                              "Was habe ich als Nächstes in \(.applicationName)"],
                    shortTitle: "Nächste Stunde",
                    systemImageName: "clock")
        AppShortcut(intent: WhereIsTeacherIntent(),
                    phrases: ["Wo ist \(\.$teacher) in \(.applicationName)",
                              "Lehrkraft suchen in \(.applicationName)"],
                    shortTitle: "Wo ist …?",
                    systemImageName: "person.crop.circle.badge.questionmark")
        AppShortcut(intent: OpenTeacherPlanIntent(),
                    phrases: ["Stundenplan von \(\.$teacher) in \(.applicationName)"],
                    shortTitle: "Lehrerplan",
                    systemImageName: "calendar")
        AppShortcut(intent: OpenFinderIntent(),
                    phrases: ["Lehrer finden in \(.applicationName)"],
                    shortTitle: "Lehrer finden",
                    systemImageName: "person.2")
    }
}

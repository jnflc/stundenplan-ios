import Foundation

/// Gemeinsamer Speicher von App und Widget.
///
/// SideStore/AltStore benennen App Groups beim Signieren um (die Bundle-ID bekommt die Team-ID
/// angehängt) und tragen die neuen Kennungen unter `ALTAppGroups` in die Info.plist ein. Deshalb
/// wird zuerst dort nachgesehen und erst dann die ursprüngliche Kennung verwendet.
enum AppGroup {
    static let fallbackIdentifier = "group.de.privat.stundenplan"

    static let identifier: String = {
        var candidates: [String] = []
        if let groups = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] {
            candidates += groups
        }
        // In der Widget-Erweiterung zusätzlich die Info.plist der enthaltenden App lesen
        // (…/Stundenplan.app/PlugIns/StundenplanWidget.appex → …/Stundenplan.app)
        let appURL = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        if appURL.pathExtension == "app",
           let info = NSDictionary(contentsOf: appURL.appendingPathComponent("Info.plist")),
           let groups = info["ALTAppGroups"] as? [String] {
            candidates += groups
        }
        candidates.append(fallbackIdentifier)
        for id in candidates where FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) != nil {
            return id
        }
        return candidates.first ?? fallbackIdentifier
    }()

    /// Ordner im App-Group-Container. Fehlt die App Group (Signatur ohne Berechtigung), wird ein
    /// eigener Ordner verwendet – die App funktioniert dann, nur Widgets sehen keine Daten.
    static var containerURL: URL {
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) {
            return url
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Stundenplan", isDirectory: true)
    }

    static var isAvailable: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) != nil
    }

    static var defaults: UserDefaults {
        UserDefaults(suiteName: identifier) ?? .standard
    }
}

import Foundation
import UserNotifications

/// Abgleich zwischen den Schaltern der App (App Group) und der iOS-App „Einstellungen“
/// (Settings.bundle, Schlüssel „sys.*“ in UserDefaults.standard).
/// Die Ansicht des Stundenplans („planMode“) nutzt in beiden denselben Schlüssel.
enum SystemSettings {
    /// Schalter, die es an beiden Stellen gibt
    static let keys = [Settings.notifications, Settings.wishNotifications, Settings.chairsReminder,
                       Settings.calendarSync, Settings.appLock]

    private static func systemKey(_ key: String) -> String { "sys.\(key)" }
    private static func exportedKey(_ key: String) -> String { "sys.exported.\(key)" }

    /// Wert in der App (Terminwunsch-Mitteilungen sind standardmäßig an)
    static func appValue(_ key: String) -> Bool {
        if key == Settings.wishNotifications {
            return AppGroup.defaults.object(forKey: key) as? Bool ?? true
        }
        return AppGroup.defaults.bool(forKey: key)
    }

    /// App → iOS-Einstellungen
    static func export() {
        let std = UserDefaults.standard
        for key in keys {
            let value = appValue(key)
            std.set(value, forKey: systemKey(key))
            std.set(value, forKey: exportedKey(key))
        }
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        std.set("\(v) (\(b))", forKey: "sys.version")
    }

    /// iOS-Einstellungen → App. Gibt die Schlüssel zurück, die dort geändert wurden.
    static func importChanges() -> Set<String> {
        let std = UserDefaults.standard
        var changed = Set<String>()
        for key in keys {
            guard let system = std.object(forKey: systemKey(key)) as? Bool else { continue }
            let exported = std.object(forKey: exportedKey(key)) as? Bool
            // nur übernehmen, was seit dem letzten Export in den iOS-Einstellungen geändert wurde
            if system != exported, system != appValue(key) {
                AppGroup.defaults.set(system, forKey: key)
                changed.insert(key)
            }
            std.set(system, forKey: exportedKey(key))
        }
        return changed
    }

    /// Mitteilungen erlauben lassen (fragt nur beim ersten Mal)
    static func requestNotifications() async -> Bool {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        default:
            return false
        }
    }
}

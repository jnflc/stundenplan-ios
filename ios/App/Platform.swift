import Foundation
import Security

/// Fehler mit Art (kind) aus der Engine, z. B. "InvalidPassword",
/// "Require2FactorAuthenticationToken", "NoRight", "session".
struct AppError: LocalizedError {
    let message: String
    let kind: String

    init(_ message: String, kind: String = "error") {
        self.message = message
        self.kind = kind
    }

    var errorDescription: String? { message }

    /// Zugangsdaten ungültig → neu anmelden
    var needsLogin: Bool {
        ["InvalidPassword", "RequiredAuthentication", "session"].contains(kind)
    }
}

/// Schlüssel im gemeinsamen UserDefaults (App Group)
enum Settings {
    static let notifications = "notifications"
    static let appLock = "appLock"
    static let lastRefresh = "lastRefresh"
    static let lastCatalog = "lastCatalog"
    static let notified = "notifiedSignatures"
    static let calendarSync = "calendarSync"
    static let calendarIDs = "calendarIDs"
    static let wishNotifications = "wishNotifications"
    static let chairsReminder = "chairsReminder"
}

// MARK: - Netzwerk

enum NativeHTTP {
    /// Nur im Debug-Build für die Oberflächen-Tests: Demo-Server auf diesem Rechner über http
    static func isTestServer(_ url: URL) -> Bool {
        #if DEBUG
        return url.scheme?.lowercased() == "http" && url.host() == "127.0.0.1"
        #else
        return false
        #endif
    }
}

// MARK: - Schlüsselbund

enum Keychain {
    static let service = "de.privat.stundenplan"
    /// Zugangsdaten der Version mit nur einem Konto (wird nach AccountStore übernommen)
    static let legacyCredsAccount = "creds"

    static func read(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ account: String, _ value: String) throws {
        delete(account)
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(value.utf8),
            // auch für die Hintergrundaktualisierung bei gesperrtem Gerät lesbar
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw AppError("Schlüsselbund-Fehler \(status)") }
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    /// Zugangsdaten des aktiven Kontos als Objekt für die Engine
    static func credsObject() -> [String: Any]? {
        AccountStore.active()?.credsObject
    }
}

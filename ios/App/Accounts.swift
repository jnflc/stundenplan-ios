import Foundation

/// Ein angemeldetes Konto (Schule + Benutzer). Mehrere Konten, eines ist aktiv.
struct Account: Codable, Identifiable, Hashable {
    var id: String
    var creds: Creds
    /// Name der Schule für die Anzeige
    var schoolName: String
    /// Name des Benutzers für die Anzeige
    var displayName: String
    var role: String

    var title: String { displayName.isEmpty ? (creds.user ?? "Anonym") : displayName }
    var subtitle: String { schoolName.isEmpty ? creds.school : schoolName }

    /// Gleiches Konto (gleiche Schule, gleicher Benutzer)?
    func sameLogin(as creds: Creds) -> Bool {
        self.creds.server.lowercased() == creds.server.lowercased()
            && self.creds.school.lowercased() == creds.school.lowercased()
            && (self.creds.user ?? "").lowercased() == (creds.user ?? "").lowercased()
    }

    /// Zugangsdaten als Objekt für die Engine
    var credsObject: [String: Any] {
        var o: [String: Any] = ["server": creds.server, "school": creds.school]
        o["user"] = creds.user ?? NSNull()
        o["secret"] = creds.secret ?? NSNull()
        return o
    }
}

/// Konten im Schlüsselbund (Eintrag "accounts"), aktives Konto in den gemeinsamen Einstellungen.
/// Übernimmt beim ersten Start die Zugangsdaten der Version mit nur einem Konto (Eintrag "creds").
enum AccountStore {
    static let keychainAccount = "accounts"
    static let activeKey = "activeAccount"

    static func all() -> [Account] {
        if let json = Keychain.read(keychainAccount), let data = json.data(using: .utf8),
           let list = try? JSONDecoder().decode([Account].self, from: data) {
            return list
        }
        return migrate()
    }

    static func save(_ list: [Account]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        if list.isEmpty {
            Keychain.delete(keychainAccount)
        } else {
            try? Keychain.write(keychainAccount, String(decoding: data, as: UTF8.self))
        }
    }

    static var activeID: String? {
        get { AppGroup.defaults.string(forKey: activeKey) }
        set { AppGroup.defaults.set(newValue, forKey: activeKey) }
    }

    static func active() -> Account? {
        let list = all()
        if let id = activeID, let a = list.first(where: { $0.id == id }) { return a }
        if let first = list.first {
            activeID = first.id
            return first
        }
        return nil
    }

    static func account(id: String) -> Account? {
        all().first { $0.id == id }
    }

    /// Neues Konto speichern bzw. bestehendes (gleiche Schule + Benutzer) ersetzen; wird aktiv.
    @discardableResult
    static func upsert(creds: Creds, profile: Profile) -> Account {
        var list = all()
        let entry: Account
        if let i = list.firstIndex(where: { $0.sameLogin(as: creds) }) {
            list[i].creds = creds
            list[i].schoolName = profile.schoolName
            list[i].displayName = profile.displayName
            list[i].role = profile.role
            entry = list[i]
        } else {
            entry = Account(id: UUID().uuidString, creds: creds, schoolName: profile.schoolName,
                            displayName: profile.displayName, role: profile.role)
            list.append(entry)
        }
        save(list)
        activeID = entry.id
        return entry
    }

    static func update(_ account: Account) {
        var list = all()
        guard let i = list.firstIndex(where: { $0.id == account.id }) else { return }
        list[i] = account
        save(list)
    }

    static func remove(id: String) {
        var list = all()
        list.removeAll { $0.id == id }
        save(list)
        if activeID == id { activeID = list.first?.id }
    }

    private static func migrate() -> [Account] {
        guard let json = Keychain.read(Keychain.legacyCredsAccount), let data = json.data(using: .utf8),
              let creds = try? JSONDecoder().decode(Creds.self, from: data) else { return [] }
        let account = Account(id: UUID().uuidString, creds: creds, schoolName: creds.school,
                              displayName: creds.user ?? "", role: "")
        save([account])
        activeID = account.id
        Keychain.delete(Keychain.legacyCredsAccount)
        // Favoriten der bisherigen Version gehören zu diesem Konto
        if let favs = UserDefaults.standard.data(forKey: "favorites") {
            UserDefaults.standard.set(favs, forKey: "favorites.\(account.id)")
            UserDefaults.standard.removeObject(forKey: "favorites")
        }
        return [account]
    }
}

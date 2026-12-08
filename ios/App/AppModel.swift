import SwiftUI
import LocalAuthentication
import AppIntents

enum AppTab: Hashable {
    case plan, teachers, rooms, school, settings
}

/// Liste der Terminwünsche (Navigation)
struct WishesRoute: Hashable {}


/// Zustand der App: Anmeldung, Profil, Katalog, Favoriten, Navigation, Sperre.
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    enum Phase { case launching, loggedOut, loggedIn }

    var phase: Phase = .launching
    var profile: Profile?
    var startError: String?

    var catalog: [CatalogEntry] = CatalogStore.load()?.entries ?? []
    var catalogLoading = false

    var favorites: [PlanTarget] = []

    /// Alle Konten, aktives Konto
    var accounts: [Account] = AccountStore.all()
    var activeAccountID: String? = AccountStore.active()?.id
    var activeAccount: Account? { accounts.first { $0.id == activeAccountID } }

    /// Terminwünsche (lokal)
    var wishes: [Wish] = WishStore.load()

    /// Raumfilter des aktiven Kontos (Karteileichen ausblenden)
    var roomFilter = SubjectFilter()

    // Navigation
    var tab: AppTab = .plan
    var planPath = NavigationPath()
    var teachersPath = NavigationPath()
    var schoolPath = NavigationPath()
    var roomsPath = NavigationPath()
    var settingsPath = NavigationPath()
    /// Gewünschter Tag im eigenen Plan (Widget, Mitteilung)
    var planDateRequest: String?
    /// Gewünschte Stunde (Beginn „HH:MM“) am angefragten Tag – öffnet die Detailansicht (Kalender-Link)
    var planLessonRequest: String?
    /// Eltern: gewähltes Kind
    var childKey: String?

    /// Wird erhöht, wenn Schalter in der iOS-App „Einstellungen“ geändert wurden
    var settingsRevision = 0

    // Sperre
    var isLocked = false
    private var authenticating = false

    private init() {
        isLocked = lockEnabled
        favorites = loadFavorites()
    }

    // MARK: - Sitzung

    func start() async {
        await applySystemSettings()
        accounts = AccountStore.all()
        #if DEBUG
        // Nur für die automatischen Oberflächen-Tests (Simulator gegen den Demo-Server)
        let env = ProcessInfo.processInfo.environment
        if AccountStore.active() == nil, let server = env["UITEST_SERVER"],
           let result = try? await API.login(["mode": "password", "server": server, "school": env["UITEST_SCHOOL"] ?? "",
                                              "user": env["UITEST_USER"] ?? "", "password": env["UITEST_PASSWORD"] ?? ""]) {
            await didLogin(result)
            return
        }
        #endif
        guard let account = AccountStore.active() else {
            activeAccountID = nil
            phase = .loggedOut
            return
        }
        activeAccountID = account.id
        favorites = loadFavorites()
        loadRoomFilter()
        startError = nil
        do {
            let p = try await API.profile()
            profile = p
            phase = .loggedIn
            rememberNames(p)
            Task { await loadCatalog() }
        } catch let error as AppError where error.needsLogin {
            phase = .loggedOut
        } catch {
            // z. B. kein Netz: angemeldet bleiben, Fehler zeigen
            startError = error.localizedDescription
            phase = .loggedIn
        }
    }

    /// Namen von Schule und Benutzer im Konto merken (für die Kontenliste)
    private func rememberNames(_ p: Profile) {
        guard var account = AccountStore.active() else { return }
        if account.schoolName != p.schoolName || account.displayName != p.displayName || account.role != p.role {
            account.schoolName = p.schoolName
            account.displayName = p.displayName
            account.role = p.role
            AccountStore.update(account)
            accounts = AccountStore.all()
        }
    }

    /// Nach der Anmeldung (auch für ein weiteres Konto): Konto speichern und aktivieren
    func didLogin(_ result: LoginResult) async {
        let previous = activeAccountID
        let account = AccountStore.upsert(creds: result.creds, profile: result.profile)
        accounts = AccountStore.all()
        activeAccountID = account.id
        if previous != account.id { await Refresher.shared.accountChanged() }
        resetNavigation()
        profile = result.profile
        favorites = loadFavorites()
        loadRoomFilter()
        catalog = []
        startError = nil
        childKey = nil
        tab = .plan
        phase = .loggedIn
        Task {
            await Refresher.shared.refresh(reason: .login)
            await loadCatalog(refresh: true)
        }
    }

    /// Zu einem anderen Konto wechseln
    func switchAccount(to id: String) async {
        guard id != activeAccountID, AccountStore.account(id: id) != nil else { return }
        AccountStore.activeID = id
        activeAccountID = id
        await Refresher.shared.accountChanged()
        resetNavigation()
        profile = nil
        catalog = []
        childKey = nil
        tab = .plan
        phase = .launching
        await start()
        Task { await Refresher.shared.refresh(reason: .login) }
    }

    /// Aktives Konto abmelden. Gibt es weitere Konten, geht es mit dem nächsten weiter.
    func logout() async {
        guard let account = activeAccount ?? AccountStore.active() else {
            phase = .loggedOut
            return
        }
        await remove(account)
    }

    /// Konto entfernen (Zugangsdaten, Kalender, Terminwünsche, Favoriten)
    func remove(_ account: Account) async {
        let wasActive = account.id == activeAccountID
        await API.logout(account)
        AccountStore.remove(id: account.id)
        CalendarSync.removeCalendar(accountID: account.id)
        WishStore.removeAll(accountID: account.id)
        SubjectFilterStore.removeAll(accountID: account.id)
        wishes = WishStore.load()
        UserDefaults.standard.removeObject(forKey: "favorites.\(account.id)")
        accounts = AccountStore.all()
        guard wasActive else { return }
        await Refresher.shared.reset()
        resetNavigation()
        profile = nil
        catalog = []
        childKey = nil
        if let next = AccountStore.active() {
            activeAccountID = next.id
            phase = .launching
            await start()
            Task { await Refresher.shared.refresh(reason: .login) }
        } else {
            activeAccountID = nil
            favorites = []
            phase = .loggedOut
        }
    }

    private func resetNavigation() {
        planPath = NavigationPath()
        teachersPath = NavigationPath()
        schoolPath = NavigationPath()
        roomsPath = NavigationPath()
        settingsPath = NavigationPath()
    }

    func reloadProfile() async {
        if let p = try? await API.profile(refresh: true) { profile = p }
    }

    func loadCatalog(refresh: Bool = false) async {
        guard !catalogLoading else { return }
        catalogLoading = true
        defer { catalogLoading = false }
        do {
            let entries = try await API.catalog(refresh: refresh)
            catalog = entries
            if let data = try? JSONEncoder().encode(Catalog(entries: entries)) { try? CatalogStore.save(data) }
            Spotlight.index(entries)
            StundenplanShortcuts.updateAppShortcutParameters()
        } catch {
            NSLog("[AppModel] Katalog: %@", error.localizedDescription)
        }
    }

    /// Eigener Plan (bzw. gewähltes Kind / eigene Klasse)
    var myTarget: PlanTarget? {
        guard let profile else { return nil }
        if let childKey, let child = profile.children.first(where: { $0.key == childKey }) {
            return PlanTarget(type: "STUDENT", key: child.key, title: child.display)
        }
        guard let t = profile.target else { return nil }
        return PlanTarget(type: t.type, key: t.key, title: t.label.isEmpty ? profile.displayName : t.label)
    }

    func units(for start: String) -> String? {
        profile?.units.first { $0.start == start }?.label
    }

    func entry(type: String, key: String) -> CatalogEntry? {
        catalog.first { $0.type == type && $0.key == key }
    }

    // MARK: - Favoriten

    func isFavorite(_ target: PlanTarget) -> Bool {
        favorites.contains { $0.type == target.type && $0.key == target.key }
    }

    func toggleFavorite(_ target: PlanTarget) {
        if isFavorite(target) {
            favorites.removeAll { $0.type == target.type && $0.key == target.key }
        } else {
            favorites.append(target)
        }
        saveFavorites()
    }

    func removeFavorites(at offsets: IndexSet) {
        favorites.remove(atOffsets: offsets)
        saveFavorites()
    }

    private var favoritesKey: String { "favorites.\(activeAccountID ?? AccountStore.active()?.id ?? "")" }

    private func loadFavorites() -> [PlanTarget] {
        guard let data = UserDefaults.standard.data(forKey: favoritesKey) else { return [] }
        return (try? JSONDecoder().decode([PlanTarget].self, from: data)) ?? []
    }

    private func saveFavorites() {
        if let data = try? JSONEncoder().encode(favorites) { UserDefaults.standard.set(data, forKey: favoritesKey) }
    }

    // MARK: - Raumfilter

    private func loadRoomFilter() {
        roomFilter = SubjectFilterStore.load(SubjectFilterStore.roomFilterID(accountID: activeAccountID ?? ""))
    }

    func setRoomFilter(_ filter: SubjectFilter) {
        roomFilter = filter
        SubjectFilterStore.save(filter, SubjectFilterStore.roomFilterID(accountID: activeAccountID ?? ""))
    }

    func showsRoom(_ short: String) -> Bool {
        roomFilter.shows([short])
    }

    /// Raum ausblenden (Wisch-Aktion/Kontextmenü)
    func hideRoom(_ short: String) {
        var f = roomFilter
        if f.mode == .include {
            f.subjects.removeAll { $0 == short }
        } else {
            f.mode = .exclude
            if !f.subjects.contains(short) { f.subjects.append(short) }
        }
        setRoomFilter(f)
    }

    // MARK: - Terminwünsche

    var accountWishes: [Wish] {
        wishes.filter { $0.accountID == activeAccountID }.sorted { ($0.date, $0.start) < ($1.date, $1.start) }
    }

    var upcomingWishes: [Wish] { accountWishes.filter { !$0.isPast } }

    /// Terminwünsche, bei denen sich der Plan der Lehrkraft geändert hat (Kennzahl am Tab)
    var wishAlerts: Int { upcomingWishes.filter { $0.state == .conflict || $0.state == .absent }.count }

    func wishes(for teacherKey: String) -> [Wish] {
        upcomingWishes.filter { $0.teacherKey == teacherKey }
    }

    func save(_ wish: Wish) {
        var list = WishStore.load()
        if let i = list.firstIndex(where: { $0.id == wish.id }) { list[i] = wish } else { list.append(wish) }
        WishStore.save(list)
        wishes = list
    }

    func delete(_ wish: Wish) {
        var list = WishStore.load()
        list.removeAll { $0.id == wish.id }
        WishStore.save(list)
        wishes = list
    }

    func reloadWishes() {
        wishes = WishStore.load()
    }

    func checkWishes() async {
        await WishChecker.checkAll(notify: true)
        wishes = WishStore.load()
    }

    // MARK: - Einstiege (Widgets, Mitteilungen, Spotlight, Siri, Schnellaktionen)

    enum Route {
        case myPlan(date: String?)
        case finder
        case rooms
        case search
        case plan(PlanTarget)
        case wishes
        case settings
        case school
    }

    func open(_ route: Route) {
        switch route {
        case .myPlan(let date):
            planPath = NavigationPath()
            tab = .plan
            if let date { planDateRequest = date }
        case .finder:
            teachersPath = NavigationPath()
            tab = .teachers
        case .rooms:
            roomsPath = NavigationPath()
            tab = .rooms
        case .school:
            schoolPath = NavigationPath()
            tab = .school
        case .search:
            schoolPath = NavigationPath()
            tab = .school
        case .plan(let target):
            tab = .school
            schoolPath = NavigationPath()
            schoolPath.append(target)
        case .wishes:
            schoolPath = NavigationPath()
            schoolPath.append(WishesRoute())
            tab = .school
        case .settings:
            settingsPath = NavigationPath()
            tab = .settings
        }
    }

    /// stundenplan://plan/me?d=2026-11-04, stundenplan://plan/TEACHER/i:12, stundenplan://finder
    func handle(url: URL) {
        guard url.scheme?.lowercased() == "stundenplan" else { return }
        var route = "/" + (url.host ?? "") + url.path
        if let query = url.query, !query.isEmpty { route += "?" + query }
        handle(routeString: route)
    }

    /// "/plan/me?d=…", "/plan/TEACHER/i:12", "/finder", "/rooms"
    func handle(routeString: String) {
        let parts = routeString.split(separator: "?", maxSplits: 1).map(String.init)
        let path = parts[0].split(separator: "/").map(String.init)
        var query: [String: String] = [:]
        if parts.count > 1 {
            for item in parts[1].split(separator: "&") {
                let kv = item.split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2 { query[kv[0]] = kv[1].removingPercentEncoding ?? kv[1] }
            }
        }
        switch path.first {
        case "plan"? where path.count >= 2 && path[1] == "me":
            open(.myPlan(date: query["d"]))
        case "plan"? where path.count >= 3:
            let type = path[1]
            let key = path[2...].joined(separator: "/")
            let title = entry(type: type, key: key)?.short ?? (key.hasPrefix("n:") ? (String(key.dropFirst(2)).removingPercentEncoding ?? key) : type)
            open(.plan(PlanTarget(type: type, key: key, title: title)))
        case "finder"?:
            open(.finder)
        case "rooms"?:
            open(.rooms)
        case "wishes"?:
            open(.wishes)
        case "event"?, "lesson"?:
            // Link aus dem iOS-Kalender: stundenplan://event/<Konto>?d=…&t=… bzw. stundenplan://lesson?d=…&t=…
            guard let date = query["d"] else { open(.myPlan(date: nil)); return }
            openLesson(date: date, start: query["t"], accountID: path.first == "event" && path.count > 1 ? path[1] : nil)
        case "school"?, "links"?:
            open(.school)
        case "settings"?:
            open(.settings)
        default:
            open(.myPlan(date: nil))
        }
    }

    /// Tag und Stunde im eigenen Plan öffnen; gehört der Link zu einem anderen Konto, zuerst dorthin wechseln
    func openLesson(date: String, start: String?, accountID: String?) {
        if let accountID, accountID != activeAccountID, AccountStore.account(id: accountID) != nil {
            Task {
                await switchAccount(to: accountID)
                openLesson(date: date, start: start, accountID: nil)
            }
            return
        }
        childKey = nil
        planLessonRequest = start
        open(.myPlan(date: date))
    }

    /// Plan im aktuell sichtbaren Tab öffnen (z. B. aus einem Kontextmenü)
    func push(_ target: PlanTarget) {
        switch tab {
        case .plan: planPath.append(target)
        case .teachers: teachersPath.append(target)
        case .school: schoolPath.append(target)
        case .rooms: roomsPath.append(target)
        case .settings: settingsPath.append(target)
        }
    }

    func handleShortcut(_ type: String) {
        switch type {
        case "finder": open(.finder)
        case "rooms": open(.rooms)
        default: open(.myPlan(date: nil))
        }
    }

    // MARK: - Lebenszyklus und Sperre

    var lockEnabled: Bool { AppGroup.defaults.bool(forKey: Settings.appLock) }

    func scenePhaseChanged(_ scenePhase: ScenePhase) {
        switch scenePhase {
        case .background:
            if lockEnabled { isLocked = true }
            Refresher.scheduleBackgroundTask()
        case .active:
            if isLocked { unlock() }
            Task { await applySystemSettings() }
            if phase == .loggedIn {
                Task {
                    await Refresher.shared.refresh(reason: .foreground)
                    reloadWishes()
                }
            }
        default:
            break
        }
    }

    /// Änderungen aus der iOS-App „Einstellungen“ übernehmen und Folgen auslösen
    func applySystemSettings() async {
        let changed = SystemSettings.importChanges()
        defer {
            SystemSettings.export()
            if !changed.isEmpty { settingsRevision += 1 }
        }
        guard !changed.isEmpty else { return }
        let defaults = AppGroup.defaults
        if changed.contains(Settings.notifications) || changed.contains(Settings.wishNotifications),
           defaults.bool(forKey: Settings.notifications) || SystemSettings.appValue(Settings.wishNotifications) {
            if !(await SystemSettings.requestNotifications()) {
                defaults.set(false, forKey: Settings.notifications)
            }
        }
        if changed.contains(Settings.chairsReminder) {
            if defaults.bool(forKey: Settings.chairsReminder) {
                if await SystemSettings.requestNotifications() {
                    defaults.removeObject(forKey: Settings.lastRefresh)
                    if phase == .loggedIn { Task { await Refresher.shared.refresh(reason: .manual) } }
                } else {
                    defaults.set(false, forKey: Settings.chairsReminder)
                }
            } else {
                ChairsReminder.clear()
            }
        }
        if changed.contains(Settings.calendarSync) {
            if defaults.bool(forKey: Settings.calendarSync) {
                let ok = CalendarSync.hasAccess ? true : ((try? await CalendarSync.requestAccess()) ?? false)
                if ok {
                    defaults.removeObject(forKey: Settings.lastRefresh)
                    if phase == .loggedIn { Task { await Refresher.shared.refresh(reason: .manual) } }
                } else {
                    defaults.set(false, forKey: Settings.calendarSync)
                }
            } else {
                CalendarSync.removeAll()
            }
        }
    }

    func unlock() {
        guard !authenticating else { return }
        authenticating = true
        let context = LAContext()
        context.localizedCancelTitle = "Abbrechen"
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Stundenplan entsperren") { success, _ in
            Task { @MainActor in
                self.authenticating = false
                if success { self.isLocked = false }
            }
        }
    }
}

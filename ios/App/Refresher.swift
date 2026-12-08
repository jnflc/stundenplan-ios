import Foundation
import BackgroundTasks
import WidgetKit
import AppIntents

/// Holt den eigenen Plan der nächsten 14 Tage (über die Engine), speichert ihn für Widgets,
/// meldet Änderungen, gleicht den iOS-Kalender ab, prüft Terminwünsche und aktualisiert Spotlight/Siri. Läuft beim Öffnen der App, per
/// Pull-to-Refresh und im Hintergrund (BGAppRefreshTask – iOS bestimmt, wann genau).
actor Refresher {
    static let shared = Refresher()
    static let taskIdentifier = "de.privat.stundenplan.refresh"

    enum Reason { case foreground, background, login, manual, intent }

    private var running = false

    @discardableResult
    func refresh(reason: Reason) async -> Bool {
        if running { return false }
        let defaults = AppGroup.defaults
        let last = defaults.object(forKey: Settings.lastRefresh) as? Date
        let minAge: TimeInterval = (reason == .foreground) ? 10 * 60 : (reason == .intent ? 30 * 60 : 0)
        if let last, Date().timeIntervalSince(last) < minAge { return true }
        guard let account = AccountStore.active() else { return false }
        let creds = account.credsObject

        running = true
        defer { running = false }
        do {
            let raw = try await Engine.shared.call("snapshot", ["creds": creds, "days": 14])
            // Fächerfilter des eigenen Plans gilt auch für Widgets, Mitteilungen und Kalender
            var snapshot = SubjectFilterStore.apply(to: try JSONDecoder().decode(Snapshot.self, from: raw), accountID: account.id)
            // „Stühle hochstellen“ für heute und morgen: für Widgets markieren, Erinnerungen planen
            let today = SchoolTime.dayString(Date())
            if let chairs = try? await API.chairs(start: today, end: SchoolTime.addDays(today, 1)) {
                let keys = Set(chairs.map { "\($0.date)|\($0.start)" })
                for d in snapshot.days.indices {
                    for i in snapshot.days[d].lessons.indices {
                        let l = snapshot.days[d].lessons[i]
                        if keys.contains("\(l.date)|\(l.start)") { snapshot.days[d].lessons[i].chairsUp = true }
                    }
                }
                await ChairsReminder.schedule(chairs)
            }
            let previous = SnapshotStore.load()
            try SnapshotStore.save(try JSONEncoder().encode(snapshot))
            defaults.set(Date(), forKey: Settings.lastRefresh)
            await Notifier.process(snapshot: snapshot, seedOnly: reason == .login || previous == nil)
            WidgetCenter.shared.reloadAllTimelines()
            syncCalendar(snapshot, account: account)
        } catch {
            NSLog("[Refresher] Plan nicht aktualisiert: %@", error.localizedDescription)
            return false
        }
        // Terminwünsche (alle Konten) und Kalender der übrigen Konten
        await WishChecker.checkAll(notify: reason != .login)
        if CalendarSync.isEnabled, reason != .intent {
            await syncOtherAccounts(except: account.id)
        }
        // Lehrer-/Raumliste für Spotlight und Siri höchstens einmal am Tag (kann viele Anfragen brauchen)
        // (nach der Anmeldung lädt AppModel den Katalog selbst)
        if reason == .foreground || reason == .manual {
            await updateCatalog(creds: creds, force: false)
        }
        return true
    }

    private func syncCalendar(_ snapshot: Snapshot, account: Account) {
        do {
            try CalendarSync.sync(snapshot, account: account)
        } catch {
            NSLog("[Refresher] Kalender nicht abgeglichen: %@", error.localizedDescription)
        }
    }

    /// Kalender der nicht aktiven Konten abgleichen (z. B. zweite Schule)
    private func syncOtherAccounts(except activeID: String) async {
        for account in AccountStore.all() where account.id != activeID {
            if Task.isCancelled { return }
            do {
                let data = try await Engine.shared.call("snapshot", ["creds": account.credsObject, "days": 14])
                let snapshot = SubjectFilterStore.apply(to: try JSONDecoder().decode(Snapshot.self, from: data), accountID: account.id)
                syncCalendar(snapshot, account: account)
            } catch {
                NSLog("[Refresher] Konto %@ nicht abgeglichen: %@", account.title, error.localizedDescription)
            }
        }
    }

    /// Nach dem Wechsel des Kontos: Daten des vorigen Kontos verwerfen (Zugangsdaten bleiben)
    func accountChanged() async {
        SnapshotStore.clear()
        CatalogStore.clear()
        let defaults = AppGroup.defaults
        for key in [Settings.lastRefresh, Settings.lastCatalog, Settings.notified] { defaults.removeObject(forKey: key) }
        Spotlight.clear()
        WidgetCenter.shared.reloadAllTimelines()
    }

    private func updateCatalog(creds: [String: Any], force: Bool) async {
        let defaults = AppGroup.defaults
        if !force, let last = defaults.object(forKey: Settings.lastCatalog) as? Date, Date().timeIntervalSince(last) < 24 * 3600 { return }
        do {
            let data = try await Engine.shared.call("catalog", ["creds": creds], timeout: 180)
            let catalog = try JSONDecoder().decode(Catalog.self, from: data)
            try CatalogStore.save(data)
            defaults.set(Date(), forKey: Settings.lastCatalog)
            Spotlight.index(catalog.entries)
            StundenplanShortcuts.updateAppShortcutParameters()
        } catch {
            NSLog("[Refresher] Katalog nicht aktualisiert: %@", error.localizedDescription)
        }
    }

    /// Nach dem Abmelden des aktiven Kontos alles Lokale entfernen
    func reset() async {
        SnapshotStore.clear()
        CatalogStore.clear()
        let defaults = AppGroup.defaults
        for key in [Settings.lastRefresh, Settings.lastCatalog, Settings.notified] { defaults.removeObject(forKey: key) }
        Spotlight.clear()
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Hintergrund

    static func registerBackgroundTask() {
        _ = BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: nil) { task in
            Refresher.scheduleBackgroundTask()
            let work = Task {
                let ok = await Refresher.shared.refresh(reason: .background)
                task.setTaskCompleted(success: ok)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    static func scheduleBackgroundTask() {
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            NSLog("[Refresher] Hintergrundaufgabe nicht geplant: %@", error.localizedDescription)
        }
    }
}

// MARK: - Katalog (Lehrer, Klassen, Räume, Fächer) für Spotlight und Siri

enum CatalogStore {
    static var fileURL: URL { AppGroup.containerURL.appendingPathComponent("catalog.json") }

    static func load() -> Catalog? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? JSONDecoder().decode(Catalog.self, from: data)
    }

    static func save(_ data: Data) throws {
        try FileManager.default.createDirectory(at: AppGroup.containerURL, withIntermediateDirectories: true)
        try data.write(to: fileURL, options: .atomic)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    static func teachers() -> [CatalogEntry] {
        (load()?.entries ?? []).filter { $0.type == "TEACHER" }
    }
}

import SwiftUI
import LocalAuthentication
import UserNotifications

/// Tab „Einstellungen“: Profil, Passwort, Konten und alle Schalter.
/// Die wichtigsten Schalter gibt es auch in der iOS-App „Einstellungen“ (SystemSettings.swift).
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    @State private var notifications = AppGroup.defaults.bool(forKey: Settings.notifications)
    @State private var wishNotifications = AppGroup.defaults.object(forKey: Settings.wishNotifications) as? Bool ?? true
    @State private var appLock = AppGroup.defaults.bool(forKey: Settings.appLock)
    @State private var chairs = AppGroup.defaults.bool(forKey: Settings.chairsReminder)
    @State private var calendarSync = CalendarSync.isEnabled && CalendarSync.hasAccess
    @State private var lastRefresh = AppGroup.defaults.object(forKey: Settings.lastRefresh) as? Date
    @State private var refreshing = false
    @State private var info: String?
    @State private var confirmLogout = false
    @State private var showAddAccount = false
    @State private var accountToRemove: Account?
    @State private var switching = false

    var body: some View {
        form
            .navigationTitle("Einstellungen")
            .onChange(of: notifications) { _, on in Task { await setNotifications(on) } }
            .onChange(of: appLock) { _, on in Task { await setAppLock(on) } }
            .onChange(of: calendarSync) { _, on in Task { await setCalendarSync(on) } }
            .onChange(of: wishNotifications) { _, on in setWishNotifications(on) }
            .onChange(of: chairs) { _, on in Task { await setChairs(on) } }
            .onChange(of: model.settingsRevision) { reloadToggles() }
            .sheet(isPresented: $showAddAccount) { LoginView(adding: true) }
            .confirmationDialog("Abmelden?", isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("Abmelden", role: .destructive) { Task { await model.logout() } }
            } message: {
                Text("Zugangsdaten, Terminwünsche, der abgeglichene Kalender, Widgets und Spotlight-Einträge dieses Kontos werden von diesem Gerät entfernt.")
            }
            .confirmationDialog("Konto entfernen?", isPresented: removeBinding, titleVisibility: .visible, presenting: accountToRemove) { account in
                Button("\(account.title) entfernen", role: .destructive) { Task { await model.remove(account) } }
            } message: { account in
                Text("Zugangsdaten, Terminwünsche und der Kalender dieses Kontos (\(account.subtitle)) werden von diesem Gerät entfernt.")
            }
            .alert("Hinweis", isPresented: infoBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(info ?? "")
            }
    }

    private var form: some View {
        Form {
            profileSection
            accountsSection
            calendarSection
            notificationSection
            securitySection
            widgetSection
            dataSection
            debugSection
            logoutSection
            aboutSection
        }
    }

    private var removeBinding: Binding<Bool> {
        Binding(get: { accountToRemove != nil }, set: { if !$0 { accountToRemove = nil } })
    }

    private var infoBinding: Binding<Bool> {
        Binding(get: { info != nil }, set: { if !$0 { info = nil } })
    }

    // MARK: Abschnitte

    @ViewBuilder
    private var profileSection: some View {
        if let profile = model.profile {
            Section {
                ProfileHeader(profile: profile)
                if !profile.anonymous {
                    NavigationLink {
                        PasswordView()
                    } label: {
                        Label("Passwort ändern", systemImage: "key")
                    }
                }
            }
        }
    }

    private var accountsSection: some View {
        Section {
            ForEach(model.accounts) { account in
                AccountRow(account: account, active: account.id == model.activeAccountID) {
                    Task {
                        switching = true
                        await model.switchAccount(to: account.id)
                        switching = false
                    }
                }
                .disabled(switching)
                .swipeActions {
                    Button("Entfernen", role: .destructive) { accountToRemove = account }
                }
            }
            Button {
                showAddAccount = true
            } label: {
                Label("Konto hinzufügen", systemImage: "plus.circle")
            }
        } header: {
            Text("Konten")
        } footer: {
            Text("Für mehrere Schulen oder Kinder. Tippe auf ein Konto, um zu wechseln.")
        }
    }

    private var calendarSection: some View {
        Section {
            Toggle("Mit iOS-Kalender abgleichen", isOn: $calendarSync)
            if calendarSync, let id = model.activeAccountID {
                NavigationLink {
                    CalendarTargetView(accountID: id)
                } label: {
                    LabeledContent("Ziel") {
                        Text(CalendarSync.targetDescription(accountID: id) ?? "Standardkonto")
                            .lineLimit(1)
                    }
                }
                if let notice = CalendarSync.notice(accountID: id) {
                    Label(notice, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } else if CalendarSync.isLocalOnly(accountID: id) {
                    Label("Liegt nur auf diesem iPhone – nicht in iCloud oder auf anderen Geräten.", systemImage: "iphone")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Kalender")
        } footer: {
            Text("Hält deine Stunden der nächsten zwei Wochen im Kalender aktuell, auch im Hintergrund. Entfall verschwindet, Vertretungen und Raumänderungen werden übernommen. Als Ziel geht ein eigener Kalender „Stundenplan“ (z. B. in iCloud) oder ein bestehender Kalender (z. B. Google) – andere Termine darin bleiben unberührt.")
        }
    }


    private var notificationSection: some View {
        Section {
            Toggle("Entfall und Vertretung", isOn: $notifications)
            Toggle("Terminwünsche", isOn: $wishNotifications)
            Toggle("Stühle hochstellen", isOn: $chairs)
        } header: {
            Text("Mitteilungen")
        } footer: {
            Text("Meldet Änderungen in deinem Stundenplan und wenn eine Lehrkraft zur Zeit eines Terminwunschs plötzlich Unterricht hat. „Stühle hochstellen“ erinnert 5 Minuten vor Ende deiner Stunde, wenn im Raum heute kein Unterricht mehr folgt. iOS entscheidet, wann die App im Hintergrund nachsieht.")
        }
    }

    private var securitySection: some View {
        Section {
            Toggle(biometryLabel, isOn: $appLock)
        } header: {
            Text("Sicherheit")
        } footer: {
            Text("Beim Öffnen wird nach Face ID bzw. dem Gerätecode gefragt. Im App-Umschalter ist der Inhalt verdeckt.")
        }
    }

    private var widgetSection: some View {
        Section {
            LabeledContent("Zuletzt aktualisiert", value: lastRefreshText)
            Button {
                Task { await refreshNow() }
            } label: {
                HStack {
                    Text("Jetzt aktualisieren")
                    if refreshing {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(refreshing)
            if !AppGroup.isAvailable {
                Label("Widgets können keine Daten lesen. Die App einmal löschen und neu installieren.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .font(.footnote)
            }
        } header: {
            Text("Widgets & Siri")
        } footer: {
            Text("Siri: „Nächste Stunde in Stundenplan“ oder „Wo ist … in Stundenplan“. Widgets fügst du über den Home-Bildschirm hinzu (lange drücken → Bearbeiten → Widget hinzufügen).")
        }
    }

    private var dataSection: some View {
        Section {
            Button {
                Task {
                    await model.loadCatalog(refresh: true)
                    info = "Die Liste der Lehrkräfte, Klassen und Räume wurde neu geladen."
                }
            } label: {
                HStack {
                    Text("Lehrer- und Raumliste neu laden")
                    if model.catalogLoading {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(model.catalogLoading)
            Button("Website-Daten des App-Browsers löschen", role: .destructive) {
                Task {
                    await BrowserData.clear()
                    info = "Cookies und gespeicherte Anmeldungen der Links (z. B. Klassengeld) wurden gelöscht."
                }
            }
        } footer: {
            Text("Der Browser für die Links der Schule merkt sich Anmeldungen und Cookies bis zu \(BrowserData.keepDays) Tage.")
        }
    }

    private var debugSection: some View {
        Section {
            NavigationLink {
                DiagnosticsView()
            } label: {
                Label("Lehrkräfte im Plan prüfen", systemImage: "stethoscope")
            }
        } header: {
            Text("Fehlersuche")
        } footer: {
            Text("Zeigt Schritt für Schritt, woher die App die Lehrkräfte deines Stundenplans holt und woran es scheitert. Den Bericht kannst du kopieren oder teilen.")
        }
    }

    private var logoutSection: some View {
        Section {
            Button(model.accounts.count > 1 ? "Von diesem Konto abmelden" : "Abmelden", role: .destructive) {
                confirmLogout = true
            }
        }
    }

    private var aboutSection: some View {
        Section {
            LabeledContent("Version", value: version)
            Button("In der Einstellungen-App öffnen") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        } footer: {
            Text("Kalender-Abgleich, Mitteilungen, Sperre und Ansicht lassen sich auch in der iOS-App Einstellungen → Apps → Stundenplan ändern. Links der Schule und Terminwünsche findest du im Tab „Schule“. Inoffizielle App ohne Verbindung zur Untis GmbH. Sie zeigt nur, was dein Konto sehen darf.")
        }
    }

    // MARK: Hilfen

    private var biometryLabel: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Mit Face ID schützen"
        case .touchID: return "Mit Touch ID schützen"
        case .opticID: return "Mit Optic ID schützen"
        default: return "Mit Gerätecode schützen"
        }
    }

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }

    private var lastRefreshText: String {
        guard let lastRefresh else { return "noch nie" }
        return lastRefresh.formatted(.relative(presentation: .named).locale(Locale(identifier: "de_DE")))
    }

    /// Nach Änderungen in der iOS-App Einstellungen die Schalter neu lesen
    private func reloadToggles() {
        let d = AppGroup.defaults
        notifications = d.bool(forKey: Settings.notifications)
        wishNotifications = d.object(forKey: Settings.wishNotifications) as? Bool ?? true
        appLock = d.bool(forKey: Settings.appLock)
        chairs = d.bool(forKey: Settings.chairsReminder)
        calendarSync = CalendarSync.isEnabled && CalendarSync.hasAccess
        lastRefresh = d.object(forKey: Settings.lastRefresh) as? Date
    }

    // MARK: Schalter

    private func refreshNow() async {
        refreshing = true
        defer { refreshing = false }
        let ok = await Refresher.shared.refresh(reason: .manual)
        lastRefresh = AppGroup.defaults.object(forKey: Settings.lastRefresh) as? Date
        if !ok { info = "Die Aktualisierung hat nicht geklappt. Bitte später erneut versuchen." }
    }

    private func setNotifications(_ on: Bool) async {
        let defaults = AppGroup.defaults
        guard on else {
            defaults.set(false, forKey: Settings.notifications)
            SystemSettings.export()
            return
        }
        guard !defaults.bool(forKey: Settings.notifications) else { return }
        if await SystemSettings.requestNotifications() {
            defaults.set(true, forKey: Settings.notifications)
            SystemSettings.export()
            await Refresher.shared.refresh(reason: .manual)
        } else {
            defaults.set(false, forKey: Settings.notifications)
            notifications = false
            SystemSettings.export()
            info = "Mitteilungen sind für Stundenplan in den iOS-Einstellungen ausgeschaltet."
        }
    }

    private func setChairs(_ on: Bool) async {
        AppGroup.defaults.set(on, forKey: Settings.chairsReminder)
        SystemSettings.export()
        guard on else {
            ChairsReminder.clear()
            return
        }
        if await SystemSettings.requestNotifications() {
            AppGroup.defaults.removeObject(forKey: Settings.lastRefresh)
            await Refresher.shared.refresh(reason: .manual)
        } else {
            chairs = false
            AppGroup.defaults.set(false, forKey: Settings.chairsReminder)
            SystemSettings.export()
            info = "Mitteilungen sind für Stundenplan in den iOS-Einstellungen ausgeschaltet."
        }
    }

    private func setWishNotifications(_ on: Bool) {
        AppGroup.defaults.set(on, forKey: Settings.wishNotifications)
        SystemSettings.export()
        if on { Task { _ = await SystemSettings.requestNotifications() } }
    }

    private func setCalendarSync(_ on: Bool) async {
        let defaults = AppGroup.defaults
        guard on else {
            guard defaults.bool(forKey: Settings.calendarSync) else { return }
            defaults.set(false, forKey: Settings.calendarSync)
            SystemSettings.export()
            CalendarSync.removeAll()
            info = "Der Kalender „Stundenplan“ wurde entfernt."
            return
        }
        guard !(defaults.bool(forKey: Settings.calendarSync) && CalendarSync.hasAccess) else { return }
        let granted = (try? await CalendarSync.requestAccess()) ?? false
        guard granted else {
            calendarSync = false
            defaults.set(false, forKey: Settings.calendarSync)
            SystemSettings.export()
            info = "Für den Abgleich braucht die App vollen Zugriff auf den Kalender (iOS-Einstellungen → Apps → Stundenplan → Kalender)."
            return
        }
        defaults.set(true, forKey: Settings.calendarSync)
        SystemSettings.export()
        defaults.removeObject(forKey: Settings.lastRefresh)
        refreshing = true
        let ok = await Refresher.shared.refresh(reason: .manual)
        refreshing = false
        lastRefresh = defaults.object(forKey: Settings.lastRefresh) as? Date
        info = ok ? "Deine Stunden stehen jetzt im Kalender „Stundenplan“." : "Der Abgleich startet, sobald der Plan geladen werden kann."
    }

    private func setAppLock(_ on: Bool) async {
        let defaults = AppGroup.defaults
        guard on else {
            defaults.set(false, forKey: Settings.appLock)
            SystemSettings.export()
            return
        }
        guard defaults.bool(forKey: Settings.appLock) == false else { return }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            appLock = false
            info = "Auf diesem Gerät ist kein Gerätecode eingerichtet."
            return
        }
        let ok = (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Sperre einschalten")) ?? false
        if ok {
            defaults.set(true, forKey: Settings.appLock)
        } else {
            appLock = false
        }
        SystemSettings.export()
    }
}

/// Kopf mit Name, Schule und Rolle
struct ProfileHeader: View {
    let profile: Profile

    var body: some View {
        HStack(spacing: 14) {
            AvatarView(text: initials(profile.displayName), color: .accentColor, size: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.displayName).font(.title3.weight(.semibold))
                Text(profile.schoolName).foregroundStyle(.secondary)
                if !profile.role.isEmpty {
                    Text(Labels.type(profile.role)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// Zeile in der Kontenliste
struct AccountRow: View {
    let account: Account
    let active: Bool
    var select: () -> Void

    var body: some View {
        // aktives Konto nicht deaktivieren (wäre grau), Tippen bewirkt dort einfach nichts
        Button { if !active { select() } } label: {
            HStack(spacing: 12) {
                AvatarView(text: initials(account.title), color: Palette.color(for: account.subtitle), size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(account.title).foregroundStyle(Color.primary)
                    Text(account.subtitle).font(.caption).foregroundStyle(Color.secondary)
                }
                Spacer()
                if active {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

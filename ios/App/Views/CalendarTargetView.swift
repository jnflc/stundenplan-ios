import SwiftUI
import EventKit

/// Wohin der Stundenplan im Kalender geschrieben wird: eigener Kalender in einem Konto nach Wahl
/// oder ein bestehender Kalender (z. B. Google). Andere Termine im Kalender bleiben unberührt.
struct CalendarTargetView: View {
    let accountID: String
    @Environment(\.dismiss) private var dismiss
    @State private var sources: [EKSource] = []
    @State private var calendars: [EKCalendar] = []
    @State private var currentID: String?
    @State private var usesExisting = false
    @State private var busy = false
    @State private var info: String?

    var body: some View {
        List {
            if let desc = CalendarSync.targetDescription(accountID: accountID) {
                Section("Aktuell") {
                    Label(desc, systemImage: "calendar")
                }
            }
            Section {
                ForEach(sources, id: \.sourceIdentifier) { source in
                    Button {
                        Task { await choose(.newCalendar(sourceID: source.sourceIdentifier)) }
                    } label: {
                        HStack {
                            Label(CalendarSync.sourceLabel(source), systemImage: icon(for: source))
                                .foregroundStyle(Color.primary)
                            Spacer()
                            if !usesExisting, currentSourceID == source.sourceIdentifier {
                                Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                    .disabled(busy)
                }
            } header: {
                Text("Eigener Kalender „Stundenplan“ in")
            } footer: {
                Text("iCloud verteilt den Kalender auf alle deine Apple-Geräte und icloud.com. Google erlaubt keine neuen Kalender – dafür unten einen bestehenden Google-Kalender wählen.")
            }

            Section {
                ForEach(groupedCalendars) { group in
                    ForEach(group.calendars, id: \.calendarIdentifier) { cal in
                        Button {
                            Task { await choose(.existing(calendarID: cal.calendarIdentifier)) }
                        } label: {
                            HStack(spacing: 10) {
                                Circle().fill(Color(cgColor: cal.cgColor)).frame(width: 12, height: 12)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(cal.title).foregroundStyle(Color.primary)
                                    Text(group.id).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if usesExisting, currentID == cal.calendarIdentifier {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .disabled(busy)
                    }
                }
            } header: {
                Text("Bestehenden Kalender verwenden")
            } footer: {
                Text("Die App markiert ihre Termine und ändert oder löscht nur diese. Deine anderen Termine in diesem Kalender bleiben unberührt. Beim Wechsel des Ziels werden die Termine der App am alten Ziel entfernt.")
            }
        }
        .navigationTitle("Kalender-Ziel")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if busy { ProgressView() }
        }
        .onAppear(perform: reload)
        .alert("Kalender", isPresented: Binding(get: { info != nil }, set: { if !$0 { info = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(info ?? "")
        }
    }

    private var currentSourceID: String? {
        guard let id = currentID, let cal = EKEventStore().calendar(withIdentifier: id) else { return nil }
        return cal.source?.sourceIdentifier
    }

    private struct CalendarGroup: Identifiable {
        let id: String
        let calendars: [EKCalendar]
    }

    private var groupedCalendars: [CalendarGroup] {
        let groups = Dictionary(grouping: calendars) { $0.source.map(CalendarSync.sourceLabel) ?? "?" }
        return groups.keys.sorted().map { CalendarGroup(id: $0, calendars: groups[$0] ?? []) }
    }

    private func icon(for source: EKSource) -> String {
        if source.sourceType == .local { return "iphone" }
        if source.title.lowercased().contains("icloud") { return "icloud" }
        return "person.crop.circle"
    }

    private func reload() {
        sources = CalendarSync.sources()
        calendars = CalendarSync.writableCalendars()
        currentID = CalendarSync.currentCalendarID(accountID: accountID)
        usesExisting = CalendarSync.usesExistingCalendar(accountID: accountID)
    }

    private func choose(_ target: CalendarSync.Target) async {
        busy = true
        defer { busy = false }
        CalendarSync.setTarget(target, accountID: accountID)
        AppGroup.defaults.removeObject(forKey: Settings.lastRefresh)
        let ok = await Refresher.shared.refresh(reason: .manual)
        reload()
        if let notice = CalendarSync.notice(accountID: accountID) {
            info = notice
        } else if !ok {
            info = "Das Ziel ist gespeichert. Die Termine werden eingetragen, sobald der Plan geladen werden kann."
        } else if let desc = CalendarSync.targetDescription(accountID: accountID) {
            info = "Dein Stundenplan steht jetzt in „\(desc)“."
        }
    }
}

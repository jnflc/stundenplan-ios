import SwiftUI

/// Freie Räume für eine Stunde, den ganzen Tag oder einen eigenen Zeitraum
struct RoomsView: View {
    @Environment(AppModel.self) private var model

    enum Slot: Hashable {
        case unit(Int)
        case allDay
        case custom
    }

    @State private var date = Date()
    @State private var slot: Slot?
    @State private var from = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var to = Calendar.current.date(bySettingHour: 9, minute: 30, second: 0, of: Date()) ?? Date()
    @State private var result: FreeRooms?
    @State private var loading = false
    @State private var loadError: String?
    @State private var query = ""
    @State private var showFilter = false

    private var units: [TimeUnit] { model.profile?.units ?? [] }

    /// Zeitraum als (Beginn, Ende) "HH:MM"
    private var range: (String, String) {
        switch slot ?? defaultSlot {
        case .unit(let i) where units.indices.contains(i):
            return (units[i].start, units[i].end)
        case .custom:
            return (SchoolTime.timeString(from), SchoolTime.timeString(to))
        default:
            return (units.first?.start ?? "07:30", units.last?.end ?? "16:00")
        }
    }

    /// Laufende oder nächste Stunde
    private var defaultSlot: Slot {
        let now = SchoolTime.minutesNow()
        if let i = units.firstIndex(where: { SchoolTime.minutes($0.end) > now }) { return .unit(i) }
        return units.isEmpty ? .allDay : .unit(0)
    }

    private var queryKey: String {
        let r = range
        return "\(SchoolTime.dayString(date))|\(r.0)|\(r.1)"
    }

    var body: some View {
        Form {
            Section("Zeitraum") {
                DatePicker("Datum", selection: $date, displayedComponents: .date)
                    .environment(\.locale, Locale(identifier: "de_DE"))
                Picker("Zeit", selection: Binding(get: { slot ?? defaultSlot }, set: { slot = $0 })) {
                    ForEach(units.indices, id: \.self) { i in
                        Text("\(units[i].label). Stunde · \(units[i].start)–\(units[i].end)").tag(Slot.unit(i))
                    }
                    Text("Ganzer Tag").tag(Slot.allDay)
                    Text("Eigener Zeitraum").tag(Slot.custom)
                }
                if (slot ?? defaultSlot) == .custom {
                    DatePicker("Von", selection: $from, displayedComponents: .hourAndMinute)
                    DatePicker("Bis", selection: $to, displayedComponents: .hourAndMinute)
                }
            }

            Section {
                if let result {
                    if result.rooms.isEmpty {
                        Label("Im gewählten Zeitraum sind alle Räume belegt.", systemImage: "door.left.hand.closed")
                            .foregroundStyle(.secondary)
                    } else if shown(result).isEmpty {
                        Text(query.trimmingCharacters(in: .whitespaces).isEmpty
                             ? "Alle freien Räume sind durch den Raumfilter ausgeblendet."
                             : "Kein freier Raum passt zu „\(query)“.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(shown(result), id: \.key) { room in
                        NavigationLink(value: PlanTarget(type: "ROOM", key: room.key, title: room.short)) {
                            HStack(spacing: 12) {
                                TypeIcon(type: "ROOM", size: 30)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(room.short).font(.body.weight(.semibold))
                                    let sub = [room.long == room.short ? "" : room.long, room.building].filter { !$0.isEmpty }.joined(separator: " · ")
                                    if !sub.isEmpty {
                                        Text(sub).font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if let capacity = room.capacity {
                                    Label("\(capacity)", systemImage: "person.2")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .labelStyle(.titleAndIcon)
                                }
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button {
                                withAnimation { model.hideRoom(room.short) }
                            } label: {
                                Label("Ausblenden", systemImage: "eye.slash")
                            }
                            .tint(.gray)
                        }
                        .contextMenu {
                            Button {
                                withAnimation { model.hideRoom(room.short) }
                            } label: {
                                Label("\(room.short) ausblenden", systemImage: "eye.slash")
                            }
                        }
                    }
                } else if let loadError {
                    Label {
                        Text(loadError)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    Button("Erneut versuchen") { Task { await load() } }
                } else {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Wird gesucht …").foregroundStyle(.secondary)
                    }
                }
            } header: {
                if let result {
                    Text(result.rooms.count == 1 ? "1 freier Raum" : "\(result.rooms.count) freie Räume")
                } else {
                    Text("Freie Räume")
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let result, model.roomFilter.isActive {
                        let hidden = result.rooms.count - result.rooms.filter { model.showsRoom($0.short) }.count
                        Button {
                            showFilter = true
                        } label: {
                            Label(hidden == 1 ? "1 Raum durch Raumfilter ausgeblendet" : "\(hidden) Räume durch Raumfilter ausgeblendet",
                                  systemImage: "line.3.horizontal.decrease.circle.fill")
                        }
                        .font(.footnote)
                    }
                    if let notice = result?.notice, !notice.isEmpty {
                        Text(notice)
                    }
                }
            }
        }
        .navigationTitle("Räume")
        .searchable(text: $query, prompt: "Raum suchen")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showFilter = true
                } label: {
                    Image(systemName: model.roomFilter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(model.roomFilter.isActive ? "Raumfilter (aktiv)" : "Räume filtern")
            }
        }
        .sheet(isPresented: $showFilter) {
            SubjectFilterSheet(filter: Binding(get: { model.roomFilter }, set: { model.setRoomFilter($0) }),
                               options: roomOptions, kind: .rooms)
        }
        .task(id: queryKey) { await load() }
        .refreshable { await load() }
    }

    /// Alle Räume der Schule (Katalog, dazu die aus dem Ergebnis) für den Raumfilter
    private var roomOptions: [SubjectOption] {
        var seen: [String: String] = [:]
        for e in model.catalog where e.type == "ROOM" && !e.short.isEmpty { seen[e.short] = e.long }
        for r in result?.rooms ?? [] where !r.short.isEmpty && seen[r.short] == nil { seen[r.short] = r.long }
        for s in model.roomFilter.subjects where seen[s] == nil { seen[s] = "" }
        return seen.map { SubjectOption(short: $0.key, long: $0.value == $0.key ? "" : $0.value, inPlan: true) }
            .sorted { $0.short.localizedStandardCompare($1.short) == .orderedAscending }
    }

    private func shown(_ result: FreeRooms) -> [FreeRoom] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return result.rooms
            .filter { model.showsRoom($0.short) }
            .filter { q.isEmpty || [$0.short, $0.long, $0.building].contains { $0.localizedCaseInsensitiveContains(q) } }
            .sorted { $0.short.localizedStandardCompare($1.short) == .orderedAscending }
    }

    private func load() async {
        let day = SchoolTime.dayString(date)
        let (start, end) = range
        guard SchoolTime.minutes(end) > SchoolTime.minutes(start) else {
            loadError = "Das Ende muss nach dem Beginn liegen."
            result = nil
            return
        }
        loading = true
        defer { loading = false }
        do {
            result = try await API.freeRooms(start: "\(day)T\(start)", end: "\(day)T\(end)")
            loadError = nil
        } catch {
            result = nil
            loadError = error.localizedDescription
        }
    }
}

import SwiftUI

struct TeacherRoute: Hashable {
    var ref: Ref
    var day: String
}

/// „Wer ist wo?“ – alle Lehrkräfte mit aktuellem Status
struct TeachersView: View {
    @Environment(AppModel.self) private var model

    enum Filter: String, CaseIterable, Identifiable {
        case all = "Alle"
        case free = "Frei"
        case busy = "Im Unterricht"
        var id: String { rawValue }
    }

    @State private var query = ""
    @State private var filter: Filter = .all
    @State private var followNow = true
    @State private var moment = Date()
    @State private var overview: Overview?
    @State private var loadedDay: String?
    @State private var loading = false
    @State private var loadError: String?

    private var day: String { SchoolTime.dayString(followNow ? Date() : moment) }

    var body: some View {
        TimelineView(.everyMinute) { context in
            content(at: followNow ? context.date : moment)
        }
        .navigationTitle("Lehrkräfte")
        .searchable(text: $query, prompt: "Lehrkraft suchen")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if !followNow {
                    Button("Jetzt") {
                        followNow = true
                        moment = Date()
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: WishesRoute()) {
                    Image(systemName: "calendar.badge.clock")
                }
                .accessibilityLabel("Terminwünsche")
            }
            ToolbarItem(placement: .topBarTrailing) {
                DatePicker("Zeitpunkt", selection: Binding(
                    get: { followNow ? Date() : moment },
                    set: { moment = $0; followNow = false }
                ), displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
                .environment(\.locale, Locale(identifier: "de_DE"))
            }
        }
        .refreshable { await load(force: true) }
        .task(id: day) { await load(force: false) }
    }

    private struct Row: Identifiable {
        let item: OverviewItem
        let status: PresenceStatus
        var id: String { item.id }
    }

    @ViewBuilder
    private func content(at now: Date) -> some View {
        let minute = SchoolTime.minutesNow(now)
        let rows = filteredRows(minute: minute)
        List {
            Section {
                Picker("Filter", selection: $filter) {
                    ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
            }
            Section {
                if overview != nil && rows.isEmpty && query.isEmpty {
                    Label(filter == .free ? "Gerade ist niemand frei." : (filter == .all ? "Keine Lehrkräfte gefunden." : "Gerade ist niemand im Unterricht."),
                          systemImage: "person.2.slash")
                        .foregroundStyle(.secondary)
                }
                ForEach(rows) { row in
                    let target = PlanTarget(type: "TEACHER", key: row.item.resource.key, title: row.item.resource.short)
                    NavigationLink(value: TeacherRoute(ref: row.item.resource, day: day)) {
                        TeacherRow(ref: row.item.resource, status: row.status)
                    }
                    .swipeActions(edge: .trailing) {
                        Button {
                            model.toggleFavorite(target)
                        } label: {
                            Label("Favorit", systemImage: model.isFavorite(target) ? "star.slash" : "star")
                        }
                        .tint(.yellow)
                    }
                    .contextMenu {
                        Button {
                            model.push(target)
                        } label: {
                            Label("Stundenplan", systemImage: "calendar")
                        }
                        Button {
                            model.toggleFavorite(target)
                        } label: {
                            Label(model.isFavorite(target) ? "Aus Favoriten entfernen" : "Zu Favoriten",
                                  systemImage: model.isFavorite(target) ? "star.slash" : "star")
                        }
                    }
                }
            } header: {
                if overview != nil {
                    Text(followNow ? "Jetzt, \(SchoolTime.timeString(now)) Uhr"
                                   : "\(SchoolTime.longDate(day)), \(SchoolTime.timeString(now)) Uhr")
                }
            } footer: {
                if let notice = overview?.notice, !notice.isEmpty {
                    Text(notice + " Aufsichten und Termine ohne Klasse fehlen dabei.")
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if overview == nil {
                if let loadError {
                    ContentUnavailableView {
                        Label("Nicht geladen", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(loadError)
                    } actions: {
                        Button("Erneut versuchen") { Task { await load(force: true) } }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Pläne werden geladen …").foregroundStyle(.secondary)
                    }
                }
            } else if rows.isEmpty && !query.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
    }

    private func filteredRows(minute: Int) -> [Row] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return (overview?.items ?? [])
            .filter { item in
                q.isEmpty || [item.resource.short, item.resource.long, item.resource.display].contains { $0.lowercased().contains(q) }
            }
            .map { Row(item: $0, status: PresenceStatus(lessons: $0.lessons, minute: minute)) }
            .filter { row in
                switch filter {
                case .all: return true
                case .free: return row.status.isFree
                case .busy: return row.status.isBusy
                }
            }
            .sorted { sortName($0.item.resource).localizedStandardCompare(sortName($1.item.resource)) == .orderedAscending }
    }

    private func sortName(_ r: Ref) -> String {
        r.display.isEmpty ? r.short : r.display
    }

    private func load(force: Bool) async {
        let d = day
        if !force, loadedDay == d, overview != nil { return }
        loading = true
        defer { loading = false }
        do {
            overview = try await API.overview(type: "TEACHER", date: d)
            loadedDay = d
            loadError = nil
        } catch {
            if overview == nil || loadedDay != d { loadError = error.localizedDescription }
        }
    }
}

struct TeacherRow: View {
    let ref: Ref
    let status: PresenceStatus

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(text: initials(ref.long.isEmpty ? ref.short : ref.long), color: Palette.color(for: ref.short), size: 40)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(ref.long.isEmpty ? ref.name : ref.long)
                        .font(.body)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(ref.short)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    Circle()
                        .fill(status.color)
                        .frame(width: 8, height: 8)
                    Text(status.text(hiding: ref.key))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Karte einer Lehrkraft: Status, heutige Stunden, Freistunden der Woche
struct TeacherDetailView: View {
    let route: TeacherRoute
    @Environment(AppModel.self) private var model
    @State private var week: Timetable?
    @State private var loadError: String?
    @State private var wishDraft: WishDraft?

    private var target: PlanTarget {
        PlanTarget(type: "TEACHER", key: route.ref.key, title: route.ref.short)
    }

    private var name: String { route.ref.long.isEmpty ? route.ref.name : route.ref.long }

    var body: some View {
        TimelineView(.everyMinute) { context in
            list(now: context.date)
        }
        .navigationTitle(route.ref.short)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.toggleFavorite(target)
                } label: {
                    Image(systemName: model.isFavorite(target) ? "star.fill" : "star")
                }
                .accessibilityLabel(model.isFavorite(target) ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen")
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $wishDraft) { draft in
            WishEditor(draft: draft)
        }
    }

    @ViewBuilder
    private func list(now: Date) -> some View {
        let dayLessons = week?.days.first { $0.date == route.day }?.lessons ?? []
        let isToday = SchoolTime.isToday(route.day)
        List {
            Section {
                HStack(spacing: 16) {
                    AvatarView(text: initials(name), color: Palette.color(for: route.ref.short), size: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(name).font(.title2.weight(.semibold))
                        Text(route.ref.short).foregroundStyle(.secondary)
                        if week != nil && isToday {
                            let status = PresenceStatus(lessons: dayLessons, minute: SchoolTime.minutesNow(now))
                            HStack(spacing: 6) {
                                Circle().fill(status.color).frame(width: 8, height: 8)
                                Text(status.text(hiding: route.ref.key))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(.vertical, 6)
                NavigationLink(value: target) {
                    Label("Ganzer Stundenplan", systemImage: "calendar")
                }
                Button {
                    wishDraft = WishDraft(teacher: route.ref, date: route.day)
                } label: {
                    Label("Terminwunsch anlegen", systemImage: "calendar.badge.plus")
                }
            }

            let wishes = model.wishes(for: route.ref.key)
            if !wishes.isEmpty {
                Section("Deine Terminwünsche") {
                    ForEach(wishes) { wish in
                        Button { wishDraft = WishDraft(wish: wish) } label: { WishRow(wish: wish) }
                    }
                }
            }

            if let week {
                Section(isToday ? "Heute" : SchoolTime.longDate(route.day)) {
                    if dayLessons.isEmpty {
                        Text("Kein Unterricht").foregroundStyle(.secondary)
                    }
                    ForEach(DayItem.build(dayLessons)) { item in
                        switch item {
                        case .lesson(let lesson):
                            NavigationLink(value: lesson) {
                                LessonRow(lesson: lesson, unit: model.units(for: lesson.start), hiding: route.ref.key)
                            }
                        case .gap(let start, let end):
                            GapRow(start: start, end: end)
                        }
                    }
                }

                Section {
                    ForEach(week.days.filter { SchoolTime.weekdayIndex($0.date) < 5 || !$0.lessons.isEmpty }) { d in
                        let free = FreeWindows(d.lessons)
                        Button {
                            let gap = free.gaps.first
                            wishDraft = WishDraft(teacher: route.ref, date: d.date, start: gap?.start ?? free.last, end: gap?.end)
                        } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(SchoolTime.weekdayShort(d.date)) \(SchoolTime.shortDate(d.date))")
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 72, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                if !d.holiday.isEmpty {
                                    Text(d.holiday).foregroundStyle(.green)
                                } else if free.first == nil {
                                    Text("kein Unterricht").foregroundStyle(.secondary)
                                } else {
                                    Text(free.gaps.isEmpty ? "keine Freistunde"
                                                           : free.gaps.map { "\($0.start)–\($0.end)" }.joined(separator: ", "))
                                    Text("im Haus etwa \(free.first ?? "") – \(free.last ?? "")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .font(.subheadline)
                        }
                        .foregroundStyle(Color.primary)
                        }
                        .disabled(d.date < SchoolTime.dayString(Date()))
                    }
                } header: {
                    Text("Freistunden dieser Woche")
                } footer: {
                    Text("Zeiten zwischen der ersten und letzten Stunde des Tages – dann ist die Lehrkraft meist im Haus. Tippe auf einen Tag, um dir einen Terminwunsch zu merken.")
                }

                if !week.notice.isEmpty {
                    Section {
                        Label {
                            Text(week.notice).font(.footnote).foregroundStyle(.secondary)
                        } icon: {
                            Image(systemName: "info.circle").foregroundStyle(.orange)
                        }
                    }
                }
            } else if let loadError {
                Section {
                    Label(loadError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    HStack {
                        ProgressView()
                        Text("Wird geladen …").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func load() async {
        let monday = SchoolTime.monday(of: route.day)
        do {
            week = try await API.timetable(target, start: monday, end: SchoolTime.addDays(monday, 6))
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }
}

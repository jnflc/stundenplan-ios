import SwiftUI
import UserNotifications

/// Liste der Terminwünsche (nur lokal gespeichert)
struct WishesView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: WishDraft?
    @State private var checking = false

    var body: some View {
        let upcoming = model.upcomingWishes
        let past = model.accountWishes.filter(\.isPast)
        List {
            if !upcoming.isEmpty {
                Section {
                    ForEach(upcoming) { wish in
                        Button { editing = WishDraft(wish: wish) } label: { WishRow(wish: wish) }
                            .swipeActions {
                                Button("Löschen", role: .destructive) { model.delete(wish) }
                            }
                            .contextMenu {
                                Button {
                                    model.push(wish.target)
                                } label: {
                                    Label("Plan von \(wish.teacherShort)", systemImage: "calendar")
                                }
                                Button(role: .destructive) { model.delete(wish) } label: {
                                    Label("Löschen", systemImage: "trash")
                                }
                            }
                    }
                } header: {
                    Text("Anstehend")
                } footer: {
                    Text("Die App prüft den Plan der Lehrkraft beim Öffnen und im Hintergrund. Wird in der Zeit eine Vertretung oder anderer Unterricht eingetragen, bekommst du eine Mitteilung. Die Wünsche bleiben auf diesem iPhone, WebUntis erfährt davon nichts.")
                }
            }
            if !past.isEmpty {
                Section("Vergangen") {
                    ForEach(past.reversed()) { wish in
                        WishRow(wish: wish)
                            .foregroundStyle(.secondary)
                            .swipeActions {
                                Button("Löschen", role: .destructive) { model.delete(wish) }
                            }
                    }
                }
            }
        }
        .overlay {
            if upcoming.isEmpty && past.isEmpty {
                ContentUnavailableView {
                    Label("Keine Terminwünsche", systemImage: "calendar.badge.clock")
                } description: {
                    Text("Merke dir, wann du mit einer Lehrkraft sprechen möchtest. Du wirst benachrichtigt, wenn sie in dieser Zeit doch Unterricht bekommt.")
                } actions: {
                    Button("Terminwunsch anlegen") { editing = WishDraft() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Terminwünsche")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editing = WishDraft()
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Terminwunsch anlegen")
            }
        }
        .refreshable { await model.checkWishes() }
        .task {
            checking = true
            await model.checkWishes()
            checking = false
        }
        .sheet(item: $editing) { draft in
            WishEditor(draft: draft)
        }
    }
}

struct WishRow: View {
    let wish: Wish

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AvatarView(text: initials(wish.teacherName.isEmpty ? wish.teacherShort : wish.teacherName),
                       color: Palette.color(for: wish.teacherShort), size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(wish.displayName).font(.headline).foregroundStyle(Color.primary)
                Text(wish.timeText).font(.subheadline).foregroundStyle(.secondary)
                if !wish.note.isEmpty {
                    Text(wish.note).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                if !wish.isPast { WishStatus(wish: wish) }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

struct WishStatus: View {
    let wish: Wish

    var body: some View {
        switch wish.state {
        case .free:
            Label("Laut Plan frei", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(.green)
        case .conflict:
            Label("Jetzt Unterricht: \(wish.conflict)", systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(.orange)
        case .absent:
            Label(wish.conflict.isEmpty ? "Lehrkraft evtl. abwesend" : wish.conflict, systemImage: "person.fill.questionmark")
                .font(.caption.weight(.medium))
                .foregroundStyle(.red)
        case .unknown:
            Label("Plan nicht geprüft", systemImage: "questionmark.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Entwurf für den Editor (neu oder bestehend)
struct WishDraft: Identifiable {
    var id = UUID()
    var wish: Wish?
    var teacher: Ref?
    var date: String?
    var start: String?
    var end: String?
}

/// Terminwunsch anlegen oder ändern
struct WishEditor: View {
    let draft: WishDraft
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var teacherKey = ""
    @State private var teacherShort = ""
    @State private var teacherName = ""
    @State private var day = Date()
    @State private var from = Date()
    @State private var to = Date()
    @State private var note = ""
    @State private var dayLessons: [Lesson]?
    @State private var loadError: String?
    @State private var saving = false

    private var dateString: String { SchoolTime.dayString(day) }
    private var fromString: String { SchoolTime.timeString(from) }
    private var toString: String { SchoolTime.timeString(to) }

    private var probe: Wish {
        Wish(accountID: model.activeAccountID ?? "", teacherKey: teacherKey, teacherShort: teacherShort,
             teacherName: teacherName, date: dateString, start: fromString, end: toString)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if draft.wish == nil && draft.teacher == nil {
                        NavigationLink {
                            TeacherPicker { entry in
                                teacherKey = entry.key
                                teacherShort = entry.short
                                teacherName = entry.long.isEmpty ? entry.display : entry.long
                            }
                        } label: {
                            LabeledContent("Lehrkraft", value: teacherKey.isEmpty ? "Auswählen" : teacherShort)
                        }
                    } else {
                        LabeledContent("Lehrkraft", value: teacherName.isEmpty ? teacherShort : "\(teacherName) (\(teacherShort))")
                    }
                    DatePicker("Datum", selection: $day, displayedComponents: .date)
                    DatePicker("Von", selection: $from, displayedComponents: .hourAndMinute)
                    DatePicker("Bis", selection: $to, displayedComponents: .hourAndMinute)
                } footer: {
                    if to <= from { Text("„Bis“ muss nach „Von“ liegen.").foregroundStyle(.red) }
                }
                .environment(\.locale, Locale(identifier: "de_DE"))

                Section("Notiz") {
                    TextField("z. B. Gespräch über das Referat", text: $note, axis: .vertical)
                        .lineLimit(1...4)
                }

                if !teacherKey.isEmpty {
                    planSection
                }
            }
            .navigationTitle(draft.wish == nil ? "Terminwunsch" : "Terminwunsch bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") { Task { await save() } }
                        .disabled(teacherKey.isEmpty || to <= from || saving)
                }
            }
            .onAppear(perform: setup)
            .task(id: "\(teacherKey)|\(dateString)") { await loadDay() }
        }
    }

    @ViewBuilder
    private var planSection: some View {
        Section {
            if let dayLessons {
                let busy = WishChecker.busy(dayLessons, wish: probe)
                if busy.isEmpty {
                    Label("\(teacherShort) hat in dieser Zeit keinen Unterricht.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    ForEach(busy) { l in
                        Label(WishChecker.describe(l, hiding: teacherKey), systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                let free = FreeWindows(dayLessons)
                if dayLessons.filter({ !$0.isCancelled }).isEmpty {
                    Text("An diesem Tag hat \(teacherShort) keinen Unterricht.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(free.gaps.enumerated()), id: \.offset) { _, gap in
                        Button {
                            setTimes(gap.start, gap.end)
                        } label: {
                            Label("Freistunde \(gap.start)–\(gap.end) übernehmen", systemImage: "clock.arrow.circlepath")
                        }
                    }
                    if let last = free.last {
                        Button {
                            let end = DayItem.fmt(min(SchoolTime.minutes(last) + 30, 24 * 60 - 1))
                            setTimes(last, end)
                        } label: {
                            Label("Nach der letzten Stunde (ab \(last))", systemImage: "clock.arrow.circlepath")
                        }
                    }
                }
            } else if let loadError {
                Label(loadError, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            } else {
                HStack {
                    ProgressView()
                    Text("Plan wird geladen …").foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Plan von \(teacherShort) am \(SchoolTime.shortDate(dateString))")
        } footer: {
            Text("Wird später in dieser Zeit Unterricht eingetragen (z. B. eine Vertretung), meldet die App das.")
        }
    }

    private func setup() {
        if let w = draft.wish {
            teacherKey = w.teacherKey
            teacherShort = w.teacherShort
            teacherName = w.teacherName
            note = w.note
            day = SchoolTime.date(w.date, "12:00") ?? Date()
            from = SchoolTime.date(w.date, w.start) ?? Date()
            to = SchoolTime.date(w.date, w.end) ?? Date()
            return
        }
        if let t = draft.teacher {
            teacherKey = t.key
            teacherShort = t.short
            teacherName = t.long.isEmpty ? t.display : t.long
        }
        let d = draft.date ?? SchoolTime.defaultSchoolDay()
        day = SchoolTime.date(d, "12:00") ?? Date()
        setTimes(draft.start ?? "13:30", draft.end ?? "14:00")
    }

    private func setTimes(_ start: String, _ end: String) {
        from = SchoolTime.date(dateString, start) ?? from
        to = SchoolTime.date(dateString, end) ?? to
    }

    private func loadDay() async {
        guard !teacherKey.isEmpty else { return }
        dayLessons = nil
        loadError = nil
        do {
            let tt = try await API.timetable(PlanTarget(type: "TEACHER", key: teacherKey, title: teacherShort),
                                             start: dateString, end: dateString)
            let d = tt.days.first { $0.date == dateString }
            if d?.status.hasPrefix("NOT_ALLOWED") == true {
                loadError = "Der Plan dieser Lehrkraft ist für dein Konto nicht abrufbar. Der Wunsch wird trotzdem gespeichert, kann aber nicht geprüft werden."
            } else {
                dayLessons = d?.lessons ?? []
            }
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        var wish = draft.wish ?? probe
        let moved = wish.date != dateString || wish.start != fromString || wish.end != toString || wish.teacherKey != teacherKey
        wish.teacherKey = teacherKey
        wish.teacherShort = teacherShort
        wish.teacherName = teacherName
        wish.date = dateString
        wish.start = fromString
        wish.end = toString
        wish.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.wish == nil || moved {
            if let dayLessons {
                WishChecker.prepare(&wish, dayLessons: dayLessons)
            } else {
                wish.knownBusy = []
                wish.state = .unknown
            }
            wish.notified = ""
        }
        model.save(wish)
        // Für die Benachrichtigung einmal um Erlaubnis fragen
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        dismiss()
    }
}

/// Lehrkraft aus dem Katalog wählen
struct TeacherPicker: View {
    var onPick: (CatalogEntry) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let teachers = model.catalog.filter { $0.type == "TEACHER" }
            .filter { query.isEmpty || [$0.short, $0.long, $0.display].contains { $0.localizedCaseInsensitiveContains(query) } }
            .sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        List(teachers, id: \.key) { entry in
            Button {
                onPick(entry)
                dismiss()
            } label: {
                HStack(spacing: 12) {
                    AvatarView(text: initials(entry.long.isEmpty ? entry.short : entry.long), color: Palette.color(for: entry.short), size: 32)
                    VStack(alignment: .leading) {
                        Text(entry.title).foregroundStyle(Color.primary)
                        if !entry.subtitle.isEmpty { Text(entry.subtitle).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .overlay {
            if model.catalog.isEmpty {
                if model.catalogLoading { ProgressView() } else {
                    ContentUnavailableView("Keine Lehrkräfte", systemImage: "person.2.slash",
                                           description: Text("Die Liste der Lehrkräfte ist noch nicht geladen."))
                }
            } else if teachers.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .searchable(text: $query, prompt: "Lehrkraft suchen")
        .navigationTitle("Lehrkraft")
        .task { if model.catalog.isEmpty { await model.loadCatalog() } }
    }
}

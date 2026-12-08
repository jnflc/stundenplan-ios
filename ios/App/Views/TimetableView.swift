import SwiftUI

enum PlanMode: String, CaseIterable {
    /// Liste eines Tages bzw. der Woche
    case day, week
    /// Zeitraster wie in der Kalender-App
    case dayGrid, weekGrid

    var isSingleDay: Bool { self == .day || self == .dayGrid }
    var isGrid: Bool { self == .dayGrid || self == .weekGrid }
}

/// Wochenleiste wie in der Kalender-App: Tag antippen, Wochen seitenweise wischen.
/// Der Auswahlkreis gleitet zum gewählten Tag.
struct WeekStrip: View {
    @Binding var selected: String
    /// Sichtbare Tage einer Woche (Montag → Tage)
    var days: (String) -> [String]
    /// zusätzlicher Abstand links, damit die Tage über den Spalten des Wochenrasters stehen
    var leading: CGFloat = 0
    /// Tag mit Klassen-/Kursarbeit (Punkt unter dem Datum)
    var hasExam: (String) -> Bool = { _ in false }
    /// Ausgewählten Tag hervorheben (in der Wochenansicht nicht)
    var showsSelection = true
    /// Tippen auf einen Tag (sonst: Tag auswählen)
    var onTap: ((String) -> Void)?

    @State private var page: String
    @State private var weeks: [String]
    @Namespace private var selection
    /// Kreisgröße wächst mit der eingestellten Schriftgröße
    @ScaledMetric(relativeTo: .title3) private var circle: CGFloat = 38

    init(selected: Binding<String>, days: @escaping (String) -> [String], leading: CGFloat = 0,
         hasExam: @escaping (String) -> Bool = { _ in false }, showsSelection: Bool = true,
         onTap: ((String) -> Void)? = nil) {
        _selected = selected
        self.days = days
        self.leading = leading
        self.hasExam = hasExam
        self.showsSelection = showsSelection
        self.onTap = onTap
        let monday = SchoolTime.monday(of: selected.wrappedValue)
        _page = State(initialValue: monday)
        _weeks = State(initialValue: Self.weeks(around: monday))
    }

    static func weeks(around monday: String) -> [String] {
        let start = SchoolTime.addDays(monday, -7 * 52)
        return (0...104).map { SchoolTime.addDays(start, 7 * $0) }
    }

    var body: some View {
        TabView(selection: $page) {
            ForEach(weeks, id: \.self) { monday in
                row(monday).tag(monday)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(height: min(circle, 60) + 42)
        .onChange(of: selected) { _, new in
            let monday = SchoolTime.monday(of: new)
            if !weeks.contains(monday) { weeks = Self.weeks(around: monday) }
            if page != monday { withAnimation(.smooth(duration: 0.3)) { page = monday } }
        }
        .onChange(of: page) { _, new in
            guard new != SchoolTime.monday(of: selected) else { return }
            // gleicher Wochentag in der neuen Woche (wie in der Kalender-App)
            let index = min(SchoolTime.weekdayIndex(selected), 4)
            withAnimation(.snappy) { selected = SchoolTime.addDays(new, index) }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func row(_ monday: String) -> some View {
        HStack(spacing: 0) {
            ForEach(days(monday), id: \.self) { day in
                dayButton(day)
            }
        }
        .padding(.horizontal, 8)
        .padding(.leading, leading)
        .padding(.vertical, 4)
    }

    private func dayButton(_ day: String) -> some View {
        let isSelected = showsSelection && day == selected
        let isToday = SchoolTime.isToday(day)
        return Button {
            if let onTap {
                onTap(day)
            } else {
                withAnimation(.snappy) { selected = day }
            }
        } label: {
            VStack(spacing: 4) {
                Text(SchoolTime.weekdayShort(day))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isToday && !isSelected ? Color.red : Color.secondary)
                Text(SchoolTime.dayNumber(day))
                    .font(.title3.weight(isSelected || isToday ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? Color.white : (isToday ? Color.red : Color.primary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: min(circle, 60), height: min(circle, 60))
                    .background {
                        if isSelected {
                            Circle()
                                .fill(isToday ? Color.red : Color.accentColor)
                                .matchedGeometryEffect(id: "selection", in: selection)
                        }
                    }
                Circle()
                    .fill(Color.purple)
                    .frame(width: 5, height: 5)
                    .opacity(hasExam(day) ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(SchoolTime.longDate(day) + (hasExam(day) ? ", Arbeit" : ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Stundenplan eines Elements (eigener Plan, Lehrkraft, Klasse, Raum, Fach).
/// Tage bzw. Wochen liegen nebeneinander und werden wie in der Kalender-App geblättert.
struct TimetableView: View {
    let target: PlanTarget
    var mine = false

    @Environment(AppModel.self) private var model
    @AppStorage("planMode") private var mode: PlanMode = .day
    @State private var selected: String
    @State private var page: String
    @State private var pages: [String]
    @State private var weeks: [String: Timetable] = [:]
    @State private var errors: [String: String] = [:]
    @State private var inFlight: Set<String> = []
    @State private var showDatePicker = false
    @State private var showFilter = false
    @State private var alert: String?
    @State private var wishDraft: WishDraft?
    @State private var filter = SubjectFilter()
    /// Stunde (Beginn), deren Details nach dem Laden geöffnet werden sollen (Link aus dem Kalender)
    @State private var pendingLesson: String?
    /// „date|start“ der eigenen Stunden, nach denen der Raum heute frei bleibt (Stühle hochstellen)
    @State private var chairKeys: Set<String> = []

    init(target: PlanTarget, mine: Bool = false) {
        self.target = target
        self.mine = mine
        let day = SchoolTime.defaultSchoolDay()
        let mode = PlanMode(rawValue: UserDefaults.standard.string(forKey: "planMode") ?? "") ?? .day
        let pages = Self.makePages(around: day, mode: mode, weekend: [])
        _selected = State(initialValue: day)
        _pages = State(initialValue: pages)
        _page = State(initialValue: Self.pageID(for: day, mode: mode, pages: pages))
    }

    private var weekStart: String { SchoolTime.monday(of: selected) }
    private var hiding: String? { mine ? nil : target.key }
    private var filterID: String {
        SubjectFilterStore.id(accountID: model.activeAccountID ?? "", type: target.type, key: target.key)
    }
    private var loadKey: String { "\(target.type)|\(target.key)|\(mine)|\(model.childKey ?? "")|\(weekStart)" }

    // MARK: Daten (mit Fächerfilter)

    private func planDay(_ date: String) -> PlanDay? {
        weeks[SchoolTime.monday(of: date)]?.days.first { $0.date == date }
    }

    private func lessons(_ date: String) -> [Lesson] {
        (planDay(date)?.lessons ?? []).filter { filter.shows($0.subjectShorts) }
    }

    private func hiddenCount(_ dates: [String]) -> Int {
        var hidden = 0
        for date in dates {
            let all = planDay(date)?.lessons.count ?? 0
            hidden += all - lessons(date).count
        }
        return hidden
    }

    private func visibleDays(of monday: String) -> [String] {
        (0..<7).map { SchoolTime.addDays(monday, $0) }.enumerated()
            .filter { index, day in index < 5 || !lessons(day).isEmpty }
            .map(\.element)
    }

    private func dayMap(_ monday: String) -> [String: PlanDay] {
        var map: [String: PlanDay] = [:]
        for d in weeks[monday]?.days ?? [] {
            var copy = d
            copy.lessons = lessons(d.date)
            map[d.date] = copy
        }
        return map
    }

    /// Wochentage (5 = Sa, 6 = So), an denen in geladenen Wochen Unterricht ist
    private var weekendKey: String {
        var set = Set<Int>()
        for tt in weeks.values {
            for d in tt.days where !d.lessons.isEmpty {
                let i = SchoolTime.weekdayIndex(d.date)
                if i >= 5 { set.insert(i) }
            }
        }
        return set.sorted().map(String.init).joined()
    }

    // MARK: Seiten

    /// Seiten: Schultage (plus Wochenendtage mit Unterricht) bzw. Wochen, ein halbes Jahr um den Tag
    static func makePages(around day: String, mode: PlanMode, weekend: Set<Int>) -> [String] {
        let start = SchoolTime.addDays(SchoolTime.monday(of: day), -7 * 26)
        if mode.isSingleDay {
            return (0..<(7 * 53)).map { SchoolTime.addDays(start, $0) }.filter {
                let i = SchoolTime.weekdayIndex($0)
                return i < 5 || weekend.contains(i)
            }
        }
        return (0..<53).map { SchoolTime.addDays(start, 7 * $0) }
    }

    /// Seite, die zu einem Tag gehört (am Wochenende ohne Unterricht: der folgende Montag)
    static func pageID(for day: String, mode: PlanMode, pages: [String]) -> String {
        guard mode.isSingleDay else { return SchoolTime.monday(of: day) }
        if pages.contains(day) { return day }
        return pages.first { $0 > day } ?? day
    }

    private var weekendDays: Set<Int> { Set(weekendKey.compactMap { Int(String($0)) }) }

    private func rebuildPages(around day: String) {
        pages = Self.makePages(around: day, mode: mode, weekend: weekendDays)
    }

    private func pageID(for day: String) -> String {
        Self.pageID(for: day, mode: mode, pages: pages)
    }

    private func syncPage(animated: Bool) {
        // Am Rand des Bereichs neu ausrichten, damit man endlos blättern kann
        if let index = pages.firstIndex(of: pageID(for: selected)) {
            if index < 5 || index > pages.count - 6 { rebuildPages(around: selected) }
        } else {
            rebuildPages(around: selected)
        }
        let goal = pageID(for: selected)
        guard page != goal else { return }
        if animated {
            withAnimation(.smooth(duration: 0.3)) { page = goal }
        } else {
            page = goal
        }
    }

    // MARK: Ansicht

    var body: some View {
        VStack(spacing: 0) {
            header
            pager
        }
        .navigationTitle(mine ? SchoolTime.monthYear(selected) : target.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .refreshable { await load(week: weekStart, force: true) }
        .task(id: loadKey) {
            await loadAround()
            await loadChairs()
        }
        .onAppear {
            filter = SubjectFilterStore.load(filterID)
            applyDateRequest()
        }
        .onChange(of: model.planDateRequest) { applyDateRequest() }
        .onChange(of: weeks.count) { openPendingLesson() }
        .onChange(of: selected) { syncPage(animated: true) }
        .onChange(of: page) { _, new in pageChanged(new) }
        .onChange(of: mode) {
            rebuildPages(around: selected)
            syncPage(animated: false)
        }
        .onChange(of: weekendKey) {
            if mode.isSingleDay { rebuildPages(around: selected) }
        }
        .onChange(of: filter) { _, new in filterChanged(new) }
        .sheet(isPresented: $showDatePicker) { DatePickerSheet(day: $selected) }
        .sheet(item: $wishDraft) { draft in WishEditor(draft: draft) }
        .sheet(isPresented: $showFilter) {
            SubjectFilterSheet(filter: $filter, options: subjectOptions)
        }
        .alert("Kalender", isPresented: alertBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alert ?? "")
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })
    }

    private var header: some View {
        VStack(spacing: 0) {
            WeekStrip(selected: $selected, days: { visibleDays(of: $0) },
                      leading: mode == .weekGrid ? CalendarGrid.axisWidth : 0,
                      hasExam: { d in lessons(d).contains(where: \.isExam) },
                      showsSelection: mode.isSingleDay,
                      onTap: { tapDay($0) })
            if mode.isGrid {
                gridNotes
            }
            Divider()
        }
        // Material reicht bis unter die Navigationsleiste – Leiste und Wochenleiste wirken wie eine Einheit
        .background(.bar, ignoresSafeAreaEdges: .top)
    }

    @ViewBuilder
    private var gridNotes: some View {
        let notice = weeks[weekStart]?.notice ?? ""
        if !notice.isEmpty {
            Label(notice, systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .padding(.horizontal)
                .padding(.bottom, 6)
        }
        if filter.isActive {
            filterButton(count: hiddenCount(mode == .dayGrid ? [selected] : visibleDays(of: weekStart)))
                .font(.caption)
                .padding(.horizontal)
                .padding(.bottom, 6)
        }
    }

    /// Seiten nebeneinander, Blättern mit der Seiten-Ansicht des Systems (wie in der Kalender-App)
    private var pager: some View {
        TabView(selection: $page) {
            ForEach(pages, id: \.self) { id in
                pageView(id).tag(id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .id(mode)
        .transition(.opacity)
    }

    @ViewBuilder
    private func pageView(_ id: String) -> some View {
        let monday = SchoolTime.monday(of: id)
        Group {
            if weeks[monday] == nil {
                loadingPage(monday)
            } else {
                switch mode {
                case .day:
                    dayList(id)
                case .week:
                    weekList(monday)
                case .dayGrid:
                    CalendarGrid(dates: [id], days: dayMap(monday), hiding: hiding,
                                 units: model.profile?.units ?? [], scale: 1.5, compact: false,
                                 chairKeys: mine ? chairKeys : [],
                                 menu: { AnyView(lessonMenu($0)) })
                        .overlay { emptyDay(id) }
                case .weekGrid:
                    CalendarGrid(dates: visibleDays(of: monday), days: dayMap(monday), hiding: hiding,
                                 units: model.profile?.units ?? [], scale: 1.15, compact: true,
                                 onSelectDay: { tapDay($0) },
                                 chairKeys: mine ? chairKeys : [],
                                 menu: { AnyView(lessonMenu($0)) })
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: weeks[monday] != nil)
    }

    @ViewBuilder
    private func loadingPage(_ monday: String) -> some View {
        if let error = errors[monday] {
            ContentUnavailableView {
                Label("Nicht geladen", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("Erneut versuchen") { Task { await load(week: monday, force: true) } }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task { await load(week: monday) }
        }
    }

    private func dayList(_ date: String) -> some View {
        let monday = SchoolTime.monday(of: date)
        return List {
            noticeSection(monday)
            if filter.isActive {
                filterButton(count: hiddenCount([date]))
                    .font(.footnote)
            }
            daySection(date, withHeader: false)
        }
        .listStyle(.plain)
        .overlay { emptyDay(date) }
    }

    private func weekList(_ monday: String) -> some View {
        List {
            noticeSection(monday)
            if filter.isActive {
                filterButton(count: hiddenCount(visibleDays(of: monday)))
                    .font(.footnote)
            }
            ForEach(visibleDays(of: monday), id: \.self) { d in
                daySection(d, withHeader: true)
            }
        }
        .listStyle(.plain)
    }

    @ViewBuilder
    private func noticeSection(_ monday: String) -> some View {
        if let notice = weeks[monday]?.notice, !notice.isEmpty {
            Section {
                Label {
                    Text(notice).font(.footnote).foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "info.circle").foregroundStyle(.orange)
                }
            }
        }
    }

    private func filterButton(count: Int) -> some View {
        Button {
            showFilter = true
        } label: {
            Label(count == 0 ? "Fächerfilter aktiv" : (count == 1 ? "1 Stunde durch Fächerfilter ausgeblendet" : "\(count) Stunden durch Fächerfilter ausgeblendet"),
                  systemImage: "line.3.horizontal.decrease.circle.fill")
        }
    }

    @ViewBuilder
    private func emptyDay(_ date: String) -> some View {
        let d = planDay(date)
        if weeks[SchoolTime.monday(of: date)] != nil, lessons(date).isEmpty,
           d?.holiday.isEmpty ?? true, d?.entries.isEmpty ?? true {
            if d?.status.hasPrefix("NOT_ALLOWED") == true {
                ContentUnavailableView("Keine Berechtigung", systemImage: "lock",
                                       description: Text("Dein Konto darf diesen Plan nicht abrufen."))
            } else {
                ContentUnavailableView("Kein Unterricht", systemImage: "sun.max",
                                       description: Text(SchoolTime.longDate(date)))
            }
        }
    }

    @ViewBuilder
    private func daySection(_ date: String, withHeader: Bool) -> some View {
        let d = planDay(date)
        let dayLessons = lessons(date)
        Section {
            if let holiday = d?.holiday, !holiday.isEmpty {
                Label(holiday, systemImage: "beach.umbrella")
                    .foregroundStyle(.green)
            }
            ForEach(d?.entries ?? [], id: \.self) { entry in
                Label(entry, systemImage: "calendar.badge.clock").foregroundStyle(.secondary)
            }
            ForEach(DayItem.build(dayLessons)) { item in
                switch item {
                case .lesson(let lesson):
                    NavigationLink(value: lesson) {
                        LessonRow(lesson: lesson, unit: model.units(for: lesson.start), hiding: hiding,
                                  chairsUp: mine && chairKeys.contains("\(lesson.date)|\(lesson.start)"))
                    }
                    .listRowBackground(lesson.isExam ? Color.purple.opacity(0.14) : (lesson.isNow() ? Color.accentColor.opacity(0.08) : nil))
                    .contextMenu { lessonMenu(lesson) }
                case .gap(let start, let end):
                    GapRow(start: start, end: end)
                }
            }
            if withHeader && dayLessons.isEmpty && (d?.holiday.isEmpty ?? true) {
                Text(d?.status.hasPrefix("NOT_ALLOWED") == true ? "Keine Berechtigung" : "Kein Unterricht")
                    .foregroundStyle(.secondary)
            }
        } header: {
            if withHeader {
                Text(SchoolTime.longDate(date))
                    .foregroundStyle(SchoolTime.isToday(date) ? Color.red : Color.primary)
            }
        }
    }

    @ViewBuilder
    private func lessonMenu(_ lesson: Lesson) -> some View {
        ForEach(lesson.teachers.filter { !$0.isRemoved && $0.key != target.key }, id: \.self) { t in
            Button {
                model.push(PlanTarget(type: "TEACHER", key: t.key, title: t.short))
            } label: {
                Label("Plan von \(t.short)", systemImage: "person")
            }
        }
        ForEach(lesson.rooms.filter { !$0.isRemoved && $0.key != target.key }, id: \.self) { r in
            Button {
                model.push(PlanTarget(type: "ROOM", key: r.key, title: r.short))
            } label: {
                Label("Belegung \(r.short)", systemImage: "mappin.and.ellipse")
            }
        }
        if let subject = lesson.subjectShorts.first {
            Button {
                var f = filter
                if f.mode == .include {
                    f.subjects.removeAll { $0 == subject }
                } else {
                    f.mode = .exclude
                    if !f.subjects.contains(subject) { f.subjects.append(subject) }
                }
                withAnimation(.snappy) { filter = f }
            } label: {
                Label("\(subject) ausblenden", systemImage: "eye.slash")
            }
        }
        if !lesson.isCancelled {
            Button {
                Task { await addToCalendar([lesson]) }
            } label: {
                Label("Zum Kalender hinzufügen", systemImage: "calendar.badge.plus")
            }
        }
    }

    // MARK: Werkzeugleiste

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if selected != SchoolTime.defaultSchoolDay() {
                Button("Heute") {
                    withAnimation(.snappy) { selected = SchoolTime.defaultSchoolDay() }
                }
                .transition(.opacity)
            }
        }
        if !mine {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.toggleFavorite(target)
                } label: {
                    Image(systemName: model.isFavorite(target) ? "star.fill" : "star")
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(model.isFavorite(target) ? "Aus Favoriten entfernen" : "Zu Favoriten hinzufügen")
                .sensoryFeedback(.success, trigger: model.isFavorite(target))
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showFilter = true
            } label: {
                Image(systemName: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityLabel(filter.isActive ? "Fächerfilter (aktiv)" : "Fächer filtern")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("Ansicht", selection: $mode.animation(.easeInOut(duration: 0.25))) {
                    Section("Liste") {
                        Label("Tag", systemImage: "list.bullet").tag(PlanMode.day)
                        Label("Woche", systemImage: "list.bullet.rectangle").tag(PlanMode.week)
                    }
                    Section("Kalender") {
                        Label("Tag", systemImage: "calendar.day.timeline.left").tag(PlanMode.dayGrid)
                        Label("Woche", systemImage: "calendar").tag(PlanMode.weekGrid)
                    }
                }
                Button {
                    showDatePicker = true
                } label: {
                    Label("Datum wählen", systemImage: "calendar.circle")
                }
                if target.type == "TEACHER" && !mine {
                    Button {
                        let gap = FreeWindows(lessons(selected)).gaps.first
                        wishDraft = WishDraft(teacher: teacherRef, date: selected, start: gap?.start, end: gap?.end)
                    } label: {
                        Label("Terminwunsch anlegen", systemImage: "calendar.badge.plus")
                    }
                }
                Divider()
                Button {
                    Task { await addToCalendar(weekLessons) }
                } label: {
                    Label("Woche in Kalender übernehmen", systemImage: "calendar.badge.plus")
                }
                .disabled(weekLessons.isEmpty)
                ShareLink(item: ICSDocument(title: mine ? "Stundenplan" : target.title, events: CalendarExport.events(from: weekLessons, ownTeacherPlan: target.type == "TEACHER")),
                          preview: SharePreview("Stundenplan.ics", image: Image(systemName: "calendar"))) {
                    Label("Als Kalenderdatei teilen", systemImage: "square.and.arrow.up")
                }
                .disabled(weekLessons.isEmpty)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("Weitere Aktionen")
        }
    }

    /// Lehrkraft dieses Plans als Ref (für Terminwünsche)
    private var teacherRef: Ref {
        let e = model.entry(type: "TEACHER", key: target.key)
        return Ref(type: "TEACHER", key: target.key, id: nil, short: e?.short ?? target.title,
                   long: e?.long ?? "", display: e?.display ?? target.title, state: "regular", replaced: "")
    }

    private var weekLessons: [Lesson] {
        visibleDays(of: weekStart).flatMap { lessons($0) }.filter { !$0.isCancelled }
    }

    /// Fächer für den Filter: die aus den geladenen Wochen, dazu alle der Schule
    private var subjectOptions: [SubjectOption] {
        var seen: [String: String] = [:]
        for tt in weeks.values {
            for d in tt.days {
                for l in d.lessons {
                    for s in l.subjects where !s.short.isEmpty && seen[s.short] == nil {
                        seen[s.short] = s.long
                    }
                }
            }
        }
        for s in filter.subjects where seen[s] == nil {
            seen[s] = model.catalog.first { $0.type == "SUBJECT" && $0.short == s }?.long ?? ""
        }
        var options = seen.map { SubjectOption(short: $0.key, long: $0.value, inPlan: true) }
        let more = model.catalog.filter { $0.type == "SUBJECT" && !$0.short.isEmpty && seen[$0.short] == nil }
        options += more.map { SubjectOption(short: $0.short, long: $0.long, inPlan: false) }
        return options.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    // MARK: Laden

    private func loadAround() async {
        await load(week: weekStart)
        // Nachbarwochen vorab laden, damit das Wischen sofort Inhalt zeigt
        await load(week: SchoolTime.addDays(weekStart, 7))
        await load(week: SchoolTime.addDays(weekStart, -7))
    }

    private func load(week: String, force: Bool = false) async {
        if !force, weeks[week] != nil { return }
        if inFlight.contains(week) { return }
        inFlight.insert(week)
        defer { inFlight.remove(week) }
        do {
            let end = SchoolTime.addDays(week, 6)
            let result = mine
                ? try await API.myTimetable(start: week, end: end, childKey: model.childKey)
                : try await API.timetable(target, start: week, end: end)
            weeks[week] = result
            errors[week] = nil
        } catch {
            if weeks[week] == nil { errors[week] = error.localizedDescription }
        }
    }

    private func loadChairs() async {
        guard mine else { return }
        let start = weekStart
        guard let list = try? await API.chairs(start: start, end: SchoolTime.addDays(start, 6)) else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            chairKeys.formUnion(list.map { "\($0.date)|\($0.start)" })
        }
    }

    /// Tippen auf einen Tag: aus der Woche in den Tag; im Tag zurück zur Woche (gleicher Tag) bzw. zum anderen Tag
    private func tapDay(_ day: String) {
        if mode.isSingleDay {
            if day == selected {
                withAnimation(.easeInOut(duration: 0.25)) { mode = mode == .dayGrid ? .weekGrid : .week }
            } else {
                withAnimation(.snappy) { selected = day }
            }
        } else {
            selected = day
            withAnimation(.easeInOut(duration: 0.25)) { mode = mode == .weekGrid ? .dayGrid : .day }
        }
    }

    private func pageChanged(_ new: String) {
        if mode.isSingleDay {
            if new != selected { selected = new }
        } else if new != weekStart {
            selected = SchoolTime.addDays(new, min(SchoolTime.weekdayIndex(selected), 4))
        }
    }

    private func filterChanged(_ new: SubjectFilter) {
        SubjectFilterStore.save(new, filterID)
        // Eigener Plan: Widgets, Mitteilungen und Kalender gleich mit anpassen
        if mine {
            Task { await Refresher.shared.refresh(reason: .login) }
        }
    }

    private func applyDateRequest() {
        guard mine, let date = model.planDateRequest else { return }
        if !mode.isSingleDay { mode = mode.isGrid ? .dayGrid : .day }
        withAnimation(.snappy) { selected = date }
        model.planDateRequest = nil
        pendingLesson = model.planLessonRequest
        model.planLessonRequest = nil
        openPendingLesson()
    }

    /// Details der angefragten Stunde öffnen, sobald ihre Woche geladen ist
    private func openPendingLesson() {
        guard let start = pendingLesson, let day = planDay(selected) else { return }
        pendingLesson = nil
        let lessons = day.lessons
        let hit = lessons.first { $0.start == start && !$0.isCancelled } ?? lessons.first { $0.start == start }
            ?? lessons.first { $0.startMinutes <= SchoolTime.minutes(start) && SchoolTime.minutes(start) < $0.endMinutes }
        if let hit { model.planPath.append(hit) }
    }

    private func addToCalendar(_ lessons: [Lesson]) async {
        do {
            alert = try await CalendarExport.add(CalendarExport.events(from: lessons, ownTeacherPlan: target.type == "TEACHER"))
        } catch {
            alert = error.localizedDescription
        }
    }
}

struct SubjectOption: Identifiable, Hashable {
    var short: String
    var long: String
    /// kommt im geladenen Plan vor
    var inPlan: Bool
    var id: String { short }
    var title: String { long.isEmpty ? short : long }
}

enum FilterKind {
    case subjects, rooms
}

/// Fächer bzw. Räume filtern: alle zeigen, nur bestimmte zeigen (Whitelist) oder bestimmte ausblenden (Blacklist)
struct SubjectFilterSheet: View {
    @Binding var filter: SubjectFilter
    let options: [SubjectOption]
    var kind: FilterKind = .subjects
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var visible: [SubjectOption] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return options }
        return options.filter { $0.short.localizedCaseInsensitiveContains(q) || $0.long.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Filter", selection: $filter.mode.animation(.snappy)) {
                        Text("Alle").tag(SubjectFilter.Mode.off)
                        Text("Nur diese").tag(SubjectFilter.Mode.include)
                        Text("Ausblenden").tag(SubjectFilter.Mode.exclude)
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } footer: {
                    Text(explanation)
                }
                if filter.mode != .off {
                    let inPlan = visible.filter(\.inPlan)
                    let more = visible.filter { !$0.inPlan }
                    if !inPlan.isEmpty {
                        Section(kind == .rooms ? "Räume der Schule" : "In diesem Plan") {
                            ForEach(inPlan) { row($0) }
                        }
                    }
                    if !more.isEmpty {
                        Section {
                            DisclosureGroup("Weitere Fächer der Schule (\(more.count))") {
                                ForEach(more) { row($0) }
                            }
                        }
                    }
                    Section {
                        Button("Auswahl leeren", role: .destructive) {
                            withAnimation { filter.subjects = [] }
                        }
                        .disabled(filter.subjects.isEmpty)
                    }
                }
            }
            .navigationTitle(kind == .rooms ? "Räume filtern" : "Fächer filtern")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: kind == .rooms ? "Raum suchen" : "Fach suchen")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var explanation: String {
        if kind == .rooms {
            switch filter.mode {
            case .off: return "Alle Räume werden gezeigt."
            case .include: return "Nur die ausgewählten Räume werden gezeigt (Whitelist)."
            case .exclude: return "Die ausgewählten Räume werden ausgeblendet (Blacklist), z. B. Karteileichen, die es nicht mehr gibt oder die man nicht nutzen kann. Gilt für „Räume“ und die Raumliste unter „Schule“, nicht für Stundenpläne."
            }
        }
        switch filter.mode {
        case .off: return "Alle Stunden werden gezeigt."
        case .include: return "Nur die ausgewählten Fächer werden gezeigt (Whitelist). Stunden ohne Fach, z. B. Veranstaltungen, bleiben sichtbar. Für deinen eigenen Plan gilt der Filter auch für Widgets, Mitteilungen und den Kalender-Abgleich."
        case .exclude: return "Die ausgewählten Fächer werden ausgeblendet (Blacklist), z. B. Kurse, die du nicht belegst. Für deinen eigenen Plan gilt der Filter auch für Widgets, Mitteilungen und den Kalender-Abgleich."
        }
    }

    private func row(_ option: SubjectOption) -> some View {
        let on = filter.subjects.contains(option.short)
        return Button {
            withAnimation(.snappy) {
                if on {
                    filter.subjects.removeAll { $0 == option.short }
                } else {
                    filter.subjects.append(option.short)
                }
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.title).foregroundStyle(Color.primary)
                    if !option.long.isEmpty && option.long != option.short {
                        Text(option.short).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .contentShape(Rectangle())
        }
        .sensoryFeedback(.selection, trigger: on)
    }
}

struct DatePickerSheet: View {
    @Binding var day: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DatePicker("Datum", selection: Binding(
                get: { SchoolTime.date(day, "12:00") ?? Date() },
                set: { day = SchoolTime.dayString($0) }
            ), displayedComponents: .date)
            .datePickerStyle(.graphical)
            .environment(\.locale, Locale(identifier: "de_DE"))
            .padding()
            .navigationTitle("Datum wählen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Eigener Plan im ersten Tab – mit Kontowechsel und (für Eltern) Kinderauswahl
struct MyPlanView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let target = model.myTarget {
                TimetableView(target: target, mine: model.childKey == nil)
                    .id(target.key)
            } else {
                ContentUnavailableView("Kein eigener Stundenplan", systemImage: "calendar.badge.exclamationmark",
                                       description: Text("Für dein Konto ist kein Plan hinterlegt. In der Suche findest du alle Pläne der Schule."))
                    .navigationTitle("Stundenplan")
            }
        }
        .toolbar {
            if let profile = model.profile, !profile.children.isEmpty {
                ToolbarItem(placement: .principal) {
                    Menu {
                        Picker("Kind", selection: Binding(
                            get: { model.childKey ?? (profile.target == nil ? profile.children.first?.key : nil) ?? "" },
                            set: { model.childKey = $0.isEmpty ? nil : $0 }
                        )) {
                            if profile.target != nil { Text("Mein Plan").tag("") }
                            ForEach(profile.children) { child in
                                Text(child.display).tag(child.key)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(model.myTarget?.title ?? "Stundenplan").font(.headline)
                            Image(systemName: "chevron.down.circle.fill")
                                .symbolRenderingMode(.hierarchical)
                                .font(.subheadline)
                        }
                        .foregroundStyle(Color.primary)
                    }
                }
            }
            if model.accounts.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    // Konto wechseln (mehrere Schulen/Kinder)
                    Menu {
                        ForEach(model.accounts) { account in
                            Button {
                                Task { await model.switchAccount(to: account.id) }
                            } label: {
                                if account.id == model.activeAccountID {
                                    Label("\(account.title) – \(account.subtitle)", systemImage: "checkmark")
                                } else {
                                    Text("\(account.title) – \(account.subtitle)")
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "person.2.circle")
                    }
                    .accessibilityLabel("Konto wechseln")
                }
            }
        }
    }
}

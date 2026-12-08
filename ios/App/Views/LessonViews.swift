import SwiftUI

/// Zeile einer Stunde – angelehnt an die Listenansicht der Kalender-App
struct LessonRow: View {
    let lesson: Lesson
    var unit: String?
    /// Ressource des angezeigten Plans (z. B. die Lehrkraft selbst) – wird nicht noch einmal genannt
    var hiding: String?
    var showDate = false
    /// Letzte Stunde im Raum heute → Stühle hochstellen
    var chairsUp = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(lesson.start)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                Text(lesson.end)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                if let unit, !unit.isEmpty {
                    Text("\(unit). Std.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 52, alignment: .trailing)

            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(lesson.isExam ? Color.purple : lesson.tint)
                .frame(width: lesson.isExam ? 6 : 4)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(lesson.displayTitle)
                        .font(.body.weight(.semibold))
                        .strikethrough(lesson.isCancelled)
                        .foregroundStyle(lesson.isCancelled ? .secondary : .primary)
                        .lineLimit(2)
                    if lesson.isExam {
                        ExamBadge(text: lesson.examLabel, compact: true)
                    } else if let badge = lesson.badge {
                        StatusBadge(text: badge.text, color: badge.color)
                    }
                }
                let detail = lesson.detailLine(hiding: hiding)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .strikethrough(lesson.isCancelled)
                }
                if showDate {
                    Text(SchoolTime.longDate(lesson.date))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !lesson.hint.isEmpty {
                    Text(lesson.hint)
                        .font(.footnote)
                        .foregroundStyle(lesson.isChanged ? Color.orange : Color.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if chairsUp {
                Image(systemName: "chair")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Stühle hochstellen")
            }
            if !lesson.homework.isEmpty || lesson.icons.contains("HOMEWORK") {
                Image(systemName: "book.closed")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Hausaufgabe")
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

struct GapRow: View {
    let start: String
    let end: String

    var body: some View {
        HStack(spacing: 12) {
            Text(start)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
                .frame(width: 52, alignment: .trailing)
            Image(systemName: "cup.and.saucer")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: 4)
            Text("Freistunde bis \(end)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Details einer Stunde – Aufbau wie ein Termin in der Kalender-App
struct LessonDetailView: View {
    let lesson: Lesson
    @Environment(AppModel.self) private var model
    @State private var details: [PeriodDetail] = []
    @State private var loading = false
    @State private var alert: String?
    @State private var roomAfter: [RoomAfter]?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(lesson.displayTitle)
                            .font(.title2.weight(.bold))
                            .strikethrough(lesson.isCancelled)
                        Spacer()
                        if lesson.isExam {
                            ExamBadge(text: lesson.examLabel)
                        } else if let badge = lesson.badge {
                            StatusBadge(text: badge.text, color: badge.color)
                        }
                    }
                    Text(SchoolTime.longDate(lesson.date))
                        .foregroundStyle(.secondary)
                    Text(timeText)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .padding(.vertical, 4)
            }

            Section {
                ForEach(lesson.teachers, id: \.self) { refRow($0, icon: "person") }
                ForEach(lesson.rooms, id: \.self) { refRow($0, icon: "mappin.and.ellipse") }
                ForEach(lesson.classes, id: \.self) { refRow($0, icon: "person.3") }
                ForEach(lesson.subjects, id: \.self) { refRow($0, icon: "book.closed") }
            }

            if !lesson.isCancelled && lesson.rooms.contains(where: { !$0.isRemoved }) {
                Section("Danach im Raum") {
                    if let roomAfter {
                        ForEach(roomAfter, id: \.room) { r in
                            if r.last {
                                Label("\(r.room): heute kein Unterricht mehr – Stühle hochstellen", systemImage: "chair")
                            } else if let n = r.next {
                                Label(nextText(r.room, n), systemImage: "person.3")
                            }
                        }
                    } else {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Wird geprüft …").foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if !hints.isEmpty {
                Section("Hinweise") {
                    ForEach(hints, id: \.self) { hint in
                        Text(hint)
                    }
                }
            }

            let homework = lesson.homework + details.flatMap(\.homework)
            if !homework.isEmpty {
                Section("Hausaufgaben") {
                    ForEach(Array(homework.enumerated()), id: \.offset) { _, hw in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hw.text)
                            if !hw.due.isEmpty {
                                Text("bis \(SchoolTime.longDate(hw.due))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            let topics = details.map(\.topic).filter { !$0.isEmpty }
            if !topics.isEmpty {
                Section("Lehrstoff") {
                    ForEach(topics, id: \.self) { Text($0) }
                }
            }

            if let url = URL(string: lesson.link), !lesson.link.isEmpty {
                Section {
                    Link(destination: url) {
                        Label("Online-Unterricht öffnen", systemImage: "video")
                    }
                }
            }

            if !lesson.isCancelled {
                Section {
                    Button {
                        Task { await addToCalendar() }
                    } label: {
                        Label("Zum Kalender hinzufügen", systemImage: "calendar.badge.plus")
                    }
                }
            }

            if loading {
                Section {
                    HStack {
                        ProgressView()
                        Text("Details werden geladen …").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(lesson.subject.isEmpty ? lesson.displayTitle : lesson.subject)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadDetails() }
        .task {
            guard !lesson.isCancelled, lesson.rooms.contains(where: { !$0.isRemoved }) else { return }
            roomAfter = (try? await API.roomAfter(lesson)) ?? []
        }
        .alert("Kalender", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alert ?? "")
        }
    }

    private var timeText: String {
        var t = "\(lesson.start) – \(lesson.end)"
        if let unit = model.units(for: lesson.start) { t += " · \(unit). Stunde" }
        return t
    }

    private var hints: [String] {
        var out: [String] = []
        let t = lesson.texts
        for (label, value) in [("", t.substitution), ("", t.lesson), ("Info: ", t.info), ("Notiz: ", t.notes),
                               ("Prüfung: ", t.exam), ("Gebucht von ", t.bookedBy)] where !value.isEmpty {
            out.append(label + value)
        }
        if !lesson.moved.isEmpty { out.append("Verlegt: \(lesson.moved)") }
        out.append(contentsOf: details.map(\.info).filter { !$0.isEmpty && !out.contains($0) })
        return out
    }

    @ViewBuilder
    private func refRow(_ ref: Ref, icon: String) -> some View {
        let target = PlanTarget(type: ref.type, key: ref.key, title: ref.short)
        NavigationLink(value: target) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ref.name)
                        .strikethrough(ref.isRemoved)
                        .foregroundStyle(ref.isRemoved ? .secondary : .primary)
                    if !ref.replaced.isEmpty {
                        Text("statt \(ref.replaced)")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else if ref.name != ref.short && !ref.short.isEmpty {
                        Text(ref.short)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: icon)
            }
        }
    }

    private func nextText(_ room: String, _ n: SnapshotLesson) -> String {
        let parts: [String] = [n.classes.prefix(3).joined(separator: ", "), n.title, n.teacherText]
        let what = parts.filter { !$0.isEmpty }.joined(separator: " · ")
        return "\(room): ab \(n.start) \(what)"
    }

    private func loadDetails() async {
        guard !lesson.periodIds.isEmpty, details.isEmpty else { return }
        loading = true
        defer { loading = false }
        details = (try? await API.period(ids: lesson.periodIds)) ?? []
    }

    private func addToCalendar() async {
        do {
            alert = try await CalendarExport.add(CalendarExport.events(from: [lesson]))
        } catch {
            alert = error.localizedDescription
        }
    }
}

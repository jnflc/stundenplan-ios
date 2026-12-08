import WidgetKit
import SwiftUI

// Widgets lesen den Schnappschuss, den die App (Refresher) in den App-Group-Container schreibt.
// Sie fragen selbst nichts bei WebUntis an.

@main
struct StundenplanWidgets: WidgetBundle {
    var body: some Widget {
        NextLessonWidget()
        DayWidget()
    }
}

struct LessonEntry: TimelineEntry {
    let date: Date
    let snapshot: Snapshot?
}

struct LessonProvider: TimelineProvider {
    func placeholder(in context: Context) -> LessonEntry {
        LessonEntry(date: Date(), snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (LessonEntry) -> Void) {
        let snapshot = SnapshotStore.load() ?? (context.isPreview ? .preview : nil)
        completion(LessonEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LessonEntry>) -> Void) {
        let now = Date()
        let snapshot = SnapshotStore.load()
        // Neue Einträge zu jedem Stundenbeginn und -ende, damit „Jetzt/Als Nächstes“ stimmt
        var dates: Set<Date> = [now]
        let horizon = now.addingTimeInterval(36 * 3600)
        for lesson in snapshot?.days.flatMap(\.lessons) ?? [] {
            for d in [lesson.startDate, lesson.endDate].compactMap({ $0 }) where d > now && d < horizon {
                dates.insert(d)
            }
        }
        if let midnight = SchoolTime.calendar.nextDate(after: now, matching: DateComponents(hour: 0, minute: 1), matchingPolicy: .nextTime) {
            dates.insert(midnight)
        }
        let entries = dates.sorted().prefix(80).map { LessonEntry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: Array(entries), policy: .after(now.addingTimeInterval(6 * 3600))))
    }
}

// MARK: - Nächste Stunde

struct NextLessonWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextLesson", provider: LessonProvider()) { entry in
            NextLessonView(entry: entry)
                .containerBackground(for: .widget) { Color(.systemBackground) }
                .widgetURL(URL(string: "stundenplan://plan/me"))
        }
        .configurationDisplayName("Nächste Stunde")
        .description("Aktuelle oder nächste Stunde mit Raum und Lehrkraft.")
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryInline, .accessoryCircular])
    }
}

struct NextLessonView: View {
    let entry: LessonEntry
    @Environment(\.widgetFamily) private var family

    private var current: SnapshotLesson? { entry.snapshot?.current(at: entry.date) }
    private var next: SnapshotLesson? { entry.snapshot?.next(after: entry.date) }
    private var shown: SnapshotLesson? { current ?? next }

    var body: some View {
        switch family {
        case .accessoryInline: inline
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        default: small
        }
    }

    @ViewBuilder private var inline: some View {
        if let l = shown {
            Text("\(l.start) \(l.isExam ? "\(l.examLabel): " : "")\(l.title)\(l.rooms.isEmpty ? "" : " · \(l.roomText)")")
        } else {
            Text("Keine Stunden")
        }
    }

    @ViewBuilder private var circular: some View {
        if let l = shown {
            VStack(spacing: 0) {
                Text(l.title).font(.system(size: 13, weight: .bold)).minimumScaleFactor(0.5).lineLimit(1)
                Text(l.start).font(.system(size: 11)).monospacedDigit()
                if l.isExam { Image(systemName: "pencil.and.list.clipboard").font(.system(size: 9, weight: .bold)) }
                else if l.isChanged { Image(systemName: "exclamationmark").font(.system(size: 9, weight: .bold)) }
            }
            .widgetAccentable()
        } else {
            Image(systemName: "calendar")
        }
    }

    @ViewBuilder private var rectangular: some View {
        if let l = shown {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(current != nil ? "bis \(l.end)" : headerFor(l)).font(.caption2).foregroundStyle(.secondary)
                    if l.isExam { Label(l.examLabel, systemImage: "pencil.and.list.clipboard").font(.caption2.bold()).widgetAccentable() }
                    else if l.isChanged { Text(l.changeLabel).font(.caption2.bold()).widgetAccentable() }
                }
                Text(l.longTitle).font(.headline).lineLimit(1).widgetAccentable()
                HStack(spacing: 3) {
                    Text([l.roomText, l.teacherText].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).lineLimit(1)
                    if l.chairsUp == true { Image(systemName: "chair.fill").font(.caption2) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("Keine Stunden in den nächsten Tagen").font(.caption)
        }
    }

    @ViewBuilder private var small: some View {
        if entry.snapshot == nil {
            EmptyStateView()
        } else if let l = shown {
            VStack(alignment: .leading, spacing: 4) {
                Text(current != nil ? "Jetzt · bis \(l.end)" : headerFor(l))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(current != nil ? Color.accentColor : .secondary)
                    .lineLimit(1)
                if l.isExam {
                    Label(l.examLabel, systemImage: "pencil.and.list.clipboard")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.purple, in: Capsule())
                        .lineLimit(1)
                }
                Text(l.longTitle)
                    .font(.title3.weight(.bold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                if !l.rooms.isEmpty { Label(l.roomText, systemImage: "mappin.and.ellipse").font(.subheadline).lineLimit(1) }
                if l.chairsUp == true { Label("Stühle hoch", systemImage: "chair.fill").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                if !l.teachers.isEmpty { Label(l.teacherText, systemImage: "person").font(.subheadline).lineLimit(1) }
                Spacer(minLength: 0)
                if l.isChanged {
                    Text(l.changeLabel).font(.caption2.bold()).foregroundStyle(.orange)
                } else if current != nil, let n = next, n.date == l.date {
                    Text("danach \(n.start) \(n.title)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "sun.max").font(.title2).foregroundStyle(.orange)
                Text("Keine Stunden in den nächsten Tagen").font(.subheadline)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func headerFor(_ l: SnapshotLesson) -> String {
        let day = SchoolTime.relativeDayName(l.date, from: entry.date)
        return day == "Heute" ? "ab \(l.start)" : "\(SchoolTime.weekdayShort(l.date)) \(l.start)"
    }
}

// MARK: - Tagesplan

struct DayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "DayPlan", provider: LessonProvider()) { entry in
            DayView(entry: entry)
                .containerBackground(for: .widget) { Color(.systemBackground) }
        }
        .configurationDisplayName("Stundenplan heute")
        .description("Alle Stunden des Tages, Änderungen hervorgehoben.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct DayView: View {
    let entry: LessonEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let snapshot = entry.snapshot {
            content(snapshot)
                .widgetURL(URL(string: "stundenplan://plan/me?d=\(snapshot.displayDay(at: entry.date)?.date ?? SchoolTime.dayString(entry.date))"))
        } else {
            EmptyStateView()
        }
    }

    @ViewBuilder
    private func content(_ snapshot: Snapshot) -> some View {
        let day = snapshot.displayDay(at: entry.date)
        let lessons = day?.lessons ?? []
        let limit = family == .systemLarge ? 10 : 4
        // In der mittleren Größe ab der laufenden Stunde zeigen
        let visible: [SnapshotLesson] = {
            guard family != .systemLarge, let first = lessons.firstIndex(where: { ($0.endDate ?? .distantFuture) > entry.date }) else {
                return Array(lessons.prefix(limit))
            }
            return Array(lessons[first...].prefix(limit))
        }()
        VStack(alignment: .leading, spacing: family == .systemLarge ? 6 : 4) {
            HStack {
                Text(day.map { "\(SchoolTime.relativeDayName($0.date, from: entry.date))" } ?? "Stundenplan")
                    .font(.headline)
                Spacer()
                if let holiday = day?.holiday {
                    Text(holiday).font(.caption).foregroundStyle(.green).lineLimit(1)
                } else if let generated = snapshot.generatedDate {
                    Text("Stand \(SchoolTime.timeString(generated))").font(.caption2).foregroundStyle(.secondary)
                }
            }
            if visible.isEmpty {
                Spacer()
                Text(day?.holiday ?? "Keine Stunden").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
            } else {
                ForEach(visible, id: \.self) { lesson in
                    LessonRow(lesson: lesson, unit: snapshot.unitLabel(for: lesson), isNow: isNow(lesson))
                }
                if lessons.count > visible.count && family == .systemLarge {
                    Text("+ \(lessons.count - visible.count) weitere").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func isNow(_ l: SnapshotLesson) -> Bool {
        guard let s = l.startDate, let e = l.endDate else { return false }
        return s <= entry.date && entry.date < e
    }
}

struct LessonRow: View {
    let lesson: SnapshotLesson
    let unit: String?
    let isNow: Bool

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(lesson.isCancelled ? Color.red : (lesson.isExam ? Color.purple : (lesson.isChanged ? Color.orange : (isNow ? Color.accentColor : Color.secondary.opacity(0.35)))))
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 0) {
                Text(lesson.start).font(.caption.monospacedDigit().weight(isNow ? .bold : .regular))
                if let unit, !unit.isEmpty { Text("\(unit).").font(.caption2).foregroundStyle(.secondary) }
            }
            .frame(width: 40, alignment: .leading)
            Text(lesson.title)
                .font(.subheadline.weight(.semibold))
                .strikethrough(lesson.isCancelled)
                .lineLimit(1)
                .frame(minWidth: 36, alignment: .leading)
            Text([lesson.roomText, lesson.teacherText].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption)
                .foregroundStyle(.secondary)
                .strikethrough(lesson.isCancelled)
                .lineLimit(1)
            Spacer(minLength: 0)
            if lesson.chairsUp == true {
                Image(systemName: "chair.fill").font(.caption2).foregroundStyle(.secondary)
                    .accessibilityLabel("Stühle hochstellen")
            }
            if lesson.isExam && !lesson.isCancelled {
                Label(lesson.examLabel, systemImage: "pencil.and.list.clipboard")
                    .labelStyle(.iconOnly)
                    .font(.caption2.bold())
                    .foregroundStyle(.white)
                    .padding(3)
                    .background(Color.purple, in: RoundedRectangle(cornerRadius: 4))
            } else if lesson.isChanged {
                Text(lesson.changeLabel).font(.caption2.bold()).foregroundStyle(lesson.isCancelled ? Color.red : Color.orange).lineLimit(1)
            }
        }
        .frame(height: 22)
        .opacity(lesson.isCancelled ? 0.7 : 1)
    }
}

struct EmptyStateView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "calendar.badge.exclamationmark").font(.title2).foregroundStyle(Color.accentColor)
            Text("App öffnen und anmelden").font(.subheadline.weight(.semibold))
            Text("Danach erscheint hier dein Stundenplan.").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

import SwiftUI

/// Zeitraster wie in der Kalender-App: Stundenlinien links, Stunden als farbige Blöcke.
/// Ein Tag (Tagesansicht) oder mehrere Spalten (Wochenansicht).
struct CalendarGrid: View {
    let dates: [String]
    let days: [String: PlanDay]
    var hiding: String?
    var units: [TimeUnit] = []
    /// Punkte pro Minute
    var scale: CGFloat
    var compact: Bool
    var onSelectDay: ((String) -> Void)?
    /// „date|start“ der Stunden, nach denen der Raum heute frei bleibt (Stühle hochstellen)
    var chairKeys: Set<String> = []
    var menu: (Lesson) -> AnyView = { _ in AnyView(EmptyView()) }

    static let axisWidth: CGFloat = 44
    static let sidePadding: CGFloat = 8

    @Environment(\.dynamicTypeSize) private var typeSize
    /// Zoom wie in der Kalender-App (mit zwei Fingern auf- und zuziehen), je Tag- und Wochenraster gemerkt
    @AppStorage("gridZoomDay") private var zoomDay = 1.0
    @AppStorage("gridZoomWeek") private var zoomWeek = 1.0
    @GestureState private var pinch: CGFloat = 1

    static let zoomRange: ClosedRange<CGFloat> = 0.5...3

    private var zoom: CGFloat {
        let stored = CGFloat(compact ? zoomWeek : zoomDay)
        return min(max(stored * pinch, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
    }

    /// Punkte pro Minute, bei großer Schrift entsprechend mehr Platz
    private var unit: CGFloat {
        let base: CGFloat
        if typeSize.isAccessibilitySize { base = scale * 1.6 }
        else if typeSize >= .xxLarge { base = scale * 1.25 }
        else { base = scale }
        return base * zoom
    }

    private var zoomGesture: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.02)
            .updating($pinch) { value, state, _ in state = value.magnification }
            .onEnded { value in
                let next = min(max(CGFloat(compact ? zoomWeek : zoomDay) * value.magnification, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
                if compact { zoomWeek = Double(next) } else { zoomDay = Double(next) }
            }
    }

    private var range: (start: Int, end: Int) {
        var lo = units.map { SchoolTime.minutes($0.start) }.min() ?? 8 * 60
        var hi = units.map { SchoolTime.minutes($0.end) }.max() ?? 15 * 60
        for d in dates {
            for l in days[d]?.lessons ?? [] {
                lo = min(lo, l.startMinutes)
                hi = max(hi, l.endMinutes)
            }
        }
        // genau von der ersten bis zur letzten Stunde (kein Leerraum bis zur vollen Stunde)
        return (lo, min(24 * 60, max(hi, lo + 30)))
    }

    var body: some View {
        let r = range
        let height = CGFloat(r.end - r.start) * unit
        ScrollViewReader { proxy in
            ScrollView {
                HStack(alignment: .top, spacing: 0) {
                    axis(r)
                        .frame(width: Self.axisWidth, height: height + 16, alignment: .topTrailing)
                    HStack(alignment: .top, spacing: 2) {
                        ForEach(dates, id: \.self) { date in
                            column(date, r)
                                .frame(maxWidth: .infinity)
                                .frame(height: height + 16, alignment: .top)
                        }
                    }
                }
                .padding(.horizontal, Self.sidePadding)
                .padding(.bottom, 24)
                .background(alignment: .topLeading) {
                    hourLines(r)
                        .frame(height: height + 16, alignment: .top)
                        .padding(.leading, Self.sidePadding + Self.axisWidth - 4)
                        .padding(.trailing, Self.sidePadding)
                }
                .overlay(alignment: .topLeading) { nowLine(r) }
                .id("grid")
            }
            .onAppear { scrollToNow(proxy, r) }
            .simultaneousGesture(zoomGesture)
            .accessibilityAction(named: "Vergrößern") { setZoom(zoom * 1.25) }
            .accessibilityAction(named: "Verkleinern") { setZoom(zoom / 1.25) }
        }
    }

    private func setZoom(_ value: CGFloat) {
        let v = Double(min(max(value, Self.zoomRange.lowerBound), Self.zoomRange.upperBound))
        if compact { zoomWeek = v } else { zoomDay = v }
    }

    /// Volle Stunden innerhalb des Bereichs (für Linien und Beschriftung)
    private func fullHours(_ r: (start: Int, end: Int)) -> [Int] {
        Array(stride(from: ((r.start + 59) / 60) * 60, through: r.end, by: 60))
    }

    // MARK: Achse und Linien

    /// Uhrzeiten links: je Stunde eine Zeile fester Höhe, die Beschriftung oben an der Stundenlinie.
    /// Echte Zeilen (statt verschobener Texte), damit auch das Scrollen zu einer Uhrzeit stimmt.
    private func axis(_ r: (start: Int, end: Int)) -> some View {
        // Beginn (z. B. 7:45) und volle Stunden; volle Stunden zu nah am Beginn/Ende entfallen
        let minGap = Int((14 / unit).rounded(.up))
        let hours = fullHours(r).filter { $0 - r.start >= minGap && (r.end - $0 >= minGap || $0 == r.end) }
        let marks = ([r.start] + hours + (hours.last == r.end ? [] : [r.end]))
        return ZStack(alignment: .topTrailing) {
            ForEach(marks, id: \.self) { m in
                hourLabel(m)
                    .offset(y: CGFloat(m - r.start) * unit + 1)
            }
            // Sprungmarken zum Scrollen an jeder vollen Stunde
            ForEach(fullHours(r), id: \.self) { m in
                // padding statt offset: scrollTo richtet sich nach dem Layout-Rahmen
                Color.clear.frame(width: 1, height: 1)
                    .id("h\(m)")
                    .padding(.top, CGFloat(m - r.start) * unit)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityHidden(true)
    }

    private func hourLabel(_ minutes: Int) -> some View {
        Text(DayItem.fmt(minutes))
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.trailing, 6)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func hourLines(_ r: (start: Int, end: Int)) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach([r.start] + fullHours(r).filter { $0 > r.start }, id: \.self) { m in
                Rectangle()
                    .fill(Color(.separator))
                    .frame(height: 0.5)
                    .offset(y: CGFloat(m - r.start) * unit + 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func nowLine(_ r: (start: Int, end: Int)) -> some View {
        TimelineView(.everyMinute) { context in
            let today = SchoolTime.dayString(context.date)
            let m = SchoolTime.minutesNow(context.date)
            if let index = dates.firstIndex(of: today), m >= r.start, m <= r.end {
                GeometryReader { geo in
                    let gridWidth = geo.size.width - 2 * Self.sidePadding - Self.axisWidth
                    let colWidth = (gridWidth - CGFloat(dates.count - 1) * 2) / CGFloat(max(1, dates.count))
                    let x = Self.sidePadding + Self.axisWidth + CGFloat(index) * (colWidth + 2)
                    let y = CGFloat(m - r.start) * unit + 8
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.red).frame(width: colWidth, height: 1.5)
                        Circle().fill(.red).frame(width: 8, height: 8).offset(x: -4)
                    }
                    .offset(x: x, y: y - 0.75)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private func scrollToNow(_ proxy: ScrollViewProxy, _ r: (start: Int, end: Int)) {
        guard dates.contains(where: SchoolTime.isToday) else { return }
        let hour = (SchoolTime.minutesNow() / 60) * 60 - 60
        if hour > r.start, hour < r.end { proxy.scrollTo("h\(hour)", anchor: .top) }
    }

    // MARK: Spalte eines Tages

    @ViewBuilder
    private func column(_ date: String, _ r: (start: Int, end: Int)) -> some View {
        let day = days[date]
        GeometryReader { geo in
            let lessons = (day?.lessons ?? []).sorted { ($0.start, $0.end) < ($1.start, $1.end) }
            let layout = Self.columns(lessons)
            ZStack(alignment: .topLeading) {
                if let holiday = day?.holiday, !holiday.isEmpty {
                    allDay(holiday, color: .green, height: CGFloat(r.end - r.start) * unit)
                } else if day?.status.hasPrefix("NOT_ALLOWED") == true {
                    allDay("Keine Berechtigung", color: .gray, height: CGFloat(r.end - r.start) * unit)
                }
                ForEach(lessons) { lesson in
                    let slot = layout[lesson.id] ?? (index: 0, count: 1)
                    let w = geo.size.width / CGFloat(slot.count)
                    let y = CGFloat(lesson.startMinutes - r.start) * unit + 8
                    let h = max(CGFloat(lesson.endMinutes - lesson.startMinutes) * unit - 2, 18)
                    NavigationLink(value: lesson) {
                        LessonBlock(lesson: lesson, hiding: hiding, compact: compact, height: h,
                                    chairsUp: chairKeys.contains("\(lesson.date)|\(lesson.start)"))
                    }
                    .buttonStyle(.plain)
                    .frame(width: max(w - 2, 10), height: h)
                    .offset(x: CGFloat(slot.index) * w, y: y)
                    .contextMenu { menu(lesson) }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onSelectDay?(date) }
    }

    private func allDay(_ text: String, color: Color, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(color.opacity(0.12))
            .overlay(alignment: .top) {
                Text(text)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    .multilineTextAlignment(.center)
                    .padding(6)
            }
            .frame(height: height)
            .offset(y: 8)
    }

    /// Parallele Stunden nebeneinander (wie überlappende Termine im Kalender)
    static func columns(_ lessons: [Lesson]) -> [String: (index: Int, count: Int)] {
        var result: [String: (index: Int, count: Int)] = [:]
        var group: [Lesson] = []
        var groupEnd = -1
        func flush() {
            var ends: [Int] = []
            var assigned: [(String, Int)] = []
            for l in group {
                if let i = ends.firstIndex(where: { $0 <= l.startMinutes }) {
                    ends[i] = l.endMinutes
                    assigned.append((l.id, i))
                } else {
                    ends.append(l.endMinutes)
                    assigned.append((l.id, ends.count - 1))
                }
            }
            for (id, i) in assigned { result[id] = (index: i, count: ends.count) }
            group = []
        }
        for l in lessons {
            if l.startMinutes >= groupEnd { flush(); groupEnd = l.endMinutes } else { groupEnd = max(groupEnd, l.endMinutes) }
            group.append(l)
        }
        flush()
        return result
    }
}

/// Block einer Stunde im Zeitraster
struct LessonBlock: View {
    let lesson: Lesson
    var hiding: String?
    var compact: Bool
    var height: CGFloat
    var chairsUp = false

    var body: some View {
        let tint = lesson.tint
        HStack(spacing: 0) {
            Rectangle().fill(tint).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    if lesson.isExam {
                        // Kurzform statt Symbol, damit nichts den Raum verdeckt
                        Text(lesson.examShortLabel)
                            .font((compact ? Font.system(size: 9) : Font.caption2).weight(.heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, compact ? 2 : 4)
                            .background(Color.purple, in: RoundedRectangle(cornerRadius: 3))
                            .fixedSize()
                    }
                    Text(compact ? (lesson.subject.isEmpty ? lesson.displayTitle : lesson.subject) : lesson.displayTitle)
                        .font((compact ? Font.caption2 : Font.subheadline).weight(.semibold))
                        .strikethrough(lesson.isCancelled)
                        .lineLimit(1)
                        .minimumScaleFactor(compact ? 0.65 : 0.85)
                        .allowsTightening(true)
                }
                if height > (compact ? 30 : 34) {
                    Text(detail)
                        .font(compact ? .caption2 : .caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(compact ? 3 : 2)
                }
                if !compact, height > 56, !lesson.isExam, let badge = lesson.badge {
                    Text(badge.text)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(badge.color)
                }
            }
            .padding(.horizontal, compact ? 3 : 6)
            .padding(.vertical, 3)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background((lesson.isExam ? Color.purple : tint).opacity(lesson.isCancelled ? 0.08 : (lesson.isExam ? 0.28 : 0.18)))
        .overlay(alignment: .topTrailing) {
            if let badge = lesson.badge, !lesson.isExam, compact || height <= 56 {
                Circle().fill(badge.color).frame(width: 6, height: 6).padding(3)
            }
        }
        .overlay {
            if lesson.isExam {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.purple, lineWidth: 2)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if chairsUp {
                Image(systemName: "chair.fill")
                    .font(.system(size: compact ? 9 : 12))
                    .foregroundStyle(.secondary)
                    .padding(compact ? 2 : 4)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .opacity(lesson.isCancelled ? 0.7 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(lesson.start) bis \(lesson.end), \(lesson.displayTitle), \(lesson.detailLine(hiding: hiding))\(lesson.badge.map { ", \($0.text)" } ?? "")\(chairsUp ? ", Stühle hochstellen" : "")\(lesson.isExam ? ", \(lesson.examLabel)" : "")")
    }

    private var detail: String {
        if compact {
            let rooms = lesson.rooms.filter { !$0.isRemoved && $0.key != hiding }.map(\.short)
            let other = lesson.teachers.filter { !$0.isRemoved && $0.key != hiding }.map(\.short)
            return (rooms + other).joined(separator: " ")
        }
        return "\(lesson.start)–\(lesson.end) · \(lesson.detailLine(hiding: hiding))"
    }
}

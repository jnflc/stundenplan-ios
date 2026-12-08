import SwiftUI

/// Tab „Schule“: Terminwünsche, Links der Schule (z. B. Klassengeld), Favoriten und alle Pläne
/// mit Suche (nach unten ziehen)
struct SchoolView: View {
    @Environment(AppModel.self) private var model

    @State private var links: SchoolLinks?
    @State private var linksError: String?
    @State private var opening: Int?
    @State private var page: WebPage?
    @State private var alert: String?
    @State private var query = ""
    @State private var exams: [Lesson]?
    @State private var messages: [DayMessage] = []
    @State private var messagesDay = SchoolTime.defaultSchoolDay()

    var body: some View {
        List {
            if query.isEmpty {
                messagesSection
                examsSection
                SchoolLinksSection(links: links, loadError: linksError, opening: opening,
                                   open: { link, external in Task { await open(link, external: external) } },
                                   reload: { Task { await loadLinks() } })
                mainSection
            }
            BrowseSections(query: query)
        }
        .navigationTitle("Schule")
        .searchable(text: $query, prompt: "Lehrkräfte, Klassen, Räume, Fächer …")
        .overlay {
            if !query.isEmpty && noHits {
                ContentUnavailableView.search(text: query)
            }
        }
        .task(id: model.activeAccountID) {
            await loadMessages()
            await loadLinks()
            await loadExams()
        }
        .refreshable {
            await loadMessages()
            await loadLinks()
            await loadExams()
            await model.checkWishes()
            await model.loadCatalog(refresh: true)
        }
        .fullScreenCover(item: $page) { page in WebBrowser(url: page.url) }
        .alert("Link", isPresented: alertBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alert ?? "")
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })
    }

    private var noHits: Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return !model.catalog.contains { e in
            (e.type != "ROOM" || model.showsRoom(e.short)) && [e.short, e.long, e.display].contains { $0.lowercased().contains(q) }
        }
    }

    private var mainSection: some View {
        Section {
            NavigationLink(value: WishesRoute()) {
                LabeledContent {
                    Text(model.upcomingWishes.isEmpty ? "" : "\(model.upcomingWishes.count)")
                } label: {
                    Label("Terminwünsche", systemImage: "calendar.badge.clock")
                }
            }
        } footer: {
            if model.wishAlerts > 0 {
                Text("Bei mindestens einem Terminwunsch hat sich der Plan der Lehrkraft geändert.")
                    .foregroundStyle(.orange)
            }
        }
    }

    /// Mitteilungen des Tages (heute bzw. nächster Schultag)
    @ViewBuilder
    private var messagesSection: some View {
        if !messages.isEmpty {
            Section {
                ForEach(messages, id: \.self) { m in
                    VStack(alignment: .leading, spacing: 4) {
                        if !m.subject.isEmpty { Text(m.subject).font(.headline) }
                        if !m.body.isEmpty {
                            Text(linked(m.body))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("Mitteilungen · \(SchoolTime.relativeDayName(messagesDay, from: Date()))")
            }
        }
    }

    /// Webadressen im Text antippbar machen
    private func linked(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return out }
        let ns = text as NSString
        for match in detector.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let url = match.url, let range = Range(match.range, in: text),
                  let lower = AttributedString.Index(range.lowerBound, within: out),
                  let upper = AttributedString.Index(range.upperBound, within: out) else { continue }
            out[lower..<upper].link = url
        }
        return out
    }

    private func loadMessages() async {
        guard model.profile?.anonymous != true else { return }
        let day = SchoolTime.defaultSchoolDay()
        messagesDay = day
        messages = (try? await API.messages(date: day)) ?? messages
    }

    @ViewBuilder
    private var examsSection: some View {
        if let exams, !exams.isEmpty {
            Section {
                ForEach(exams) { l in
                    NavigationLink(value: l) {
                        HStack(spacing: 12) {
                            Image(systemName: "pencil.and.list.clipboard")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(Color.purple.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(l.examLabel) · \(l.displayTitle)").font(.body.weight(.semibold)).lineLimit(1)
                                Text("\(SchoolTime.relativeDayName(l.date, from: Date())), \(l.start)–\(l.end)\(l.rooms.isEmpty ? "" : " · \(l.detailLine())")")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
            } header: {
                Text("Anstehende Arbeiten")
            } footer: {
                Text("Klassen-, Kursarbeiten und Klausuren der nächsten sechs Wochen aus deinem Stundenplan.")
            }
        }
    }

    private func loadExams() async {
        guard model.myTarget != nil else { exams = []; return }
        exams = (try? await API.upcomingExams()) ?? exams ?? []
    }

    private func loadLinks() async {
        guard model.profile?.anonymous != true else {
            links = SchoolLinks(schoolName: "", links: [])
            return
        }
        do {
            links = try await API.links()
            linksError = nil
        } catch {
            if links == nil { linksError = error.localizedDescription }
        }
    }

    private func open(_ link: SchoolLink, external: Bool) async {
        guard opening == nil else { return }
        opening = link.id
        defer { opening = nil }
        do {
            let url = try await API.openLink(link)
            if external {
                await UIApplication.shared.open(url)
            } else {
                page = WebPage(url: url)
            }
        } catch {
            alert = error.localizedDescription
        }
    }
}

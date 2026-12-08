import SwiftUI
import SafariServices

/// Abschnitt „Links der Schule“ (z. B. Klassengeld) im Tab „Schule“
struct SchoolLinksSection: View {
    let links: SchoolLinks?
    let loadError: String?
    let opening: Int?
    var open: (SchoolLink, Bool) -> Void
    var reload: () -> Void

    var body: some View {
        if let links {
            let usable = links.links.filter(\.usable)
            let money = usable.filter { $0.kind == "classMoney" }
            let others = usable.filter { $0.kind != "classMoney" }
            let appOnly = links.links.filter { !$0.usable }
            if !money.isEmpty {
                Section {
                    ForEach(money) { linkButton($0) }
                } footer: {
                    Text("Das Klassengeld der Schule. Du wirst automatisch mit deinem WebUntis-Konto angemeldet.")
                }
            }
            Section {
                if links.links.isEmpty {
                    Text("WebUntis meldet für dein Konto keine Links – auch kein Klassengeld.")
                        .foregroundStyle(.secondary)
                }
                ForEach(others) { linkButton($0) }
                ForEach(appOnly) { link in
                    LinkRow(link: link, busy: false)
                        .foregroundStyle(.secondary)
                        .accessibilityHint("Nur als Android-App verfügbar")
                }
            } header: {
                Text("Links der Schule")
            } footer: {
                if !appOnly.isEmpty {
                    Text("Graue Einträge gibt es nur als eigene Android-App ohne Web-Adresse.")
                } else if links.links.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Die Schule legt in WebUntis fest, welche Links und Anwendungen (z. B. Klassengeld) es gibt. In der Untis-App stehen sie auf der Startseite.")
                        if let info = links.info, !info.isEmpty {
                            Text(info).textSelection(.enabled)
                        }
                    }
                }
            }
        } else if let loadError {
            Section("Links der Schule") {
                Label {
                    Text(loadError)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Button("Erneut versuchen", action: reload)
            }
        } else {
            Section("Links der Schule") {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Wird geladen …").foregroundStyle(.secondary)
                }
            }
        }
    }

    private func linkButton(_ link: SchoolLink) -> some View {
        Button {
            open(link, false)
        } label: {
            LinkRow(link: link, busy: opening == link.id)
        }
        .contextMenu {
            Button {
                open(link, true)
            } label: {
                Label("In Safari öffnen", systemImage: "safari")
            }
        }
        .accessibilityHint("Öffnet die Seite mit deiner WebUntis-Anmeldung")
    }

    /// Klassengeld zuerst, sonst wie von der Schule sortiert
    static func sorted(_ list: [SchoolLink]) -> [SchoolLink] {
        list.filter { $0.kind == "classMoney" } + list.filter { $0.kind != "classMoney" }
    }
}

struct LinkRow: View {
    let link: SchoolLink
    var busy: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                // Color statt .primary: in Schaltflächen wäre .primary die Akzentfarbe (alle Zeilen blau)
                Text(link.name.isEmpty ? "Link" : link.name)
                    .foregroundStyle(Color.primary)
                if let host {
                    Text(host).font(.caption).foregroundStyle(Color.secondary)
                }
            }
            Spacer()
            if busy {
                ProgressView()
            } else if link.usable {
                Image(systemName: "arrow.up.forward.app")
                    .foregroundStyle(Color(uiColor: .tertiaryLabel))
            }
        }
        .contentShape(Rectangle())
    }

    private var host: String? {
        guard link.kind != "classMoney", let h = URL(string: link.url)?.host() else { return link.kind == "classMoney" ? "Klassenkasse" : nil }
        return h
    }

    private var symbol: String {
        switch link.kind {
        case "classMoney": return "eurosign"
        case "app": return "app.badge"
        default:
            let text = "\(link.icon) \(link.name)".lowercased()
            if text.contains("mensa") || text.contains("essen") { return "fork.knife" }
            if text.contains("moodle") || text.contains("lern") { return "graduationcap" }
            if text.contains("mail") { return "envelope" }
            if text.contains("bibliothek") || text.contains("library") { return "books.vertical" }
            return "link"
        }
    }

    private var color: Color {
        switch link.kind {
        case "classMoney": return .green
        case "app": return .gray
        default: return Palette.color(for: link.name)
        }
    }
}

struct WebPage: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// Safari innerhalb der App (wie in Mail oder Nachrichten)
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let config = SFSafariViewController.Configuration()
        config.barCollapsingEnabled = true
        let vc = SFSafariViewController(url: url, configuration: config)
        vc.dismissButtonStyle = .done
        return vc
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

import SwiftUI
import WebKit

/// Browser innerhalb der App für die Links der Schule (z. B. Klassengeld). Aufbau wie Safari auf
/// dem iPhone (kompakte Leiste): die Seite füllt den Bildschirm, unten schwebt eine Leiste mit
/// Zurück, Adressfeld (Domain, Ladefortschritt, Neu laden) und „Mehr“. Auf der ersten Seite wird
/// Zurück zum Schließen-Kreuz. Anders als Safari in anderen Apps bleiben Cookies dauerhaft
/// gespeichert, sodass man auch auf Seiten mit reinen Sitzungs-Cookies angemeldet bleibt.
struct WebBrowser: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var browser = BrowserModel()

    private var current: URL { browser.url ?? url }

    var body: some View {
        WebViewContainer(browser: browser, url: url)
            .ignoresSafeArea()
            // Statusleiste wie in Safari mit Material hinterlegt
            .overlay(alignment: .top) {
                Color.clear.frame(height: 0).background(.ultraThinMaterial)
            }
            .overlay(alignment: .bottom) { bar }
            .sheet(item: $browser.download) { file in
                ShareSheet(items: [file.url]).presentationDetents([.medium, .large])
            }
            .onDisappear { browser.keepCookies() }
    }

    /// Wie in Safari: beim Herunterscrollen schrumpft die Leiste auf die Domain, beim Hochscrollen,
    /// am Seitenende oder per Tippen erscheint sie wieder ganz
    @ViewBuilder
    private var bar: some View {
        if browser.compact {
            Button {
                withAnimation(.spring(duration: 0.3)) { browser.compact = false }
            } label: {
                CompactAddress(url: current, loading: browser.loading, progress: browser.progress)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 2)
            .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
            .accessibilityHint("Zeigt die Steuerleiste")
            .accessibilityIdentifier("browser-compact")
        } else {
            HStack(spacing: 10) {
                leadingButton
                AddressField(url: current, title: browser.title, loading: browser.loading, progress: browser.progress) {
                    if browser.loading { browser.webView.stopLoading() } else { browser.webView.reload() }
                }
                moreMenu
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
            .transition(.scale(scale: 0.9, anchor: .bottom).combined(with: .opacity))
        }
    }

    /// Zurück – oder Schließen, wenn es nichts zum Zurückgehen gibt
    private var leadingButton: some View {
        Button {
            if browser.canGoBack { browser.webView.goBack() } else { dismiss() }
        } label: {
            Image(systemName: browser.canGoBack ? "chevron.backward" : "xmark")
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 48, height: 48)
                .contentShape(Circle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .browserGlass(Circle())
        .accessibilityLabel(browser.canGoBack ? "Zurück" : "Schließen")
        .accessibilityIdentifier("browser-leading")
    }

    private var moreMenu: some View {
        Menu {
            Button { browser.webView.goForward() } label: { Label("Vorwärts", systemImage: "chevron.forward") }
                .disabled(!browser.canGoForward)
            Button { browser.webView.reload() } label: { Label("Neu laden", systemImage: "arrow.clockwise") }
            Divider()
            ShareLink(item: current) { Label("Teilen", systemImage: "square.and.arrow.up") }
            Button { UIPasteboard.general.url = current } label: { Label("Link kopieren", systemImage: "doc.on.doc") }
            Button { openURL(current) } label: { Label("In Safari öffnen", systemImage: "safari") }
            Divider()
            Button { dismiss() } label: { Label("Schließen", systemImage: "xmark") }
                .accessibilityIdentifier("browser-close")
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .browserGlass(Circle())
        .accessibilityLabel("Mehr")
        .accessibilityIdentifier("browser-more")
    }
}

/// Adressfeld wie in Safari: Schloss und Domain, darunter der Ladefortschritt, rechts Neu laden/Stopp
private struct AddressField: View {
    let url: URL
    let title: String
    let loading: Bool
    let progress: Double
    var reload: () -> Void

    var body: some View {
        let host = (url.host() ?? url.absoluteString).replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        let secure = url.scheme?.lowercased() == "https"
        HStack(spacing: 6) {
            Color.clear.frame(width: 30, height: 1)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Image(systemName: secure ? "lock.fill" : "exclamationmark.triangle.fill")
                    .imageScale(.small)
                    .foregroundStyle(secure ? Color.secondary : Color.orange)
                Text(host)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(secure ? "\(host), sichere Verbindung" : "\(host), nicht sichere Verbindung")
            .accessibilityHint(title)
            Spacer(minLength: 0)
            Button(action: reload) {
                Image(systemName: loading ? "xmark" : "arrow.clockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loading ? "Laden stoppen" : "Neu laden")
        }
        .padding(.horizontal, 10)
        .frame(height: 48)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) {
            if loading {
                GeometryReader { geo in
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: max(8, geo.size.width * progress), height: 2.5)
                }
                .frame(height: 2.5)
                .padding(.horizontal, 18)
                .padding(.bottom, 3)
                .animation(.easeOut(duration: 0.2), value: progress)
                .accessibilityHidden(true)
            }
        }
        .browserGlass(Capsule())
    }
}

/// Geschrumpfte Leiste: nur die Domain, klein
private struct CompactAddress: View {
    let url: URL
    let loading: Bool
    let progress: Double

    var body: some View {
        let host = (url.host() ?? url.absoluteString).replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        let secure = url.scheme?.lowercased() == "https"
        HStack(spacing: 3) {
            if !secure {
                Image(systemName: "exclamationmark.triangle.fill").imageScale(.small).foregroundStyle(.orange)
            }
            Text(host).font(.footnote.weight(.medium)).lineLimit(1)
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
        .overlay(alignment: .bottom) {
            if loading {
                GeometryReader { geo in
                    Capsule().fill(Color.accentColor)
                        .frame(width: max(6, geo.size.width * progress), height: 2)
                }
                .frame(height: 2)
                .padding(.horizontal, 10)
                .padding(.bottom, 2)
            }
        }
        .browserGlass(Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(host)
    }
}

private extension View {
    /// Liquid Glass ab iOS 26, davor Material mit Schatten
    @ViewBuilder
    func browserGlass<S: Shape>(_ shape: S) -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(.regular.interactive(), in: shape)
        } else {
            self
                .background(.regularMaterial, in: shape)
                .shadow(color: .black.opacity(0.15), radius: 10, y: 3)
        }
    }
}

struct DownloadedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// Zustand des Browsers (Vor/Zurück, Titel, Ladefortschritt)
@MainActor @Observable
final class BrowserModel: NSObject {
    let webView: WKWebView
    var title = ""
    var url: URL?
    var canGoBack = false
    var canGoForward = false
    var loading = false
    var progress = 0.0
    var download: DownloadedFile?
    /// Leiste geschrumpft (beim Herunterscrollen)
    var compact = false
    @ObservationIgnored private var lastOffset: CGFloat = 0
    @ObservationIgnored private var travel: CGFloat = 0

    @ObservationIgnored private var observers: [NSKeyValueObservation] = []

    override init() {
        let config = WKWebViewConfiguration()
        // dauerhafter Speicher: Cookies und Website-Daten bleiben zwischen den Starts erhalten
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        super.init()
        observers = [
            webView.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] sv, _ in
                Task { @MainActor in self?.scrolled(sv) }
            },
            webView.observe(\.title) { [weak self] v, _ in Task { @MainActor in self?.title = v.title ?? "" } },
            webView.observe(\.url) { [weak self] v, _ in Task { @MainActor in self?.url = v.url } },
            webView.observe(\.canGoBack) { [weak self] v, _ in Task { @MainActor in self?.canGoBack = v.canGoBack } },
            webView.observe(\.canGoForward) { [weak self] v, _ in Task { @MainActor in self?.canGoForward = v.canGoForward } },
            webView.observe(\.isLoading) { [weak self] v, _ in Task { @MainActor in self?.loading = v.isLoading } },
            webView.observe(\.estimatedProgress) { [weak self] v, _ in Task { @MainActor in self?.progress = v.estimatedProgress } },
        ]
    }

    private func scrolled(_ sv: UIScrollView) {
        let y = sv.contentOffset.y + sv.adjustedContentInset.top
        let maxY = sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.top + sv.adjustedContentInset.bottom
        defer { lastOffset = y }
        // nur auf Bewegungen des Nutzers reagieren (nicht auf Neuladen oder Sprünge)
        guard sv.isTracking || sv.isDecelerating else { return }
        // Weg in eine Richtung aufsummieren (einzelne Schritte sind bei langsamem Scrollen sehr klein)
        let delta = y - lastOffset
        if delta != 0 {
            travel = (travel >= 0) == (delta >= 0) ? travel + delta : delta
        }
        var next = compact
        if y <= 10 || y >= maxY - 10 { next = false }
        else if travel > 24 { next = true }
        else if travel < -24 { next = false }
        if next != compact {
            withAnimation(.spring(duration: 0.3)) { compact = next }
        }
    }

    /// Sitzungs-Cookies dauerhaft machen, damit die Anmeldung auch nach dem Schließen bleibt
    func keepCookies() {
        let store = webView.configuration.websiteDataStore.httpCookieStore
        Task { await BrowserData.persistSessionCookies(in: store) }
    }
}

enum BrowserData {
    /// So lange bleiben ursprünglich nur für die Sitzung gedachte Cookies gespeichert
    static let keepDays = 30

    @MainActor
    static func persistSessionCookies(in store: WKHTTPCookieStore) async {
        for cookie in await store.allCookies() where cookie.isSessionOnly {
            var props = cookie.properties ?? [:]
            props[.expires] = Date().addingTimeInterval(TimeInterval(keepDays * 86_400))
            props[.discard] = nil
            props[.maximumAge] = nil
            guard let lasting = HTTPCookie(properties: props) else { continue }
            await store.setCookie(lasting)
        }
    }

    /// Cookies, Speicher und Cache des App-Browsers löschen
    @MainActor
    static func clear() async {
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }
}

/// Die eigentliche Web-Ansicht
private struct WebViewContainer: UIViewRepresentable {
    let browser: BrowserModel
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(browser: browser) }

    func makeUIView(context: Context) -> WKWebView {
        let view = browser.webView
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        // Platz für die schwebende Leiste unten (wie in Safari scrollt die Seite darunter)
        view.scrollView.contentInset.bottom = 62
        view.scrollView.verticalScrollIndicatorInsets.bottom = 62
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        let browser: BrowserModel
        private var targets: [ObjectIdentifier: URL] = [:]

        init(browser: BrowserModel) { self.browser = browser }

        // Links mit target="_blank" im selben Fenster öffnen
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil { webView.load(action.request) }
            return nil
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else { return .allow }
            if ["http", "https", "about", "blob", "data"].contains(scheme) {
                return navigationAction.shouldPerformDownload ? .download : .allow
            }
            // mailto:, tel:, Apps …
            await UIApplication.shared.open(url)
            return .cancel
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            let attachment = (navigationResponse.response as? HTTPURLResponse)?
                .value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true
            return attachment || !navigationResponse.canShowMIMEType ? .download : .allow
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            // neue Seite: Leiste wieder ganz zeigen (wie Safari)
            if browser.compact { withAnimation(.spring(duration: 0.3)) { browser.compact = false } }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            browser.keepCookies()
        }

        // Herunterladen (z. B. PDF-Belege) → Teilen-Menü zum Sichern in „Dateien“
        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }

        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self
        }

        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                      suggestedFilename: String) async -> URL? {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = dir.appendingPathComponent(suggestedFilename.isEmpty ? "Download" : suggestedFilename)
            targets[ObjectIdentifier(download)] = file
            return file
        }

        func downloadDidFinish(_ download: WKDownload) {
            if let file = targets.removeValue(forKey: ObjectIdentifier(download)) {
                browser.download = DownloadedFile(url: file)
            }
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            targets[ObjectIdentifier(download)] = nil
        }
    }
}

/// Teilen-Menü für heruntergeladene Dateien
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

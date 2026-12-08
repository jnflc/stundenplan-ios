import SwiftUI
import AVFoundation

struct LoginView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Weiteres Konto hinzufügen (als Blatt über der App)
    var adding = false

    private enum Field: Hashable { case query, server, school, user, password, otp }

    @State private var query = ""
    @State private var schools: [School] = []
    @State private var searching = false
    @State private var searchError: String?
    @State private var school: School?
    @State private var manualServer = ""
    @State private var manualSchool = ""
    @State private var user = ""
    @State private var password = ""
    @State private var otp = ""
    @State private var needOtp = false
    @State private var busy = false
    @State private var error: String?
    @State private var showScanner = false
    @FocusState private var focus: Field?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "calendar")
                            .font(.system(size: 40, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 80, height: 80)
                            .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        Text("Stundenplan")
                            .font(.largeTitle.weight(.bold))
                        Text("Melde dich mit deinem WebUntis-Konto an – als Schüler, Eltern oder Lehrkraft.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .listRowBackground(Color.clear)

                if let school {
                    accountSections(school)
                } else {
                    schoolSections
                }

                Section {
                    Button {
                        Task { await openScanner() }
                    } label: {
                        Label("Mit QR-Code anmelden", systemImage: "qrcode.viewfinder")
                    }
                    .disabled(busy)
                } footer: {
                    Text("Für Schulen mit Microsoft- oder IServ-Anmeldung: WebUntis im Browser öffnen → Profil → Freigaben → „Zugriff über Untis Mobile“ → Anzeigen, dann den QR-Code scannen.")
                }

                if let error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }
            }
            .toolbar(adding ? .visible : .hidden, for: .navigationBar)
            .toolbar {
                if adding {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Abbrechen") { dismiss() }
                    }
                }
            }
            .navigationTitle(adding ? "Konto hinzufügen" : "")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .task(id: query) { await searchSchools() }
            .fullScreenCover(isPresented: $showScanner) {
                QRScannerSheet { code in
                    showScanner = false
                    if let code {
                        Task { await login(mode: "qr", qr: code) }
                    }
                }
                .ignoresSafeArea()
            }
        }
    }

    // MARK: Schule wählen

    @ViewBuilder
    private var schoolSections: some View {
        Section {
            TextField("Name oder Ort der Schule", text: $query)
                .textContentType(.organizationName)
                .autocorrectionDisabled()
                .focused($focus, equals: .query)
                .submitLabel(.search)
            if searching {
                HStack {
                    ProgressView()
                    Text("Suche …").foregroundStyle(.secondary)
                }
            }
            ForEach(schools) { s in
                Button {
                    school = s
                    error = nil
                    focus = .user
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.displayName).foregroundStyle(Color.primary)
                        if !s.address.isEmpty {
                            Text(s.address).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let searchError {
                Text(searchError).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Schule")
        } footer: {
            if query.count < 3 && schools.isEmpty {
                Text("Mindestens drei Buchstaben eingeben.")
            }
        }

        Section {
            DisclosureGroup("Schule manuell eingeben") {
                TextField("Server, z. B. nessa.webuntis.com", text: $manualServer)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .server)
                TextField("Schulname (Login)", text: $manualSchool)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .school)
                Button("Übernehmen") {
                    school = School(displayName: manualSchool, loginName: manualSchool, address: manualServer, server: manualServer)
                    focus = .user
                }
                .disabled(manualServer.isEmpty || manualSchool.isEmpty)
            }
        }
    }

    // MARK: Konto

    @ViewBuilder
    private func accountSections(_ school: School) -> some View {
        Section("Schule") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(school.displayName)
                    if !school.address.isEmpty {
                        Text(school.address).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Ändern") {
                    self.school = nil
                    needOtp = false
                    otp = ""
                    error = nil
                }
                .buttonStyle(.borderless)
            }
        }

        Section {
            TextField("Benutzername", text: $user)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focus, equals: .user)
                .submitLabel(.next)
                .onSubmit { focus = .password }
            SecureField("Passwort", text: $password)
                .textContentType(.password)
                .focused($focus, equals: .password)
                .submitLabel(.go)
                .onSubmit { Task { await login(mode: "password") } }
            if needOtp {
                TextField("Bestätigungscode", text: $otp)
                    .textContentType(.oneTimeCode)
                    .keyboardType(.numberPad)
                    .focused($focus, equals: .otp)
            }
        } header: {
            Text("Konto")
        } footer: {
            Text("Das Passwort wird nur einmal an WebUntis gesendet, um den App-Schlüssel zu erhalten – wie in der Untis-App. Gespeichert wird nur der Schlüssel, im Schlüsselbund.")
        }

        Section {
            Button {
                Task { await login(mode: "password") }
            } label: {
                HStack {
                    Spacer()
                    if busy {
                        ProgressView()
                    } else {
                        Text("Anmelden").font(.headline)
                    }
                    Spacer()
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(busy || user.isEmpty || password.isEmpty || (needOtp && otp.isEmpty))
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }

        Section {
            Button("Öffentlichen Stundenplan ansehen") {
                Task { await login(mode: "anonymous") }
            }
            .disabled(busy)
        } footer: {
            Text("Ohne Konto – nur wenn die Schule öffentliche Stundenpläne freigegeben hat.")
        }
    }

    // MARK: Aktionen

    private func searchSchools() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 3 else {
            schools = []
            searchError = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(350))
        if Task.isCancelled { return }
        searching = true
        defer { searching = false }
        do {
            let found = try await API.schools(q)
            if Task.isCancelled { return }
            schools = found
            searchError = found.isEmpty ? "Keine Schule gefunden." : nil
        } catch {
            if !Task.isCancelled {
                schools = []
                searchError = error.localizedDescription
            }
        }
    }

    private func login(mode: String, qr: String? = nil) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        var args: [String: Any] = ["mode": mode]
        if let school {
            args["server"] = school.server
            args["school"] = school.loginName
        }
        if mode == "password" {
            args["user"] = user.trimmingCharacters(in: .whitespaces)
            args["password"] = password
            if needOtp { args["otp"] = otp.trimmingCharacters(in: .whitespaces) }
        }
        if let qr { args["qr"] = qr }
        do {
            let result = try await API.login(args)
            await model.didLogin(result)
            if adding { dismiss() }
        } catch let e as AppError where e.kind == "Require2FactorAuthenticationToken" {
            needOtp = true
            focus = .otp
            error = "Bitte den Bestätigungscode aus deiner Authenticator-App eingeben."
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func openScanner() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            showScanner = true
        case .notDetermined:
            if await AVCaptureDevice.requestAccess(for: .video) {
                showScanner = true
            } else {
                error = "Ohne Kamerazugriff kann der QR-Code nicht gelesen werden."
            }
        default:
            error = "Bitte in den iOS-Einstellungen den Kamerazugriff für Stundenplan erlauben."
        }
    }
}

import SwiftUI

/// Passwort des WebUntis-Kontos ändern (wie in der Untis-App: PUT view/v1/profile/password)
struct PasswordView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum Field: Hashable { case current, new, repeated }

    @State private var current = ""
    @State private var new = ""
    @State private var repeated = ""
    @State private var busy = false
    @State private var error: String?
    @State private var done = false
    @FocusState private var focus: Field?

    private var mismatch: Bool { !repeated.isEmpty && new != repeated }
    private var canSave: Bool { !current.isEmpty && !new.isEmpty && new == repeated && new != current && !busy }

    var body: some View {
        Form {
            Section {
                SecureField("Aktuelles Passwort", text: $current)
                    .textContentType(.password)
                    .focused($focus, equals: .current)
                    .submitLabel(.next)
                    .onSubmit { focus = .new }
            }
            Section {
                SecureField("Neues Passwort", text: $new)
                    .textContentType(.newPassword)
                    .focused($focus, equals: .new)
                    .submitLabel(.next)
                    .onSubmit { focus = .repeated }
                SecureField("Wiederholen", text: $repeated)
                    .textContentType(.newPassword)
                    .focused($focus, equals: .repeated)
                    .submitLabel(.done)
                    .onSubmit { if canSave { Task { await save() } } }
            } footer: {
                if mismatch {
                    Text("Die Passwörter stimmen nicht überein.").foregroundStyle(.red)
                } else if !new.isEmpty && new == current {
                    Text("Das neue Passwort muss sich vom alten unterscheiden.").foregroundStyle(.red)
                } else {
                    Text("Welche Passwörter erlaubt sind (Länge, Sonderzeichen), legt die Schule fest. Die App speichert das Passwort nicht – angemeldet bleibst du über den App-Schlüssel.")
                }
            }
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Passwort ändern")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if busy {
                    ProgressView()
                } else {
                    Button("Ändern") { Task { await save() } }
                        .disabled(!canSave)
                }
            }
        }
        .onAppear { focus = .current }
        .alert("Passwort geändert", isPresented: $done) {
            Button("OK") { dismiss() }
        } message: {
            Text("Nutze ab jetzt das neue Passwort, auch auf der WebUntis-Website und in anderen Apps.")
        }
        .sensoryFeedback(.success, trigger: done)
    }

    private func save() async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            let creds = try await API.changePassword(current: current, next: new)
            if var account = model.activeAccount, account.creds.secret != creds.secret {
                account.creds = creds
                AccountStore.update(account)
                model.accounts = AccountStore.all()
            }
            current = ""
            new = ""
            repeated = ""
            done = true
        } catch {
            self.error = error.localizedDescription
        }
    }
}

import SwiftUI
import UIKit

/// Fehlersuche: Bericht der Engine, wie die Lehrkräfte im eigenen Plan ergänzt werden
struct DiagnosticsView: View {
    @State private var report: String?
    @State private var error: String?
    @State private var running = false
    @State private var copied = false
    @State private var date = SchoolTime.defaultSchoolDay()

    var body: some View {
        List {
            Section {
                DatePicker("Woche mit", selection: Binding(
                    get: { SchoolTime.date(date, "12:00") ?? Date() },
                    set: { date = SchoolTime.dayString($0) }
                ), displayedComponents: .date)
                .environment(\.locale, Locale(identifier: "de_DE"))
                Button {
                    Task { await run() }
                } label: {
                    HStack {
                        Label(report == nil ? "Prüfung starten" : "Erneut prüfen", systemImage: "play.circle")
                        if running {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(running)
            } footer: {
                Text("Lädt den eigenen Plan der Woche und die Pläne der Klasse bzw. Jahrgangsstufe neu. Das kann etwas dauern. Der Bericht enthält Kürzel von Lehrkräften, Räumen und Kursen, aber keine Zugangsdaten.")
            }

            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }

            if let report {
                Section("Bericht") {
                    Text(report)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .navigationTitle("Fehlersuche")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let report {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        UIPasteboard.general.string = report
                        copied = true
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .accessibilityLabel("Bericht kopieren")
                    .sensoryFeedback(.success, trigger: copied)
                    ShareLink(item: report) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Bericht teilen")
                }
            }
        }
    }

    private func run() async {
        running = true
        error = nil
        copied = false
        defer { running = false }
        do {
            report = try await API.diagnoseTeachers(date: date)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

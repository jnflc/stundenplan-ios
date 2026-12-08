import Foundation

/// Brücke zwischen App und Stundenplan-Logik (Engine/). Genutzt von der SwiftUI-Oberfläche (API.swift),
/// Hintergrundaktualisierung, Widgets, Siri und Spotlight.
///
/// Befehle laufen auf dem `EngineActor`; das Ergebnis kommt als JSON-Daten im Format der Modelle in Engine/Models.swift.
final class Engine: @unchecked Sendable {
    static let shared = Engine()

    private init() {
        Task { @EngineActor in
            #if DEBUG
            // Oberflächen-Tests: Demo-Server auf diesem Rechner über http
            EngineCore.shared.transport = URLSessionTransport(allowLocalHTTP: true)
            #else
            EngineCore.shared.transport = URLSessionTransport()
            #endif
        }
    }

    /// Führt einen Befehl aus (siehe EngineCore.run) und liefert das Ergebnis als JSON-Daten.
    func call(_ command: String, _ args: [String: Any], timeout: TimeInterval = 90) async throws -> Data {
        let input = JSON.from(any: args)
        do {
            return try await withThrowingTaskGroup(of: Data.self) { group in
                group.addTask { try await Self.run(command, input) }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    throw AppError("Zeitüberschreitung bei \(command)")
                }
                defer { group.cancelAll() }
                guard let result = try await group.next() else { throw AppError("Leere Antwort") }
                return result
            }
        } catch let e as UntisError {
            throw AppError(e.message, kind: e.kind)
        }
    }

    @EngineActor
    private static func run(_ command: String, _ args: JSON) async throws -> Data {
        try await EngineCore.shared.run(command, args)
    }

    func decode<T: Decodable>(_ type: T.Type, _ command: String, _ args: [String: Any]) async throws -> T {
        let data = try await call(command, args)
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Verwirft die zwischengespeicherten Sitzungen (nach Ab-/Anmeldung)
    func reset() {
        Task { @EngineActor in EngineCore.shared.reset() }
    }
}

import Foundation
import XCTest
@testable import StundenplanEngine

let school = "demo-gymnasium"
let transport = URLSessionTransport(allowLocalHTTP: true)

/// Demo-Server (mock/mock-untis.js) als eigener Node-Prozess auf einem freien Port.
/// `options` z. B. "strictSingle,blockSubjects" (siehe createMock in mock-untis.js).
final class MockServer {
    let url: String
    private let process: Process

    init(options: String = "") throws {
        let script = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("mock/mock-untis.js")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["node", script.path]
        var env = ProcessInfo.processInfo.environment
        env["MOCK_PORT"] = "0"
        env["MOCK_QUIET"] = "1"
        env["MOCK_OPTIONS"] = options
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        try p.run()
        process = p
        // erste Zeile: "Mock-WebUntis auf http://127.0.0.1:PORT (…)"
        var buffer = Data()
        let deadline = Date().addingTimeInterval(15)
        while !buffer.contains(0x0A), Date() < deadline {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
        }
        let line = String(decoding: buffer, as: UTF8.self)
        guard let m = line.range(of: "http://127.0.0.1:\\d+", options: .regularExpression) else {
            p.terminate()
            throw XCTSkip("Demo-Server startet nicht (Node installiert?): \(line)")
        }
        url = String(line[m])
    }

    deinit { process.terminate() }

    /// Wahrheit der Demo-Daten: alle Stunden eines Tages (lessonsOn in school-data.js)
    func lessons(_ date: String) async throws -> [JSON] {
        try await get("/__test/lessons?date=\(date)").array
    }

    func stats() async throws -> JSON { try await get("/__test/stats") }

    private func get(_ path: String) async throws -> JSON {
        try JSON.parse(try await transport.send(HTTPRequest(url: url + path)).body)
    }

    /// Erster Schultag dieser bzw. der nächsten Woche (ohne Ferien)
    func schoolDay() async throws -> String {
        var d = Dates.mondayOf(Dates.today())
        for _ in 0..<21 {
            if try await !lessons(d).isEmpty { return d }
            d = Dates.addDays(d, 1)
        }
        return d
    }

    @EngineActor
    func creds(_ user: String) async throws -> JSON {
        let c = try UntisClient(server: url, school: school, user: user, secret: nil, transport: transport)
        let secret = try await c.fetchSharedSecret(user)
        return ["server": .string(c.server), "school": .string(school), "user": .string(user), "secret": .string(secret)]
    }

    @EngineActor
    func service(_ user: String) async throws -> UntisService {
        let c = try UntisClient(server: url, school: school, user: user, secret: nil, transport: transport)
        _ = try await c.fetchSharedSecret(user)
        let s = UntisService(client: c)
        try await s.initialize()
        return s
    }
}

@EngineActor
func makeCore() -> EngineCore {
    let core = EngineCore()
    core.transport = transport
    return core
}

/// Befehl ausführen und in den Typ der Oberfläche dekodieren
@EngineActor
func call<T: Decodable>(_ core: EngineCore, _ command: String, _ args: JSON, as: T.Type = T.self) async throws -> T {
    let data = try await core.run(command, args)
    return try JSONDecoder().decode(T.self, from: data)
}

@EngineActor
func runJSON(_ core: EngineCore, _ command: String, _ args: JSON) async throws -> JSON {
    try JSON.parse(try await core.run(command, args))
}

func with(_ base: JSON, _ extra: [(String, JSON)]) -> JSON {
    var f = base.fields
    for (k, v) in extra {
        if let i = f.firstIndex(where: { $0.0 == k }) { f[i].1 = v } else { f.append((k, v)) }
    }
    return .object(f)
}

/// Fehler erwartet; liefert ihn zur weiteren Prüfung
@discardableResult
func expectError(_ body: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async -> UntisError? {
    do {
        try await body()
        XCTFail("Fehler erwartet", file: file, line: line)
        return nil
    } catch let e as UntisError {
        return e
    } catch {
        return UntisError(String(describing: error), kind: "other")
    }
}

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Client für die mobilen WebUntis-Schnittstellen (dieselben, die auch die offiziellen Apps nutzen).
//
//  1. JSON-RPC "intern"  POST {server}/WebUntis/jsonrpc_intern.do?m=<methode>&school=<schule>&v=<version>
//     Body: { id, jsonrpc: "2.0", method, params: [ { ...request, auth: { user, otp, clientTime } } ] }
//  2. REST "view"        GET  {server}/WebUntis/api/rest/view/v1/...  mit  Authorization: Bearer <JWT>
//     Das JWT kommt aus JSON-RPC "getAuthToken" (Feld token).
//  3. Schulsuche         POST https://schoolsearch.webuntis.com/schoolquery2 (JSON-RPC "searchSchool")

let appVersion = "a6.7.1"
let anonymousUser = "#anonymous#"
let schoolSearchURL = "https://schoolsearch.webuntis.com/schoolquery2"

// MARK: - Netzwerk

struct HTTPRequest {
    var url: String
    var method: String = "GET"
    var headers: [String: String] = [:]
    var body: String?
    var timeout: TimeInterval = 20
}

struct HTTPResponse {
    var status: Int
    var body: String
    var ok: Bool { (200..<300).contains(status) }
}

/// Netzwerkzugang der Engine (in Tests austauschbar)
protocol HTTPTransport: Sendable {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse
}

/// URLSession ohne Cookies und Cache. Nur https – außer `allowLocalHTTP` (Demo-Server auf 127.0.0.1).
final class URLSessionTransport: HTTPTransport, @unchecked Sendable {
    let allowLocalHTTP: Bool
    private let session: URLSession

    init(allowLocalHTTP: Bool = false) {
        self.allowLocalHTTP = allowLocalHTTP
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 60
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        session = URLSession(configuration: config)
    }

    func send(_ r: HTTPRequest) async throws -> HTTPResponse {
        guard let url = URL(string: r.url), let host = url.host, !host.isEmpty else {
            throw UntisError("Ungültige Adresse: \(r.url)", kind: "input")
        }
        let scheme = url.scheme?.lowercased()
        guard scheme == "https" || (allowLocalHTTP && scheme == "http" && host == "127.0.0.1") else {
            throw UntisError("Nur https-Adressen sind erlaubt: \(r.url)", kind: "input")
        }
        var request = URLRequest(url: url, timeoutInterval: r.timeout)
        request.httpMethod = r.method
        for (k, v) in r.headers { request.setValue(v, forHTTPHeaderField: k) }
        if let body = r.body { request.httpBody = Data(body.utf8) }
        do {
            let (data, response) = try await withCheckedThrowingContinuation { (c: CheckedContinuation<(Data, URLResponse), Error>) in
                session.dataTask(with: request) { data, response, error in
                    if let error { c.resume(throwing: error) } else if let response { c.resume(returning: (data ?? Data(), response)) } else {
                        c.resume(throwing: URLError(.badServerResponse))
                    }
                }.resume()
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return HTTPResponse(status: status, body: String(decoding: data, as: UTF8.self))
        } catch let e as URLError where e.code == .timedOut {
            throw UntisError("Zeitüberschreitung bei der Anfrage an WebUntis", kind: "timeout")
        } catch {
            throw UntisError("WebUntis nicht erreichbar: \(error.localizedDescription)", kind: "network")
        }
    }
}

private func readJSON(_ res: HTTPResponse) throws -> JSON {
    if res.body.isEmpty { return .null }
    do {
        return try JSON.parse(res.body)
    } catch {
        throw UntisError("Unerwartete Antwort (HTTP \(res.status)): \(res.body.slice(0, 200))", kind: "http", status: res.status)
    }
}

private func randomID() -> String { UUID().uuidString.lowercased() }

// MARK: - Hilfen

/// Erkennt die JSON-RPC-Fehler anhand von Daten und Meldung.
func classifyRpcError(_ err: JSON) -> String {
    let msg = err["message"].str.lowercased()
    if err["data"]["serverTime"].number != nil { return "InvalidClientTime" }
    let rules: [(String, String)] = [
        ("two.?factor|2fa|2-faktor|zwei.?faktor|token.*required", "Require2FactorAuthenticationToken"),
        ("bad credentials|invalid password|ungültig|invalid user|authentication failed|passwort", "InvalidPassword"),
        ("not authenticated|authentication required|required authentication", "RequiredAuthentication"),
        ("no right|no permission|not allowed|keine berechtigung|access denied|forbidden", "NoRight"),
        ("invalid school|unknown school|schule", "InvalidSchool"),
        ("no public access", "NoPublicAccess"),
    ]
    return rules.first { Pattern($0.0).test(msg) }?.1 ?? "UnspecifiedError"
}

/// "xyz.webuntis.com", "https://xyz.webuntis.com/WebUntis/?school=…" → "https://xyz.webuntis.com"
func normalizeServer(_ server: String?) throws -> String {
    var s = (server ?? "").trimmed
    if s.isEmpty { throw UntisError("Kein Server angegeben", kind: "input") }
    if !Pattern("^https?://", ignoreCase: true).test(s) { s = "https://\(s)" }
    guard let c = URLComponents(string: s), let scheme = c.scheme?.lowercased(), let host = c.host?.lowercased(), !host.isEmpty else {
        throw UntisError("Ungültige Server-Adresse", kind: "input")
    }
    let defaultPort = scheme == "https" ? 443 : 80
    let port = c.port.flatMap { $0 == defaultPort ? nil : $0 }
    return "\(scheme)://\(host)\(port.map { ":\($0)" } ?? "")"
}

/// Daten aus dem QR-Code bzw. dem Link aus WebUntis → Profil → "Freigaben" → "Anzeigen".
/// Format: untis://setschool?url=xyz.webuntis.com&school=meine-schule&user=max&key=ABCDEF…
func parseQrLink(_ link: String?) throws -> (server: String, school: String, user: String, secret: String) {
    let s = (link ?? "").trimmed
    let q = s.contains("?") ? String(s[s.index(after: s.firstIndex(of: "?")!)...]) : s
    let p = parseFormQuery(q)
    func get(_ k: String) -> String? { p.first { $0.0 == k }?.1 }
    guard let server = get("url") ?? get("server"), !server.isEmpty,
          let school = get("school"), !school.isEmpty, let user = get("user"), !user.isEmpty,
          let secret = get("key"), !secret.isEmpty else {
        throw UntisError("Der Link muss url, school, user und key enthalten (untis://setschool?…)", kind: "input")
    }
    return (server, school, user, secret)
}

struct SchoolHit {
    var displayName: String
    var loginName: String
    var address: String
    var server: String
}

func searchSchools(_ term: String, transport: HTTPTransport, url: String = schoolSearchURL) async throws -> [SchoolHit] {
    let body: JSON = ["id": .string(randomID()), "jsonrpc": "2.0", "method": "searchSchool", "params": [["search": .string(term)]]]
    let res = try await transport.send(HTTPRequest(url: url, method: "POST", headers: ["Content-Type": "application/json", "Accept": "application/json"], body: body.serialized))
    let json = try readJSON(res)
    if json["error"].truthy {
        let err = json["error"]
        let tooMany = Pattern("too many", ignoreCase: true).test(err["message"].str) || err["code"].int == -6003
        throw UntisError(tooMany ? "Zu viele Treffer – bitte genauer suchen" : err["message"].str, kind: tooMany ? "too_many" : "untis", code: err["code"].int)
    }
    return json["result"]["schools"].array.map { s in
        SchoolHit(
            displayName: s["displayName"].str,
            loginName: s["loginName"].str,
            address: s["address"].str,
            // Feld useMobileServiceUrlAndroid der Schulsuche: dann mobileServiceUrl statt server nutzen
            server: (s["useMobileServiceUrlAndroid"].truthy && s["mobileServiceUrl"].truthy ? s["mobileServiceUrl"] : s["server"]).str
        )
    }
}

// MARK: - Client

@EngineActor
final class UntisClient {
    let server: String
    let school: String
    let user: String
    var secret: String?
    let transport: HTTPTransport
    /// Abweichung der Uhr des Servers in Millisekunden
    var serverDelta: Double = 0
    var jwt: String?
    var jwtExp: Double = 0
    var restDisabledReason: String?
    /// Server nimmt nur einen Plan je REST-Anfrage an
    var restSingleOnly = false

    init(server: String?, school: String, user: String?, secret: String?, transport: HTTPTransport) throws {
        self.server = try normalizeServer(server)
        self.school = school
        self.user = (user?.isEmpty ?? true) ? anonymousUser : user!
        self.secret = (secret?.isEmpty ?? true) ? nil : secret
        self.transport = transport
    }

    var anonymous: Bool { user == anonymousUser }

    func auth() -> JSON {
        let clientTime = nowMs() + serverDelta
        let otp = secret.map { TOTP.code(secret: $0, timeMs: clientTime) } ?? 0
        return ["user": .string(user), "otp": .number(Double(otp)), "clientTime": .number(clientTime)]
    }

    func rpcURL(_ method: String) -> String {
        "\(server)/WebUntis/jsonrpc_intern.do?\(formQuery([("m", method), ("school", school), ("v", appVersion)]))"
    }

    /// JSON-RPC-Aufruf. `params` ist das Request-Objekt (wird in [ ] verpackt), auth wird ergänzt.
    func rpc(_ method: String, _ params: JSON = [:], auth withAuth: Bool = true, retry: Bool = true) async throws -> JSON {
        var p = params.fields
        if withAuth { p.append(("auth", auth())) }
        let body: JSON = ["id": .string(randomID()), "jsonrpc": "2.0", "method": .string(method), "params": .array([.object(p)])]
        let res = try await transport.send(HTTPRequest(url: rpcURL(method), method: "POST",
                                                       headers: ["Content-Type": "application/json", "Accept": "application/json"], body: body.serialized))
        let json = try readJSON(res)
        if json["error"].truthy {
            let err = json["error"]
            let kind = classifyRpcError(err)
            // Server schickt serverTime → Uhr-Differenz merken und wiederholen
            if kind == "InvalidClientTime", retry, let serverTime = err["data"]["serverTime"].number {
                serverDelta = serverTime - nowMs()
                return try await rpc(method, params, auth: withAuth, retry: false)
            }
            throw UntisError(err["message"].nonEmpty ?? "WebUntis-Fehler", kind: kind, code: err["code"].int, data: err["data"])
        }
        if !res.ok { throw UntisError("HTTP \(res.status)", kind: "http", status: res.status) }
        return json["result"]
    }

    /// getAppSharedSecret({ userName, password, token })
    func fetchSharedSecret(_ password: String, twoFactorToken: String? = nil) async throws -> String {
        var req: [(String, JSON)] = [("userName", .string(user)), ("password", .string(password))]
        if let t = twoFactorToken, !t.isEmpty { req.append(("token", .string(t.filter { !$0.isWhitespace }))) }
        let result = try await rpc("getAppSharedSecret", .object(req), auth: false)
        guard let s = result.string, !s.isEmpty else { throw UntisError("Kein Schlüssel erhalten", kind: "InvalidPassword") }
        secret = s
        return s
    }

    // MARK: JSON-RPC-Methoden

    func getUserData() async throws -> JSON {
        try await rpc("getUserData2017", ["deviceOs": "AND", "deviceOsVersion": "14", "elementId": 0])
    }

    func getTimetable(type: String, id: Int, startDate: String, endDate: String) async throws -> JSON {
        try await rpc("getTimetable2017", [
            "id": .number(Double(id)), "type": .string(type), "startDate": .string(startDate), "endDate": .string(endDate),
            "masterDataTimestamp": 0, "timetableTimestamp": 0, "timetableTimestamps": [],
        ])
    }

    func getAvailableRoomsRpc(_ start: String, _ end: String) async throws -> JSON {
        try await rpc("getAvailableRooms2017", ["startDateTime": .string(start), "endDateTime": .string(end)])
    }

    func getPeriodData(_ ids: [Int]) async throws -> JSON {
        try await rpc("getPeriodData2017", ["ttIds": .array(ids.map { .number(Double($0)) })])
    }

    func getExams(type: String, id: Int, startDate: String, endDate: String) async throws -> JSON {
        try await rpc("getExams2017", ["type": .string(type), "id": .number(Double(id)), "startDate": .string(startDate), "endDate": .string(endDate)])
    }

    func getMessagesOfDay(_ date: String) async throws -> JSON {
        try await rpc("getMessagesOfDay2017", ["date": .string(date)])
    }

    // MARK: REST (Bearer JWT)

    private func jwtExpiry(_ jwt: String) -> Double {
        let parts = jwt.split(separator: ".")
        if parts.count > 1 {
            var b64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
            if let data = Data(base64Encoded: b64), let payload = try? JSON.parse(data), let exp = payload["exp"].number, exp != 0 {
                return exp * 1000
            }
        }
        return nowMs() + 10 * 60 * 1000
    }

    func setJwt(_ token: String) {
        jwt = token
        jwtExp = jwtExpiry(token)
    }

    /// getAuthToken – so holt die App das JWT für die REST-Schnittstelle.
    func getJwt(force: Bool = false) async throws -> String {
        if !force, let jwt, nowMs() < jwtExp - 30_000 { return jwt }
        let result = try await rpc("getAuthToken", [:])
        guard let token = result.string ?? result["token"].string, !token.isEmpty else {
            throw UntisError("Kein REST-Token erhalten", kind: "no_token")
        }
        setJwt(token)
        return token
    }

    func restURL(_ path: String, _ query: [(String, JSON)] = []) -> String {
        var q: [(String, String)] = []
        // Jede REST-Anfrage trägt ?school=<Schule> – daran erkennt der Server die Schule z. B. für deren Links
        if !school.isEmpty, !query.contains(where: { $0.0 == "school" }) { q.append(("school", school)) }
        for (k, v) in query {
            switch v {
            case .null: continue
            case let .string(s) where s.isEmpty: continue
            case let .array(items): items.forEach { q.append((k, $0.str)) } // Liste → wiederholter Parameter
            default: q.append((k, v.str))
            }
        }
        let qs = formQuery(q)
        let p = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return "\(server)/WebUntis/api/rest/\(p)\(qs.isEmpty ? "" : "?\(qs)")"
    }

    func rest(_ path: String, _ query: [(String, JSON)] = [], method: String = "GET", body: JSON? = nil, retry: Bool = true) async throws -> JSON {
        if let reason = restDisabledReason { throw UntisError(reason, kind: "rest_unavailable") }
        let token: String
        do {
            token = try await getJwt()
        } catch {
            if jwt == nil {
                let reason = "REST-Schnittstelle nicht verfügbar: \(errMsg(error))"
                restDisabledReason = reason
                throw UntisError(reason, kind: "rest_unavailable")
            }
            throw error
        }
        var headers = ["Authorization": "Bearer \(token)", "Accept": "application/json", "User-Agent": "android"]
        if body != nil { headers["Content-Type"] = "application/json" }
        let res = try await transport.send(HTTPRequest(url: restURL(path, query), method: method, headers: headers, body: body?.serialized))
        if res.status == 401, retry {
            jwt = nil
            return try await rest(path, query, method: method, body: body, retry: false)
        }
        let data = try readJSON(res)
        if !res.ok {
            let kind = res.status == 403 ? "NoRight" : res.status == 404 ? "not_found" : "http"
            throw UntisError(data["errorMessage"].or(data["message"]).nonEmpty ?? "HTTP \(res.status)", kind: kind, status: res.status, data: data)
        }
        return data
    }

    func timetableEntries(start: String, end: String, resourceType: String, resources: [Int], timetableType: String = "STANDARD") async throws -> JSON {
        try await rest("view/v1/timetable/entries", [
            ("start", .string(start)), ("end", .string(end)), ("resourceType", .string(resourceType)),
            ("resources", .array(resources.map { .number(Double($0)) })), ("timetableType", .string(timetableType)), ("layout", "START_TIME"),
        ])
    }

    func timetableFilter(resourceType: String, start: String, end: String) async throws -> JSON {
        try await rest("view/v1/timetable/filter", [
            ("resourceType", .string(resourceType)), ("timetableType", "STANDARD"), ("start", .string(start)), ("end", .string(end)),
            ("includePublicTimetables", true),
        ])
    }

    func timetableMenu() async throws -> JSON { try await rest("view/v1/timetable/menu") }

    func availableRooms(_ start: String, _ end: String) async throws -> JSON {
        try await rest("view/v2/timetable/availableRooms", [("startDateTime", .string(start)), ("endDateTime", .string(end))])
    }

    func timetableGrid() async throws -> JSON {
        try await rest("view/v1/timetable/grid", [("extendForEdgeBreakSupervisions", false)])
    }

    /// Startseite: integrationsSection = Links/Anwendungen der Schule
    func home() async throws -> JSON { try await rest("view/v2/home") }

    /// Link einer Schul-Anwendung mit Anmeldung: {server}/WebUntis/api/sso/mobile-auth?redirect_uri={url}&jwt={jwt}
    func platformLink(_ url: String) async throws -> String {
        let token = try await getJwt(force: true)
        return "\(server)/WebUntis/api/sso/mobile-auth?\(formQuery([("redirect_uri", url), ("jwt", token)]))"
    }

    /// PUT view/v1/profile/password mit { currentPassword, newPassword }
    func changePassword(current: String, new: String) async throws {
        _ = try await rest("view/v1/profile/password", [], method: "PUT", body: ["currentPassword": .string(current), "newPassword": .string(new)])
    }
}

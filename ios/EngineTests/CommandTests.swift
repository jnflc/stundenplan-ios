import XCTest
@testable import StundenplanEngine

/// Befehle der Oberfläche gegen den Demo-Server. Die Ergebnisse werden in die Typen der App
/// dekodiert – passt eine Form nicht, schlägt der Test fehl.
final class CommandTests: XCTestCase {
    static var mock: MockServer!
    var mock: MockServer { Self.mock }

    override class func setUp() {
        super.setUp()
        mock = try? MockServer()
    }

    override class func tearDown() {
        mock = nil
        super.tearDown()
    }

    override func setUpWithError() throws {
        if Self.mock == nil { throw XCTSkip("Demo-Server nicht verfügbar") }
    }

    @EngineActor
    func testSnapshotOfStudentPlan() async throws {
        let core = makeCore()
        let snap = try await call(core, "snapshot", ["creds": try await mock.creds("schueler"), "days": 7], as: Snapshot.self)
        XCTAssertEqual(snap.version, 1)
        XCTAssertEqual(snap.target.type, "STUDENT")
        XCTAssertEqual(snap.days.count, 7)
        XCTAssertEqual(snap.days.first?.date, Dates.today())
        XCTAssertGreaterThanOrEqual(snap.timeGrid.count, 6)
    }

    @EngineActor
    func testSnapshotAddsTeachersMissingInStudentPlan() async throws {
        let snap = try await call(makeCore(), "snapshot", ["creds": try await mock.creds("appschule"), "days": 7], as: Snapshot.self)
        let lessons = snap.days.flatMap(\.lessons)
        if lessons.isEmpty { return } // z. B. Ferien
        let withTeacher = lessons.filter { !$0.teachers.isEmpty && !($0.teacherNames ?? []).isEmpty }
        XCTAssertGreaterThanOrEqual(Double(withTeacher.count), Double(lessons.count) * 0.9)
        XCTAssertTrue(withTeacher.allSatisfy { ($0.teacherNames ?? []).allSatisfy { $0.contains(" ") } }, "volle Namen")
    }

    @EngineActor
    func testCatalogAndWhereIsWithDerivedTeacherPlans() async throws {
        let core = makeCore()
        let c = try await mock.creds("schueler")
        let cat = try await call(core, "catalog", ["creds": c], as: Catalog.self)
        let teachers = cat.entries.filter { $0.type == "TEACHER" }
        XCTAssertEqual(teachers.count, 12)
        XCTAssertTrue(teachers.allSatisfy { !$0.key.isEmpty && !$0.short.isEmpty })
        let wed = Dates.addDays(Dates.mondayOf(Dates.today()), 2)
        let r = try await runJSON(core, "whereIs", ["creds": c, "query": "Müller", "date": .string(wed), "time": "10:00"])
        XCTAssertEqual(r["found"].bool, true)
        XCTAssertEqual(r["teacher"]["short"].str, "MÜL")
        XCTAssertTrue(["busy", "free", "notyet", "done", "none"].contains(r["status"].str))
        XCTAssertEqual(r["source"].str, "derived")
        XCTAssertTrue(r["sentence"].str.contains("MÜL"))
        let none = try await runJSON(core, "whereIs", ["creds": c, "query": "Gibtsnicht"])
        XCTAssertEqual(none["found"].bool, false)
    }

    @EngineActor
    func testTeacherAccountLoadsTeacherPlanDirectly() async throws {
        let wed = Dates.addDays(Dates.mondayOf(Dates.today()), 2)
        let r = try await runJSON(makeCore(), "whereIs", ["creds": try await mock.creds("lehrer"), "query": "SCH", "date": .string(wed), "time": "09:40"])
        XCTAssertEqual(r["found"].bool, true)
        XCTAssertEqual(r["source"].str, "rest")
        XCTAssertGreaterThan(r["sentence"].str.count, 10)
    }

    @EngineActor
    func testErrorsComeBackAsErrors() async throws {
        let core = makeCore()
        await expectError { _ = try await core.run("snapshot", ["creds": ["server": .string(self.mock.url), "school": .string(school), "user": "lehrer", "secret": "AAAAAAAAAAAAAAAA"]]) }
        let e = await expectError { _ = try await core.run("gibtsnicht", [:]) }
        XCTAssertEqual(e?.kind, "error")
        let s = await expectError { _ = try await core.run("profile", [:]) }
        XCTAssertEqual(s?.kind, "session")
    }

    @EngineActor
    func testLoginProfileAndOwnPlan() async throws {
        let core = makeCore()
        let r = try await call(core, "login", ["mode": "password", "server": .string(mock.url), "school": .string(school), "user": "schueler", "password": "schueler"], as: LoginResult.self)
        XCTAssertEqual(r.profile.target?.type, "STUDENT")
        XCTAssertGreaterThanOrEqual(r.profile.units.count, 6)
        XCTAssertNotNil(r.creds.secret)
        let creds: JSON = ["server": .string(r.creds.server), "school": .string(r.creds.school), "user": JSON(r.creds.user), "secret": JSON(r.creds.secret)]
        let mon = Dates.mondayOf(Dates.today())
        let tt = try await call(core, "myTimetable", ["creds": creds, "start": .string(mon), "end": .string(Dates.addDays(mon, 6))], as: Timetable.self)
        XCTAssertGreaterThan(tt.days.flatMap(\.lessons).count, 10)
        _ = try await call(core, "profile", ["creds": creds, "refresh": true], as: Profile.self)
    }

    @EngineActor
    func testTwoFactorAndWrongPassword() async throws {
        let core = makeCore()
        let base: JSON = ["mode": "password", "server": .string(mock.url), "school": .string(school)]
        let e = await expectError { _ = try await core.run("login", with(base, [("user", "zweifa"), ("password", "zweifa")])) }
        XCTAssertEqual(e?.kind, "Require2FactorAuthenticationToken")
        let ok = try await call(core, "login", with(base, [("user", "zweifa"), ("password", "zweifa"), ("otp", "123456")]), as: LoginResult.self)
        XCTAssertNotNil(ok.creds.secret)
        let wrong = await expectError { _ = try await core.run("login", with(base, [("user", "lehrer"), ("password", "falsch")])) }
        XCTAssertEqual(wrong?.kind, "InvalidPassword")
    }

    @EngineActor
    func testQRLoginTeacherPlanOverviewRoomsDetailsCatalog() async throws {
        let core = makeCore()
        let parent = try await mock.creds("eltern")
        let qr = "untis://setschool?url=\(mock.url.uriComponentEncoded)&school=\(school)&user=eltern&key=\(parent["secret"].str)"
        let r = try await call(core, "login", ["mode": "qr", "qr": .string(qr)], as: LoginResult.self)
        XCTAssertEqual(r.profile.children.count, 1)
        let mon = Dates.mondayOf(Dates.today())
        _ = try await call(core, "myTimetable", ["creds": parent, "start": .string(mon), "end": .string(Dates.addDays(mon, 4)), "childKey": .string(r.profile.children[0].key)], as: Timetable.self)

        let s = try await mock.creds("schueler")
        let cat = try await call(core, "catalog", ["creds": s], as: Catalog.self)
        let mul = try XCTUnwrap(cat.entries.first { $0.type == "TEACHER" && $0.short == "MÜL" })
        let tt = try await call(core, "timetable", ["creds": s, "type": "TEACHER", "key": .string(mul.key), "start": .string(mon), "end": .string(Dates.addDays(mon, 4))], as: Timetable.self)
        XCTAssertEqual(tt.source, "derived")
        XCTAssertFalse(tt.notice.isEmpty)

        let wed = Dates.addDays(mon, 2)
        let ov = try await call(core, "overview", ["creds": s, "type": "TEACHER", "date": .string(wed)], as: Overview.self)
        XCTAssertEqual(ov.items.count, 12)
        XCTAssertTrue(ov.items.allSatisfy { $0.lessons.allSatisfy { $0.date == wed } })

        let fr = try await call(core, "freeRooms", ["creds": s, "start": .string("\(wed)T09:55"), "end": .string("\(wed)T10:40")], as: FreeRooms.self)
        XCTAssertFalse(fr.rooms.isEmpty)

        let ids = Array(tt.days.flatMap(\.lessons).flatMap(\.periodIds).prefix(2))
        struct Details: Decodable { var details: [PeriodDetail] }
        _ = try await call(core, "period", ["creds": s, "ids": .array(ids.map { .number(Double($0)) })], as: Details.self)
        struct Messages: Decodable { var messages: [DayMessage] }
        _ = try await call(core, "messages", ["creds": s, "date": .string(wed)], as: Messages.self)
        _ = try await core.run("logout", [:])
    }

    @EngineActor
    func testSchoolLinksAndSignOnLink() async throws {
        let core = makeCore()
        let s = try await mock.creds("schueler")
        let r = try await call(core, "links", ["creds": s], as: SchoolLinks.self)
        let money = try XCTUnwrap(r.links.first { $0.kind == "classMoney" }, "Klassengeld fehlt")
        // WebUntis liefert teils keine IDs – die App braucht trotzdem eindeutige
        XCTAssertEqual(Set(r.links.map(\.id)).count, r.links.count)
        XCTAssertEqual(r.links.first { $0.type == "APP" }?.usable, false)
        XCTAssertTrue(money.usable, "relative Adresse (wie bei Klassengeld üblich) muss nutzbar sein")
        XCTAssertEqual(r.links.first { $0.name == "Schulhomepage" }?.usable, true)
        struct U: Decodable { var url: String }
        let o = try await call(core, "openLink", ["creds": s, "url": .string(money.url)], as: U.self)
        let comps = try XCTUnwrap(URLComponents(string: o.url))
        XCTAssertEqual(comps.path, "/WebUntis/api/sso/mobile-auth")
        XCTAssertEqual(comps.queryItems?.first { $0.name == "redirect_uri" }?.value, money.url)
        XCTAssertEqual(comps.queryItems?.first { $0.name == "jwt" }?.value?.split(separator: ".").count, 3)
        await expectError { _ = try await core.run("openLink", ["creds": s, "url": "javascript:alert(1)"]) }
        await expectError { _ = try await core.run("openLink", ["creds": s, "url": "//evil.example"]) }
        let anon = await expectError { _ = try await core.run("links", ["creds": ["server": .string(self.mock.url), "school": .string(school), "user": nil, "secret": nil]]) }
        XCTAssertEqual(anon?.kind, "anonymous")
    }

    @EngineActor
    func testChangePassword() async throws {
        let own = try MockServer() // eigener Server: Passwörter ändern sich
        let core = makeCore()
        let s = try await own.creds("lehrer")
        let wrong = await expectError { _ = try await core.run("changePassword", ["creds": s, "current": "falsch", "next": "neues-passwort"]) }
        XCTAssertTrue(wrong?.message.contains("aktuelle Passwort") ?? false, wrong?.message ?? "")
        struct R: Decodable { var ok: Bool; var creds: Creds }
        let r = try await call(core, "changePassword", ["creds": s, "current": "lehrer", "next": "neues-passwort"], as: R.self)
        XCTAssertTrue(r.ok)
        // Altes Passwort geht nicht mehr, neues schon; der App-Schlüssel bleibt gültig
        let login: JSON = ["mode": "password", "server": .string(own.url), "school": .string(school), "user": "lehrer"]
        await expectError { _ = try await core.run("login", with(login, [("password", "lehrer")])) }
        let again = try await call(core, "login", with(login, [("password", "neues-passwort")]), as: LoginResult.self)
        XCTAssertEqual(again.creds.secret, s["secret"].string)
    }

    @EngineActor
    func testSameCourseCodesGetDepartment() async throws {
        let cat = try await call(makeCore(), "catalog", ["creds": try await mock.creds("mss")], as: Catalog.self)
        let ml1 = cat.entries.filter { $0.type == "SUBJECT" && $0.short == "ML1" }
        XCTAssertEqual(ml1.count, 2)
        XCTAssertEqual(ml1.map(\.long).sorted(), ["Mathematik LK · MSS 11", "Mathematik LK · MSS 12"])
        XCTAssertNotEqual(ml1[0].key, ml1[1].key)
        XCTAssertEqual(cat.entries.first { $0.type == "SUBJECT" && $0.short == "D" }?.long, "Deutsch", "eindeutige Fächer ohne Zusatz")
    }

    @EngineActor
    func testTeacherDiagnosisReport() async throws {
        struct R: Decodable { var text: String }
        let r = try await call(makeCore(), "diagnoseTeachers", ["creds": try await mock.creds("mss")], as: R.self)
        XCTAssertNotNil(r.text.range(of: "Eigener Plan: \\d+ Stunden", options: .regularExpression))
        XCTAssertNotNil(r.text.range(of: "Gewählte Klassen: .*10.*· Stufen als zweite Wahl", options: .regularExpression))
        XCTAssertNotNil(r.text.range(of: "Ergebnis: \\d+ von \\d+ ergänzt", options: .regularExpression))
        XCTAssertTrue(r.text.contains("Rohdaten eigener Plan"))
        XCTAssertNil(r.text.range(of: "secret|otp|jwt|eyJ", options: [.regularExpression, .caseInsensitive]), "keine Zugangsdaten im Bericht")
    }

    @EngineActor
    func testChairsLastLessonInRoom() async throws {
        let core = makeCore()
        let c = try await mock.creds("schueler")
        let mon = Dates.mondayOf(Dates.today())
        struct R: Decodable { var lessons: [ChairLesson] }
        let r = try await call(core, "chairs", ["creds": c, "start": .string(mon), "end": .string(Dates.addDays(mon, 4))], as: R.self)
        XCTAssertFalse(r.lessons.isEmpty)
        for l in r.lessons {
            let truth = try await mock.lessons(l.date)
            for room in l.rooms {
                let later = truth.filter { $0["status"].str != "CANCELLED" && $0["room"]["name"].str == room && $0["start"].str >= l.end }
                XCTAssertTrue(later.isEmpty, "\(l.date) \(l.end) \(room): danach noch Unterricht")
            }
        }
        // und umgekehrt: eine eigene Stunde mit Folgeunterricht im Raum liefert „danach: …“
        let tt = try await call(core, "myTimetable", ["creds": c, "start": .string(mon), "end": .string(Dates.addDays(mon, 4))], as: Timetable.self)
        for l in tt.days.flatMap(\.lessons) where l.status != "CANCELLED" && !l.rooms.isEmpty {
            let truth = try await mock.lessons(l.date)
            guard truth.contains(where: { $0["status"].str != "CANCELLED" && $0["room"]["name"].str == l.rooms[0].short && $0["start"].str >= l.end }) else { continue }
            struct A: Decodable { var rooms: [RoomAfter] }
            let a = try await call(core, "roomAfter", ["creds": c, "date": .string(l.date), "rooms": [.string(l.rooms[0].short)], "after": .string(l.end),
                                                      "periodIds": .array(l.periodIds.map { .number(Double($0)) })], as: A.self)
            XCTAssertEqual(a.rooms.first?.last, false)
            break
        }
    }

    @EngineActor
    func testExamsMarkedFromExamList() async throws {
        let core = makeCore()
        let c = try await mock.creds("schueler")
        // Woche mit Unterricht am Mittwoch (Feiertage überspringen)
        var mon = Dates.mondayOf(Dates.today())
        while try await mock.lessons(Dates.addDays(mon, 2)).isEmpty { mon = Dates.addDays(mon, 7) }
        let wed = Dates.addDays(mon, 2)
        let tt = try await call(core, "myTimetable", ["creds": c, "start": .string(mon), "end": .string(Dates.addDays(mon, 4))], as: Timetable.self)
        let exams = tt.days.flatMap(\.lessons).filter { !$0.exam.isEmpty }
        XCTAssertTrue(exams.contains { $0.date == wed && $0.exam == "Klausur" }, exams.map { "\($0.date) \($0.start) \($0.exam)" }.joined(separator: "; "))
        struct U: Decodable { var exams: [Lesson] }
        let up = try await call(core, "upcomingExams", ["creds": c, "days": 28], as: U.self)
        XCTAssertGreaterThanOrEqual(up.exams.count, 2)
        XCTAssertTrue(up.exams.allSatisfy { !$0.exam.isEmpty && $0.date >= Dates.today() })
        let snap = try await call(core, "snapshot", ["creds": c, "days": 14], as: Snapshot.self)
        XCTAssertTrue(snap.days.flatMap(\.lessons).contains { $0.exam == "Klausur" })
    }

    @EngineActor
    func testSchoolSearch() async throws {
        let list = try await call(makeCore(), "schools", ["term": "demo", "url": .string("\(mock.url)/schoolquery2")], as: [School].self)
        XCTAssertEqual(list.first?.loginName, school)
    }
}

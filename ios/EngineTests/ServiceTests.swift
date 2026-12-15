import XCTest
@testable import StundenplanEngine

/// Fachlogik gegen Varianten des Demo-Servers: Oberstufe (MSS), Server, die nur einen Plan je Anfrage
/// annehmen, gesperrte Fachpläne, Drosselung, nur Nachnamen.
final class ServiceTests: XCTestCase {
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

    /// Stunden des eigenen Plans einer Woche müssen dieselben Lehrkräfte haben wie die Wahrheit (Kurs in 10a)
    @EngineActor
    private func assertTeachersMatchTruth(_ tt: TimetableResult, _ server: MockServer, file: StaticString = #filePath, line: UInt = #line) async throws {
        for d in tt.days {
            for truth in try await server.lessons(d.date) where truth["klasse"]["id"].int == 7 && truth["status"].str == "REGULAR" {
                guard let own = d.lessons.first(where: { $0.start == truth["start"].str }) else { continue }
                XCTAssertEqual(own.teachers.map(\.short), [truth["teacher"]["name"].str], "\(d.date) \(truth["start"].str)", file: file, line: line)
            }
        }
    }

    // MARK: Oberstufe (MSS): Kurse hängen an keiner Klasse

    @EngineActor
    func testCourseLessonsAppearInDerivedTeacherPlan() async throws {
        let s = try await mock.service("mss")
        let day = try await mock.schoolDay()
        let dayLessons = try await mock.lessons(day)
        let course = try XCTUnwrap(dayLessons.first { $0["klasse"]["id"].int == 7 && ($0["unit"].int ?? 0) > 0 && $0["status"].str == "REGULAR" })
        let tt = try await s.timetable(.init(type: "TEACHER", id: course["teacher"]["id"].int, start: day, end: day))
        XCTAssertEqual(tt.source, "derived")
        XCTAssertTrue(tt.notice?.contains("Fach") ?? false)
        let hit = tt.days.flatMap(\.lessons).first { $0.start == course["start"].str && $0.subjects.contains { $0.short == course["subject"]["name"].str } }
        XCTAssertNotNil(hit, "Kursstunde fehlt im Lehrerplan")
    }

    @EngineActor
    func testOwnPlanTeachersFromSubjectPlansWithFullNames() async throws {
        let s = try await mock.service("mss")
        let day = try await mock.schoolDay()
        let tt = try await s.timetable(.init(type: "STUDENT", id: 503, start: day, end: Dates.addDays(day, 4), my: true))
        let lessons = tt.days.flatMap(\.lessons).filter { $0.status != "CANCELLED" }
        let named = lessons.filter { $0.teachers.contains { !$0.isRemoved && !$0.long.isEmpty && $0.long != $0.short } }
        XCTAssertGreaterThanOrEqual(Double(named.count), Double(lessons.count) * 0.9, "\(named.count)/\(lessons.count) mit vollem Lehrernamen")
    }

    @EngineActor
    func testSameCourseCodeAtSameTimeGetsRightTeacher() async throws {
        let s = try await mock.service("mss")
        let day = try await mock.schoolDay()
        let truthAll = try await mock.lessons(day)
        let truth = try XCTUnwrap(truthAll.first { $0["klasse"]["id"].int == 7 && $0["subject"]["name"].str == "ML1" })
        let other = try XCTUnwrap(truthAll.first { $0["klasse"]["id"].int == 6 && $0["subject"]["name"].str == "ML1" })
        XCTAssertEqual(truth["start"].str, other["start"].str, "Testdaten: zwei ML1 gleichzeitig")
        if truth["status"].str != "REGULAR" { return }
        let tt = try await s.timetable(.init(type: "STUDENT", id: 503, start: day, end: day, my: true))
        let ml1 = try XCTUnwrap(tt.days.flatMap(\.lessons).first { $0.start == truth["start"].str && $0.subjects.contains { $0.short == "ML1" } })
        XCTAssertEqual(ml1.teachers.map(\.short), [truth["teacher"]["name"].str])
        let cat = try await s.catalog()
        XCTAssertEqual(cat.entries.filter { $0.type == "SUBJECT" && $0.short == "ML1" }.count, 2)
    }

    @EngineActor
    func testThrottledServerGivesNoticeAndRetriesSoon() async throws {
        let server = try MockServer(options: "throttle")
        let s = try await server.service("mss")
        let day = try await server.schoolDay()
        let tt = try await s.timetable(.init(type: "STUDENT", id: 503, start: day, end: day, my: true))
        XCTAssertTrue(tt.retrySoon)
        XCTAssertTrue(tt.notice?.contains("nicht vollständig") ?? false, tt.notice ?? "")
        XCTAssertNotNil(tt.notice?.range(of: "Too many requests|429", options: .regularExpression), tt.notice ?? "")
    }

    @EngineActor
    func testSingleResourceServerStillCompleteAndCorrect() async throws {
        let server = try MockServer(options: "strictSingle")
        let s = try await server.service("mss")
        let day = try await server.schoolDay()
        let tt = try await s.timetable(.init(type: "STUDENT", id: 503, start: day, end: Dates.addDays(day, 4), my: true))
        let missing = tt.days.flatMap(\.lessons).filter { $0.status != "CANCELLED" && $0.teachers.isEmpty }
        XCTAssertEqual(missing.count, 0, missing.map { "\($0.date) \($0.start)" }.joined(separator: ", "))
        XCTAssertFalse(tt.retrySoon)
        XCTAssertFalse(tt.notice?.contains("nicht vollständig") ?? false, tt.notice ?? "")
        // ML1: eigener Kurs (10a), nicht der gleichzeitige ML1 von 9c
        for d in tt.days {
            guard let truth = try await server.lessons(d.date).first(where: { $0["klasse"]["id"].int == 7 && $0["subject"]["name"].str == "ML1" }),
                  truth["status"].str == "REGULAR" else { continue }
            let own = d.lessons.first { $0.start == truth["start"].str && $0.subjects.contains { $0.short == "ML1" } }
            XCTAssertEqual(own?.teachers.map(\.short), [truth["teacher"]["name"].str])
        }
        XCTAssertTrue(s.client.restSingleOnly)
    }

    @EngineActor
    func testWithoutSubjectPlansNoForeignCourseIsTaken() async throws {
        let server = try MockServer(options: "strictSingle,blockSubjects")
        let s = try await server.service("mss")
        let day = try await server.schoolDay()
        let truthAll = try await server.lessons(day)
        let truth = try XCTUnwrap(truthAll.first { $0["klasse"]["id"].int == 7 && $0["subject"]["name"].str == "ML1" })
        let other = try XCTUnwrap(truthAll.first { $0["klasse"]["id"].int == 6 && $0["subject"]["name"].str == "ML1" })
        let tt = try await s.timetable(.init(type: "STUDENT", id: 503, start: day, end: day, my: true))
        let own = try XCTUnwrap(tt.days[0].lessons.first { $0.start == truth["start"].str && $0.subjects.contains { $0.short == "ML1" } })
        let wrong = other["teacher"]["name"].str
        XCTAssertFalse(wrong != truth["teacher"]["name"].str && own.teachers.contains { $0.short == wrong }, "falsche Lehrkraft \(wrong) übernommen")
        // Lehrkräfte aus dem Plan der Jahrgangsstufe
        let week = try await s.timetable(.init(type: "STUDENT", id: 503, start: day, end: Dates.addDays(day, 4), my: true))
        XCTAssertEqual(week.days.flatMap(\.lessons).filter { $0.status != "CANCELLED" && $0.teachers.isEmpty }.count, 0)
        try await assertTeachersMatchTruth(week, server)
    }

    /// Wie an der Schule des Nutzers: keine Klasse bekannt, Fachpläne gesperrt → Lehrkräfte aus dem Stufenplan
    @EngineActor
    func testNoClassKnownSubjectPlansDeniedTeachersFromGradePlan() async throws {
        let server = try MockServer(options: "strictSingle")
        let s = try await server.service("oberstufe")
        XCTAssertEqual(s.me?.klassenIds, [])
        let day = try await server.schoolDay()
        s.trace = []
        let tt = try await s.timetable(.init(type: "STUDENT", id: 503, start: day, end: Dates.addDays(day, 4), my: true))
        let lessons = tt.days.flatMap(\.lessons).filter { $0.status != "CANCELLED" && !$0.subjects.contains { $0.short == "Band" } }
        XCTAssertEqual(lessons.filter { $0.teachers.isEmpty }.count, 0, (s.trace ?? []).joined(separator: "\n"))
        try await assertTeachersMatchTruth(tt, server)
        XCTAssertFalse(tt.retrySoon, "gesperrte Pläne sind kein vorübergehender Fehler")
        XCTAssertFalse(tt.notice?.contains("nicht vollständig") ?? false, tt.notice ?? "")
        // Zweite Woche: gesperrte Fachpläne werden nicht erneut angefragt
        let before = try await server.stats()["subjectDenials"].int ?? 0
        _ = try await s.timetable(.init(type: "STUDENT", id: 503, start: Dates.addDays(day, 7), end: Dates.addDays(day, 11), my: true))
        let after = try await server.stats()["subjectDenials"].int ?? 0
        XCTAssertLessThanOrEqual(after - before, 0, "Fachpläne nicht erneut angefragt")
        XCTAssertLessThanOrEqual(before, 6, "höchstens ein paar Fachplan-Anfragen, nicht \(before)")
    }

    // MARK: Server-Varianten

    @EngineActor
    func testClassesLoadedOneByOneWhenServerReadsOnlyOneId() async throws {
        let server = try MockServer(options: "singleResource")
        let s = try await server.service("schueler")
        let m = Dates.mondayOf(Dates.today())
        let idx = try await s.classIndex(m, Dates.addDays(m, 4))
        XCTAssertEqual(idx.failed.count, 0)
        XCTAssertEqual(idx.classCount, 8) // 7 Klassen + Jahrgangsstufe
        XCTAssertEqual(Set(idx.lessons.flatMap { $0.classes.map(\.short) }).count, 8)
        let cat = try await s.catalog()
        XCTAssertEqual(cat.entries.filter { $0.type == "TEACHER" }.count, 12)
    }

    @EngineActor
    func testTeacherOverviewDirectWithoutMultipleIds() async throws {
        let server = try MockServer(options: "singleResource")
        let s = try await server.service("lehrer")
        let m = Dates.mondayOf(Dates.today())
        let ov = try await s.overview(type: "TEACHER", start: m, end: m)
        XCTAssertEqual(ov.source, "rest")
        XCTAssertEqual(ov.resources.count, 12)
        // Jede Lehrkraft bekommt genau ihre eigenen Stunden
        let truth = try await server.lessons(m)
        for r in ov.resources {
            let expected = truth.filter { $0["teacher"]["name"].str == r.resource.short || $0["orgTeacher"]["name"].str == r.resource.short }.count
            XCTAssertEqual(r.lessons.filter { $0.type == "NORMAL_TEACHING_PERIOD" }.count, expected, r.resource.short)
        }
    }

    /// Schule wie beim Nutzer: Lehrer nicht im Menü/den Stammdaten, aber im Filter
    @EngineActor
    func testTeachersVisibleFromFilterWithoutMenu() async throws {
        let s = try await mock.service("appschule")
        let cat = try await s.catalog()
        let teachers = cat.entries.filter { $0.type == "TEACHER" }
        XCTAssertEqual(teachers.count, 12, "volle Lehrerliste aus dem Filter")
        XCTAssertTrue(teachers.allSatisfy { $0.viewable == true }, "direkt abrufbar")
        XCTAssertFalse(cat.notes.contains { $0.contains("Lehrer") }, "keine Ableitung für Lehrer nötig")
        let m = Dates.mondayOf(Dates.today())
        let tt = try await s.timetable(.init(type: "TEACHER", id: 2, start: m, end: Dates.addDays(m, 4)))
        XCTAssertTrue(["rest", "rpc"].contains(tt.source), "Lehrerplan direkt (war: \(tt.source))")
        XCTAssertTrue(tt.days.contains { !$0.lessons.isEmpty })
        let ov = try await s.overview(type: "TEACHER", start: m, end: m)
        XCTAssertEqual(ov.source, "rest")
        XCTAssertEqual(ov.resources.count, 12)
    }

    @EngineActor
    func testStudentPlanWithoutTeachersFilledFromClassPlan() async throws {
        let s = try await mock.service("appschule")
        let m = Dates.mondayOf(Dates.today())
        let tt = try await s.timetable(.init(type: "STUDENT", id: 501, start: m, end: Dates.addDays(m, 4), my: true))
        XCTAssertEqual(tt.source, "rest")
        let lessons = tt.days.flatMap(\.lessons)
        XCTAssertGreaterThan(lessons.count, 10)
        let withTeacher = lessons.filter { $0.teachers.contains { !$0.isRemoved && !$0.short.isEmpty } }
        XCTAssertGreaterThanOrEqual(Double(withTeacher.count), Double(lessons.count) * 0.9)
        // stimmt mit dem echten Plan der Klasse überein
        let first = lessons[0]
        let truth = try await mock.lessons(first.date).filter { $0["klasse"]["id"].int == 1 && $0["start"].str == first.start }
        XCTAssertTrue(truth.contains { t in first.teachers.contains { $0.short == t["teacher"]["name"].str } })
    }

    @EngineActor
    func testTeachersOnlyAsNumbersGetNames() async throws {
        let s = try await mock.service("appschule")
        _ = try await s.catalog() // Lehrerliste kommt über REST (Filter), der Plan nur über JSON-RPC
        s.client.restDisabledReason = "Test: nur JSON-RPC"
        let m = Dates.mondayOf(Dates.today())
        let tt = try await s.timetable(.init(type: "STUDENT", id: 501, start: m, end: Dates.addDays(m, 4), my: true))
        XCTAssertEqual(tt.source, "rpc")
        let teachers = tt.days.flatMap { $0.lessons.flatMap(\.teachers) }
        XCTAssertFalse(teachers.isEmpty)
        XCTAssertTrue(teachers.allSatisfy { $0.short.range(of: "^#\\d+$", options: .regularExpression) == nil }, teachers.map(\.short).joined(separator: " "))
    }

    /// Viele Schulen liefern in Stundenplänen nur den Nachnamen; aus den Stammdaten kommt der volle Name
    @EngineActor
    func testFullTeacherNamesWhenPlanHasOnlySurnames() async throws {
        let server = try MockServer(options: "surnamesOnly")
        let s = try await server.service("lehrer")
        var mon = Dates.mondayOf(Dates.today())
        while try await server.lessons(mon).isEmpty, try await server.lessons(Dates.addDays(mon, 1)).isEmpty { mon = Dates.addDays(mon, 7) }
        let tt = try await s.timetable(.init(type: "CLASS", id: 1, start: mon, end: Dates.addDays(mon, 4)))
        let teachers = tt.days.flatMap(\.lessons).flatMap(\.teachers).filter { !$0.short.isEmpty && !$0.short.hasPrefix("#") }
        XCTAssertFalse(teachers.isEmpty)
        let mul = teachers.first { $0.short == "MÜL" } ?? teachers[0]
        XCTAssertNotNil(mul.long.range(of: "^\\S+ \\S+$", options: .regularExpression), "voller Name erwartet, war „\(mul.long)“")
        XCTAssertTrue(teachers.allSatisfy { $0.long.contains(" ") }, Set(teachers.map(\.long)).joined(separator: ", "))
    }
}

final class TeacherClassesTests: XCTestCase {
    /// Lehrerplan ohne Klassen (wie an manchen Schulen): Klassen kommen aus den Klassenplänen
    @EngineActor
    func testTeacherPlanGetsClassesFromClassPlans() async throws {
        let server: MockServer
        do { server = try MockServer(options: "teacherPlanWithoutClasses") } catch { throw XCTSkip("Demo-Server nicht verfügbar") }
        let s = try await server.service("lehrer")
        let day = try await server.schoolDay()
        let tt = try await s.timetable(.init(type: "TEACHER", id: 2, start: day, end: Dates.addDays(day, 4)))
        XCTAssertEqual(tt.source, "rest")
        let lessons = tt.days.flatMap(\.lessons).filter { $0.type != "BREAK_SUPERVISION" }
        XCTAssertGreaterThan(lessons.count, 10)
        for l in lessons {
            let truth = try await server.lessons(l.date).filter {
                $0["start"].str == l.start && ($0["teacher"]["id"].int == 2 || $0["orgTeacher"]["id"].int == 2)
            }
            let expected = Set(truth.map { $0["klasse"]["name"].str })
            XCTAssertEqual(Set(l.classes.filter { !$0.isRemoved }.map(\.short)), expected, "\(l.date) \(l.start)")
        }
    }
}

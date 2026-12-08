import XCTest
@testable import StundenplanEngine

/// Bausteine ohne Netzwerk
final class UnitTests: XCTestCase {
    func testTOTPAgainstRFC6238() {
        let key = Array("12345678901234567890".utf8)
        XCTAssertEqual(TOTP.code(key: key, timeMs: 59_000), 287082)
        XCTAssertEqual(TOTP.code(key: key, timeMs: 1_111_111_109_000), 81804)
        XCTAssertEqual(TOTP.code(key: key, timeMs: 1_234_567_890_000), 5924)
        XCTAssertEqual(TOTP.code(key: key, timeMs: 2_000_000_000_000), 279037)
    }

    func testBase32() {
        XCTAssertEqual(TOTP.base32Decode("JBSWY3DPEHPK3PXP"), [0x48, 0x65, 0x6C, 0x6C, 0x6F, 0x21, 0xDE, 0xAD, 0xBE, 0xEF])
        XCTAssertEqual(TOTP.base32Decode("GEZDGNBV"), Array("12345".utf8))
        XCTAssertEqual(TOTP.base32Decode("gezd gnbv"), Array("12345".utf8))
    }

    func testSHA1AndHMAC() {
        func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }
        XCTAssertEqual(hex(TOTP.sha1([])), "da39a3ee5e6b4b0d3255bfef95601890afd80709")
        XCTAssertEqual(hex(TOTP.sha1(Array("abc".utf8))), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(hex(TOTP.sha1(Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))), "84983e441c3bd26ebaae4aa1f95129e5e54670f1")
        XCTAssertEqual(hex(TOTP.sha1(Array(repeating: 0x61, count: 1000))), "291e9a6c66994949b57ba5e650361e98fc36b1ba")
        // RFC 2202
        XCTAssertEqual(hex(TOTP.hmacSHA1(key: Array(repeating: 0x0B, count: 20), message: Array("Hi There".utf8))), "b617318655057264e28bc0b6fb378c8ef146be00")
        XCTAssertEqual(hex(TOTP.hmacSHA1(key: Array("Jefe".utf8), message: Array("what do ya want for nothing?".utf8))), "effcdf6ae5eb2fa2d27416d5f184df9c259a7c79")
        XCTAssertEqual(hex(TOTP.hmacSHA1(key: Array(repeating: 0xAA, count: 80), message: Array("Test Using Larger Than Block-Size Key - Hash Key First".utf8))), "aa4ae5e15272d00e95705637ce8a3b55ed402112")
    }

    func testJSONRoundTrip() throws {
        let text = #"{"a":1,"b":[true,null,"x\"y\nü😀"],"c":{"d":-1.5,"e":1e3}}"#
        let j = try JSON.parse(text)
        XCTAssertEqual(j["a"].int, 1)
        XCTAssertEqual(j["b"][2].string, "x\"y\nü😀")
        XCTAssertEqual(j["c"]["e"].int, 1000)
        XCTAssertEqual(j.keys, ["a", "b", "c"])
        XCTAssertEqual(try JSON.parse(j.serialized), j)
        XCTAssertTrue(j["fehlt"]["auch"].isNull)
        XCTAssertThrowsError(try JSON.parse("{\"a\":"))
    }

    func testDateAndTimeFormats() {
        XCTAssertEqual(splitDateTime("2026-11-02T08:00Z").date, "2026-11-02")
        XCTAssertEqual(splitDateTime("2026-11-02T8:05:00+01:00").time, "08:05")
        XCTAssertEqual(normTime("T07:45"), "07:45")
        XCTAssertEqual(normTime(745), "07:45")
        XCTAssertEqual(Dates.mondayOf("2026-12-10"), "2026-12-07")
        XCTAssertEqual(Dates.mondayOf("2026-12-13"), "2026-12-07")
        XCTAssertEqual(Dates.addDays("2026-12-31", 1), "2027-01-01")
        XCTAssertEqual(Dates.range("2026-02-27", "2026-03-02"), ["2026-02-27", "2026-02-28", "2026-03-01", "2026-03-02"])
    }

    func testURLHelpers() throws {
        XCTAssertEqual(try normalizeServer("Nessa.WebUntis.com:443/WebUntis/?school=x#a"), "https://nessa.webuntis.com")
        XCTAssertEqual(try normalizeServer("http://127.0.0.1:4100/"), "http://127.0.0.1:4100")
        XCTAssertEqual(formQuery([("m", "getUserData2017"), ("school", "gym musterstadt"), ("v", "a6.7.1")]), "m=getUserData2017&school=gym+musterstadt&v=a6.7.1")
        let q = try parseQrLink("untis://setschool?url=xyz.webuntis.com&school=a%20b&user=max+m&key=ABC")
        XCTAssertEqual(q.school, "a b")
        XCTAssertEqual(q.user, "max m")
        XCTAssertThrowsError(try parseQrLink("untis://setschool?url=x"))
        XCTAssertEqual(resKey(nil, "MÜL"), "n:M%C3%9CL")
        XCTAssertEqual(parseKey("n:M%C3%9CL").short, "MÜL")
        XCTAssertEqual(parseKey("i:42").id, 42)
        XCTAssertTrue(isLinkTarget("/WebUntis/klassengeld/app"))
        XCTAssertTrue(isLinkTarget("https://example.org"))
        XCTAssertFalse(isLinkTarget("//evil.example"))
        XCTAssertFalse(isLinkTarget("javascript:alert(1)"))
    }

    func testRestEntryWithSubstitution() {
        let dto: JSON = ["days": [["date": "2026-11-02", "status": "REGULAR", "gridEntries": [[
            "ids": [5], "duration": ["start": "2026-11-02T08:00", "end": "2026-11-02T08:45"], "status": "CHANGED", "type": "NORMAL_TEACHING_PERIOD",
            "position1": [["current": ["type": "SUBJECT", "shortName": "M", "longName": "Mathematik"]]],
            "position2": [["current": ["type": "TEACHER", "shortName": "NEU", "status": "ADDED"], "removed": ["type": "TEACHER", "shortName": "ALT", "status": "REMOVED"]]],
            "position3": [["current": ["type": "ROOM", "shortName": "101"]]],
            "substitutionText": "Vertretung", "texts": [["type": "LESSON_INFO", "text": "Heft mitbringen"]],
        ]]]]]
        let l = fromRestEntries(dto)[0].lessons[0]
        XCTAssertEqual(l.start, "08:00")
        XCTAssertEqual(l.teachers[0].short, "NEU")
        XCTAssertEqual(l.teachers[0].replaced?.short, "ALT")
        XCTAssertEqual(l.subjects[0].long, "Mathematik")
        XCTAssertEqual(l.texts["substitution"], "Vertretung")
        XCTAssertEqual(l.texts["info"], "Heft mitbringen")
        XCTAssertEqual(l.periodIds, [5])
    }

    func testRpcPeriodWithOrgId() {
        let idx = MasterIndex(["teachers": [["id": 1, "name": "ALT", "lastName": "Alt"], ["id": 2, "name": "NEU", "lastName": "Neu"]], "subjects": [["id": 9, "name": "M"]]])
        let l = fromRpcPeriod(["id": 1, "startDateTime": "2026-11-02T08:00Z", "endDateTime": "2026-11-02T08:45Z", "is": ["IRREGULAR"],
                               "elements": [["type": "TEACHER", "id": 2, "orgId": 1], ["type": "SUBJECT", "id": 9, "orgId": 0]], "text": ["substitution": "x"]], idx)
        XCTAssertEqual(l.status, "CHANGED")
        XCTAssertEqual(l.teachers[0].short, "NEU")
        XCTAssertEqual(l.teachers[0].replaced?.short, "ALT")
        XCTAssertEqual(l.subjects[0].short, "M")
    }

    func testTimeGridAndCatalogMerge() {
        let g = timeGridFromMasterData(["timeGrid": ["days": [["day": "MON", "units": [["label": "1", "startTime": "T08:00", "endTime": "T08:45"]]]]]])
        XCTAssertEqual(g[0].units[0].start, "08:00")
        XCTAssertEqual(g[0].units[0].end, "08:45")
        let filter = catalogFromFilter(["teachers": [["teacher": ["id": 3, "shortName": "X", "displayName": "X, Y"]]]])
        let c = mergeCatalog(filter, [CatEntry(type: "TEACHER", id: 3, short: "X", long: "Y X", display: nil, source: "rpc")])
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].viewable, true)
        XCTAssertEqual(c[0].long, "Y X")
    }

    func testCatalogMergesDuplicateRoomsOnly() {
        func e(_ type: String, _ id: Int?, _ short: String, _ long: String, _ source: String, viewable: Bool? = nil) -> CatEntry {
            CatEntry(type: type, id: id, short: short, long: long, display: long.isEmpty ? short : long, viewable: viewable, source: source)
        }
        let md = [e("ROOM", 10, "002", "R 002 Hauptgebäude 70 m²", "master"), e("ROOM", 11, "002", "R 002 Hauptgebäude 70 m²", "master"),
                  e("ROOM", 20, "010", "Neubau", "master"), e("ROOM", 21, "010", "Altbau", "master")]
        let derived = [e("ROOM", nil, "002", "", "derived"), e("ROOM", nil, "004a", "Büro MS", "derived"), e("TEACHER", nil, "MÜL", "Anna Müller", "derived")]
        let filter = [e("ROOM", 30, "004a", "Büro MS", "filter", viewable: true)]
        let all = mergeCatalog(md, derived, filter)
        let rooms = all.filter { $0.type == "ROOM" }
        XCTAssertEqual(rooms.filter { $0.short == "002" }.count, 1)
        XCTAssertEqual(rooms.first { $0.short == "002" }?.aliasIds, [11])
        XCTAssertEqual(rooms.filter { $0.short == "010" }.count, 2, "verschiedene Namen bleiben getrennt")
        let b = rooms.filter { $0.short == "004a" }
        XCTAssertEqual(b.count, 1)
        XCTAssertEqual(b[0].id, 30, "Eintrag mit ID gewinnt")
        XCTAssertEqual(all.filter { $0.type == "TEACHER" }.count, 1)
    }

    func testSameCourseCodeInDifferentGradesStaysSeparate() {
        let list = [11, 12, 13].map { CatEntry(type: "SUBJECT", id: $0, short: "ML1", long: "Mathematik LK", display: "Mathematik LK", viewable: true, source: "rest") }
        let derived = [CatEntry(type: "SUBJECT", id: nil, short: "ML1", long: "", display: "ML1", source: "derived")]
        XCTAssertEqual(mergeCatalog(list, derived).filter { $0.short == "ML1" }.count, 3)
    }

    func testPlainTextFromHTML() {
        XCTAssertEqual(plainText(#"<span style="font-family: Arial;"><font size="3">Gerade Kalenderwoche =&gt; A-Woche =&gt; 8./10. Stunde<br />Ungerade Kalenderwoche =&gt; B-Woche</font></span>"#),
                       "Gerade Kalenderwoche => A-Woche => 8./10. Stunde\nUngerade Kalenderwoche => B-Woche")
        XCTAssertEqual(plainText("a&nbsp;b &amp; c &#252; &#x00e4;"), "a b & c ü ä")
        XCTAssertEqual(plainText("<ul><li>eins</li><li>zwei</li></ul>"), "• eins\n• zwei")
    }

    func testExamBlocksAcrossBreaksAreMerged() {
        func l(_ start: String, _ end: String, _ subj: String, _ teacher: String, _ room: String, exam: Bool = true) -> RawLesson {
            let x = RawLesson(source: "test")
            x.key = subj + start
            x.date = "2026-11-30"
            x.start = start
            x.end = end
            x.subjects = [Res(type: "SUBJECT", id: nil, short: subj, display: subj)]
            x.teachers = [Res(type: "TEACHER", id: nil, short: teacher, display: teacher)]
            x.rooms = [Res(type: "ROOM", id: nil, short: room, display: room)]
            x.periodIds = [start.count]
            x.examLabel = exam ? "Klausur" : nil
            return x
        }
        let merged = mergeExamBlocks([
            l("10:25", "11:10", "PhL1", "DIE", "002"), l("11:25", "13:00", "PhL1", "DIE", "002"), // 15 min Pause → ein Block
            l("07:45", "09:20", "LG5", "FUS", "101"), l("07:45", "09:20", "LL1", "FUS", "101"), l("09:35", "10:20", "LL1", "BON", "101"),
            l("13:35", "14:20", "PhL1", "DIE", "002"), // 35 min Pause → eigener Eintrag
            l("11:25", "12:10", "D", "X", "1", exam: false), // keine Arbeit → bleibt
        ])
        XCTAssertEqual(merged.filter { $0.subjects[0].short == "PhL1" }.map { "\($0.start)-\($0.end)" }, ["10:25-13:00", "13:35-14:20"])
        XCTAssertEqual(merged.filter { $0.subjects[0].short == "LL1" }.map { "\($0.start)-\($0.end) \($0.teachers.map(\.short).joined(separator: ","))" }, ["07:45-10:20 FUS,BON"])
        XCTAssertEqual(merged.filter { $0.subjects[0].short == "LG5" }.count, 1)
        XCTAssertEqual(merged.count, 5)
    }

    func testExamLabelFromText() {
        let l = RawLesson(source: "test")
        l.texts["info"] = "Heute KLAUSUR im Raum 101"
        XCTAssertEqual(examLabel(l), "Klausur")
        l.texts = [:]
        XCTAssertEqual(examLabel(l), "")
        l.type = "EXAM"
        XCTAssertEqual(examLabel(l), "Prüfung")
    }
}

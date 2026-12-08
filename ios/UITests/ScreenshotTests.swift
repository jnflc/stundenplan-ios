import XCTest

/// Oberflächen-Test im Simulator gegen den Demo-Server (mock/). Läuft in der CI und legt
/// Bildschirmfotos ab, damit sich Darstellung und Verhalten ohne eigenes iPhone prüfen lassen.
/// Umgebung (über TEST_RUNNER_…): UITEST_SERVER, SHOT_DIR
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!
    private var shotDir: URL?

    override func setUpWithError() throws {
        continueAfterFailure = true
        let env = ProcessInfo.processInfo.environment
        shotDir = env["SHOT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let shotDir { try? FileManager.default.createDirectory(at: shotDir, withIntermediateDirectories: true) }
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launchEnvironment = [
            "UITEST_SERVER": env["UITEST_SERVER"] ?? "http://127.0.0.1:4100",
            "UITEST_SCHOOL": "demo-gymnasium",
            "UITEST_USER": "schueler",
            "UITEST_PASSWORD": "schueler",
        ]
        // Systemabfragen (Mitteilungen o. Ä.) wegtippen
        addUIInterruptionMonitor(withDescription: "System") { alert in
            for title in ["Nicht erlauben", "Don’t Allow", "Don't Allow", "Erlauben", "Allow", "OK"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
    }

    private func shot(_ name: String) {
        let image = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let shotDir {
            try? image.pngRepresentation.write(to: shotDir.appendingPathComponent("\(name).png"))
        }
    }

    private func dismissSpringboardAlerts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<3 {
            let alert = springboard.alerts.firstMatch
            guard alert.waitForExistence(timeout: 1) else { return }
            for title in ["Nicht erlauben", "Don’t Allow", "Don't Allow", "Erlauben", "Allow", "OK"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                break
            }
        }
    }

    func testSchoolLinksAndBrowser() throws {
        app.launch()
        let schoolTab = app.tabBars.buttons["Schule"].firstMatch
        let anySchool = schoolTab.exists ? schoolTab : app.buttons["Schule"].firstMatch
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        dismissSpringboardAlerts()
        _ = anySchool.waitForExistence(timeout: 30)
        sleep(3)
        dismissSpringboardAlerts()
        shot("01-stundenplan")

        (app.tabBars.buttons["Schule"].exists ? app.tabBars.buttons["Schule"] : app.buttons["Schule"].firstMatch).tap()
        let money = app.buttons.containing(NSPredicate(format: "label CONTAINS 'Klassengeld'")).firstMatch
        // Liste wird faul aufgebaut: bis zum Klassengeld scrollen
        _ = app.staticTexts["Anstehende Arbeiten"].waitForExistence(timeout: 30)
        var tries = 0
        while !(money.exists && money.isHittable) && tries < 8 { app.swipeUp(velocity: .slow); tries += 1 }
        XCTAssertTrue(money.waitForExistence(timeout: 10), "Klassengeld-Link fehlt")
        sleep(1)
        shot("02-schule")

        money.tap()
        shot("03-nach-tippen")
        let leading = app.buttons["browser-leading"].firstMatch
        XCTAssertTrue(leading.waitForExistence(timeout: 20), "Browser öffnet nicht")
        sleep(4)
        shot("04-browser")

        let external = app.webViews.links["Externer Link"].firstMatch
        if external.waitForExistence(timeout: 5) {
            external.tap()
            sleep(4)
            shot("05-browser-extern")
            leading.tap() // zurück zur ersten Seite
            sleep(2)
        }
        // beim Herunterscrollen schrumpft die Leiste (kurzer Zug, nicht bis zum Seitenende)
        do {
            let web = app.webViews.firstMatch
            web.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: web.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
            sleep(1)
            shot("05a-leiste-kompakt")
            let compact = app.buttons["browser-compact"].firstMatch
            if compact.exists { compact.tap(); sleep(1) }
        }
        // Mehr-Menü
        app.buttons["browser-more"].firstMatch.tap()
        sleep(1)
        shot("05b-menue")
        // Menüeintrag „Schließen“ (nicht das Kreuz unten links, das hat dasselbe Etikett)
        let menuClose = app.collectionViews.buttons["Schließen"].firstMatch
        if menuClose.waitForExistence(timeout: 2) {
            menuClose.tap()
        } else {
            leading.tap() // Menü zu
            sleep(1)
            leading.tap() // schließen
        }
        sleep(2)
        shot("06-zurueck")

        // Zweites Öffnen: Anmeldung (Cookie) bleibt; Schließen über das Kreuz
        money.tap()
        _ = leading.waitForExistence(timeout: 20)
        sleep(3)
        shot("07-browser-erneut")
        leading.tap()
        sleep(1)

        // Einstellungen
        (app.tabBars.buttons["Einstellungen"].exists ? app.tabBars.buttons["Einstellungen"] : app.buttons["Einstellungen"].firstMatch).tap()
        sleep(2)
        shot("08-einstellungen")
    }

    /// Kalenderraster: beginnt mit der ersten Stunde (nicht an der vollen Stunde), Zoom mit zwei Fingern
    func testCalendarGridZoom() throws {
        for mode in ["weekGrid", "dayGrid"] {
            app.launchArguments += ["-planMode", mode]
            app.launch()
            dismissSpringboardAlerts()
            sleep(6)
            dismissSpringboardAlerts()
            shot("10-\(mode)")
            let grid = app.scrollViews.firstMatch
            if grid.exists {
                grid.pinch(withScale: 1.8, velocity: 1.5)
                sleep(1)
                shot("11-\(mode)-gezoomt")
                grid.pinch(withScale: 0.4, velocity: -1.5)
                sleep(1)
                shot("12-\(mode)-verkleinert")
            }
            app.terminate()
            app.launchArguments.removeLast(2)
        }
    }
}

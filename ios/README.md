# Stundenplan als iOS-App

Native iOS-App (ab iOS 18). Die Oberfläche ist vollständig in **SwiftUI** gebaut, aus
Standardelementen wie in den Apple-Systemapps:

* **Tab-Leiste** (auf dem iPad Seitenleiste): Stundenplan · Lehrkräfte · Räume · Schule · Einstellungen.
  Suchfelder gibt es in „Lehrkräfte“, „Räume“ und „Schule“ (Liste nach unten ziehen).
* **Stundenplan:** Wochenleiste wie in der Kalender-App (Tag antippen, wischen für die Woche).
  Tage bzw. Wochen wischt man seitlich wie in der Kalender-App, die Wochenleiste blättert mit.
  Tippen auf einen Tag in der Wochenansicht öffnet den Tag; Tippen auf den gezeigten Tag führt zurück zur Woche.
  Ansicht über das Menü (⋯): **Liste** (Tag oder Woche) oder **Kalender** (Tag als Zeitleiste,
  Woche als Raster mit roter Jetzt-Linie). Freistunden, Entfall, Vertretung und Raumänderung sind
  markiert. Details einer Stunde mit Lehrkraft, Raum, Klasse, Hinweisen, Hausaufgaben und Lehrstoff.
* **Klassen-/Kursarbeiten** deutlich markiert: lila Abzeichen und Hintergrund in der Liste, Rahmen und
  Symbol in der Kalenderansicht, Punkt in der Wochenleiste, Hervorhebung in Widgets, „📝 KA: …“
  im Kalender-Abgleich und `.ics`-Export, Liste „Anstehende Arbeiten“ im Tab „Schule“. Erkannt über den
  Stundentyp, die Prüfungsliste von WebUntis und Stichwörter im Stundentext (Klassenarbeit, Kursarbeit,
  Klausur …). Je Stunde eingetragene Arbeiten, die durch Pausen bis 15 Minuten durchgeschrieben werden,
  erscheinen als ein Block; gezeigt wird der Name der Arbeit (z. B. „Klausur“) statt Art + Name.
* **Stühle hochstellen:** Stuhl-Symbol (Liste, Kalenderansicht, Widgets) an der letzten eigenen Stunde in einem Raum, nach der dort heute
  kein Unterricht mehr ist; in den Stundendetails „Danach im Raum“; optional Mitteilung 5 Minuten vor
  Stundenende (Einstellungen → Mitteilungen). Grundlage ist der Raumplan bzw., wenn der für das Konto
  gesperrt ist, die Klassen- und Stufenpläne – Buchungen und Veranstaltungen ohne Klasse fehlen dann.
* **Fächerfilter** (Trichter oben im Plan): nur bestimmte Fächer zeigen (Whitelist) oder bestimmte
  ausblenden (Blacklist), je Plan gespeichert. Schnell auch per langem Druck auf eine Stunde →
  „… ausblenden“. Für den eigenen Plan gilt er auch für Widgets, Mitteilungen und den Kalender.
* **Schule:** ganz oben das **Klassengeld** (falls die Schule es freigeschaltet hat), dann Links der
  Schule, Terminwünsche, Favoriten und alle Pläne (Lehrkräfte, Klassen,
  Räume, Fächer, Schüler) mit Suche. Die Links kommen aus WebUntis (`view/v2/home`, wie die
  Startseite der Untis-App) und öffnen sich im Vollbild-Browser der App, angemeldet wie dort. Der Browser merkt sich Cookies
  (Anmeldungen bis 30 Tage), lädt Dateien wie PDF-Belege ins Teilen-Menü; Website-Daten lassen sich im
  Browser-Menü oder in den Einstellungen löschen.
* **Terminwünsche:** bei einer Lehrkraft (Karte, Freistunden antippen oder im Menü ihres Plans)
  festhalten, wann du mit ihr sprechen möchtest. Gespeichert nur auf dem iPhone. Die App prüft den
  Plan der Lehrkraft regelmäßig und meldet sich, wenn in der Zeit plötzlich Unterricht liegt
  (z. B. eine eingeschobene Vertretung) oder alle ihre Stunden an dem Tag entfallen.
* **Lehrkräfte – „Wer ist wo?“:** alle Lehrkräfte mit Live-Status (im Unterricht bis …, frei bis …),
  Filter, Suche, beliebiger Zeitpunkt. Karte je Lehrkraft mit heutigen Stunden und Freistunden der
  Woche.
* **Räume:** freie Räume für eine Stunde, den ganzen Tag oder einen eigenen Zeitraum. **Raumfilter**
  (Trichter oben): Karteileichen ausblenden (Blacklist) oder nur bestimmte Räume zeigen (Whitelist);
  schnell auch per Wischen nach links → „Ausblenden“. Gilt auch für die Raumliste unter „Schule“.
* **Einstellungen** (eigener Tab): Profil, Passwort ändern, Konten,
  Kalender-Abgleich, Mitteilungen, Face-ID-Sperre, Widgets & Siri, Website-Daten, Abmelden.
  Dieselben Schalter für Kalender-Abgleich, Mitteilungen (inkl. „Stühle hochstellen“), Sperre und
  Ansicht gibt es in gleicher Reihenfolge auch in der iOS-App **Einstellungen → Apps → Stundenplan**
  (dort auch die iOS-Rechte für Kalender, Mitteilungen und Kamera).
* **Mehrere Konten** für mehrere Schulen oder Kinder: in den Einstellungen „Konto hinzufügen“.
  Wechseln per Tippen in der Kontenliste oder über den Konten-Knopf oben im Stundenplan.
* Mit Xcode 26 oder neuer gebaut, daher bekommen alle Standardelemente automatisch das aktuelle
  System-Design. Dazu kommen Dynamic Type, Dunkelmodus, VoiceOver-Beschriftungen, haptisches Feedback,
  Kontextmenüs, Wisch-Aktionen und Pull-to-Refresh.

Systemintegration:

* **Widgets** für Home- und Sperrbildschirm: „Nächste Stunde“ und „Stundenplan heute“.
* **Mitteilungen** bei Entfall, Vertretung und Raumänderung sowie **Hintergrundaktualisierung**.
* **Kalender-Abgleich:** Stunden der nächsten zwei Wochen, bei jeder Aktualisierung angepasst. Ziel
  wählbar (Einstellungen → Kalender → Ziel): eigener Kalender „Stundenplan“ in iCloud, auf dem iPhone
  oder einem anderen Konto – oder ein bestehender Kalender, z. B. von Google. Die App markiert ihre
  Termine und ändert nur diese; andere Termine im Kalender bleiben unberührt. Ausschalten entfernt den
  eigenen Kalender bzw. nur die Termine der App.
  Titel „Fach · Lehrkraft“, Ort = Raum, in den Notizen der volle Name der Lehrkraft (ebenso beim
  Export als `.ics`).
* **Lehrkräfte im Schülerplan:** liefert die Schule den eigenen Plan ohne Lehrkräfte, ergänzt die App sie
  aus dem Plan der eigenen Klasse.
* **App-Icon** in hell, dunkel und getönt (iOS 18), erzeugt mit `tools/app_icon.py`.
* **Siri & Kurzbefehle:** „Nächste Stunde in Stundenplan“, „Wo ist *Lehrkraft* in Stundenplan“,
  „Stundenplan von *Lehrkraft* in Stundenplan“, „Lehrer finden in Stundenplan“.
* **Spotlight:** Lehrkräfte, Klassen, Räume und Fächer erscheinen in der iOS-Suche.
* **Schnellaktionen** am App-Symbol, **QR-Code-Anmeldung** mit der Kamera, Übernahme in den
  **iOS-Kalender** bzw. Teilen als `.ics`.
* **Zugangsdaten im Schlüsselbund.** Das Passwort wird nie gespeichert.

## Aufbau

```
ios/
  project.yml            XcodeGen-Projekt (Stundenplan.xcodeproj wird daraus erzeugt)
  App/
    StundenplanApp.swift App-Einstieg, Schnellaktionen, Mitteilungen
    AppModel.swift       Zustand: Anmeldung, Profil, Katalog, Favoriten, Navigation, Sperre
    API.swift            Aufrufe der Engine für die Oberfläche
    Engine.swift         Brücke zur Engine (Befehle, Zeitlimit, Fehler)
    Views/               SwiftUI: Login, Stundenplan, Lehrkräfte, Räume, Schule, Einstellungen
    Refresher.swift      Hintergrundaktualisierung, Schnappschuss für Widgets
    Accounts.swift       mehrere Konten im Schlüsselbund
    CalendarSync.swift   Abgleich mit dem iOS-Kalender
    Wishes.swift         Terminwünsche und ihre Prüfung
    SystemSettings.swift Abgleich mit der iOS-App Einstellungen (Settings.bundle)
    Notifier.swift, Spotlight.swift, Intents.swift, CalendarExport.swift, QRScanner.swift
  Engine/                Logik in Swift, ohne UIKit/SwiftUI
    Commands.swift       Befehle der App (login, snapshot, timetable, whereIs, …)
    Service.swift        Stundenpläne, Katalog, Ableitung von Lehrerplänen, Zwischenspeicher
    Client.swift         WebUntis JSON-RPC und REST, Netzwerk über URLSession
    Normalize.swift      Umwandlung der WebUntis-Antworten
    Models.swift         Datenmodelle für die Oberfläche
    TOTP.swift, JSON.swift, Util.swift
  EngineTests/           Tests der Engine gegen den Demo-Server (../mock)
  Package.swift          Engine + Tests als Swift-Paket (swift test, auch unter Linux)
  Widget/                WidgetKit-Erweiterung
  Shared/                von App und Widget genutzt
```

Die Logik (Anmeldung, JSON-RPC/REST, Ableitung von Lehrerplänen) steckt in `Engine/` und wird in
die App einkompiliert. Dieselben Dateien bilden das Swift-Paket in `Package.swift`; `swift test`
prüft damit jeden Befehl gegen den Demo-Server und dekodiert die Ergebnisse in die Modelle der App.

## Bauen

Es ist kein Mac nötig. Bei jedem Push nach `main`, der `ios/` oder `mock/` betrifft, testet GitHub
Actions (`.github/workflows/ios.yml`) die Engine unter Linux und baut die App ohne Signatur. Das Ergebnis landet

* als Artefakt **Stundenplan-ipa** am jeweiligen Workflow-Lauf und
* als Vorab-Release **ios-latest** (Datei `Stundenplan.ipa`).

Für eine neue Version `MARKETING_VERSION` in `project.yml` erhöhen und ein Tag pushen
(`git tag v1.1 && git push origin v1.1`). Die CI legt dann das Release „Stundenplan 1.1“ mit
`Stundenplan.ipa` an.

Manuell starten: Actions → „iOS-App“ → „Run workflow“.

Mit Mac: `brew install xcodegen`, `cd ios`, `xcodegen generate`, `open Stundenplan.xcodeproj`,
Team auswählen und auf dem iPhone ausführen.

> macOS-Minuten zählen bei privaten Repos zehnfach (öffentliche Repos sind kostenlos). Ein Build dauert etwa 5–10 Minuten.

## Installieren mit SideStore (Windows-PC, kostenlose Apple-ID)

SideStore signiert die App mit deiner Apple-ID und erneuert die Signatur danach selbst auf dem
iPhone. Den PC brauchst du nur einmal zur Einrichtung. Die Anleitung von SideStore ändert sich
gelegentlich, maßgeblich ist **https://docs.sidestore.io**.

1. **SideStore einrichten:** Der Anleitung für Windows auf docs.sidestore.io folgen. Kurz gesagt:
   * iPhone per Kabel verbinden, dem PC vertrauen, Entwicklermodus einschalten
     (Einstellungen → Datenschutz & Sicherheit → Entwicklermodus).
   * Mit dem dort empfohlenen Installationsprogramm SideStore und die „Pairing-Datei“ aufs iPhone
     bringen. Dabei meldest du dich mit deiner Apple-ID an.
   * Die VPN-App aus der Anleitung (z. B. LocalDevVPN) installieren. Über sie erneuert SideStore
     die Signaturen ohne PC.
2. **IPA aufs iPhone holen:** In Safari bei GitHub anmelden, das Repo öffnen → Releases →
   neueste Version (z. B. **Stundenplan 1.0**) → `Stundenplan.ipa` laden. Den aktuellen
   Entwicklungsstand gibt es als Vorab-Release **ios-latest**.
3. **Installieren:** In SideStore unter „My Apps“ auf **+** tippen und die geladene
   `Stundenplan.ipa` wählen. Alternativ in der Dateien-App „Teilen“ → SideStore.
4. **Erster Start:** Schule suchen, anmelden. Danach Widgets hinzufügen (Home-Bildschirm lange
   drücken → „+“ → Stundenplan) und im Menü der App die Mitteilungen einschalten.

**Grenzen einer kostenlosen Apple-ID:**

* Die Signatur gilt **7 Tage**. SideStore erneuert sie automatisch, wenn die VPN-App aktiv ist,
  oder per „Refresh All“ von Hand. Ist sie abgelaufen, startet die App nicht mehr. Daten und
  Anmeldung bleiben erhalten, nach dem Erneuern geht es weiter.
* Höchstens 3 selbst signierte Apps gleichzeitig (SideStore zählt mit) und 10 App-IDs pro Woche.
  Diese App braucht 2 (App + Widget).
* **Updates:** neue `Stundenplan.ipa` aus dem neuesten Release laden und in SideStore wie oben installieren.
  Daten bleiben erhalten.

**Wenn Widgets „App öffnen und anmelden“ zeigen**, obwohl du angemeldet bist: Dann hat die Signatur
die App Group nicht übernommen, und App und Widget teilen keine Daten. In SideStore die App einmal
löschen und neu installieren. Die App selbst funktioniert auch ohne App Group.

## Hinweise

* Inoffizielles Projekt ohne Verbindung zur Untis GmbH. Die App meldet sich mit deinen eigenen
  Zugangsdaten an und zeigt nur, was dein Konto sehen darf.
* Die App spricht nur `https://`-Adressen an (WebUntis und die Schulsuche).

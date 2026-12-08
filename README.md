# Stundenplan für iOS

Inoffizielle, native iOS-App (SwiftUI) für den Stundenplan von Schulen, die WebUntis nutzen:
Stundenplan als Liste oder Kalenderraster, Lehrkräfte und Räume, freie Räume, Klassen- und
Kursarbeiten, Terminwünsche, Mitteilungen bei Entfall und Vertretung, Kalender-Abgleich, Widgets,
Siri und Spotlight.

* `ios/` – die App (Xcode-Projekt per XcodeGen). Funktionen, Bauen und Installation über
  SideStore: [ios/README.md](ios/README.md).
* `ios/Engine/` – die Logik in Swift (Anmeldung, Abruf und Aufbereitung des Stundenplans). Sie ist
  zugleich ein Swift-Paket (`ios/Package.swift`) und lässt sich ohne Mac testen, auch unter Linux.
* `mock/` – Demo-Server mit erfundenen Daten (Node.js, ohne Abhängigkeiten) für Tests und
  Bildschirmfotos: `node mock/mock-untis.js`.
* `.github/workflows/ios.yml` – testet die Logik, baut bei jedem Push eine unsignierte
  `Stundenplan.ipa` (Vorab-Release „ios-latest“, bei neuer Versionsnummer das Release zur Version) und macht Bildschirmfotos im Simulator gegen den
  Demo-Server.

```bash
cd ios && swift test   # braucht Swift 5.10+ und Node.js (für den Demo-Server)
```

## Rechtliches

* Dies ist ein unabhängiges Projekt. Es steht in keiner Verbindung zur Untis GmbH und wird von ihr
  weder unterstützt noch geprüft. „Untis“ und „WebUntis“ sind Marken ihrer jeweiligen Inhaber und
  werden hier nur verwendet, um zu beschreiben, mit welchem Dienst die App zusammenarbeitet.
* Das Repository enthält keinen Code, keine Grafiken und keine Daten aus Apps oder Diensten von
  Untis. Die App meldet sich mit den eigenen Zugangsdaten der Nutzerin bzw. des Nutzers an und
  zeigt nur, was dieses Konto ohnehin sehen darf. Zugangsdaten bleiben im Schlüsselbund des Geräts.
* Die Demo-Daten (`mock/`) sind frei erfunden.

## Lizenz

[MIT](LICENSE). Die Marken „Untis“ und „WebUntis“ sind davon nicht erfasst.

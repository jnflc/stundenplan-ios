// swift-tools-version:5.10
// Die Engine der App (Anmeldung, Abruf und Aufbereitung der Stundenpläne) als Swift-Paket, damit
// ihre Tests ohne Xcode laufen: `swift test` (macOS oder Linux, braucht Node für den Demo-Server).
// In der App werden dieselben Dateien direkt mitkompiliert (project.yml).
import PackageDescription

let package = Package(
    name: "StundenplanEngine",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [.library(name: "StundenplanEngine", targets: ["StundenplanEngine"])],
    targets: [
        .target(
            name: "StundenplanEngine",
            path: ".",
            exclude: ["App", "Widget", "UITests", "Config", "EngineTests", "README.md", "project.yml", "Shared/AppGroup.swift", "Shared/SnapshotStore.swift"],
            sources: ["Engine", "Shared/Snapshot.swift"]
        ),
        .testTarget(name: "EngineTests", dependencies: ["StundenplanEngine"], path: "EngineTests"),
    ]
)

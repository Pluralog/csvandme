// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CSVandMe",
    platforms: [.macOS(.v26)],
    targets: [
        .target(
            name: "CMCore",
            path: "Sources/CMCore"
        ),
        // Netzwerkseite für Wikidata (Abgleich, Werte holen) — CMCore bleibt offline.
        .target(
            name: "CMWikidata",
            dependencies: ["CMCore"],
            path: "Sources/CMWikidata"
        ),
        .executableTarget(
            name: "CSVandMe",
            dependencies: ["CMCore", "CMWikidata"],
            path: "Sources/CSVandMe"
        ),
        .testTarget(
            name: "CMCoreTests",
            dependencies: ["CMCore"],
            path: "Tests/CMCoreTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "CMWikidataTests",
            dependencies: ["CMWikidata", "CMCore"],
            path: "Tests/CMWikidataTests",
            resources: [.copy("Fixtures")]
        ),
    ],
    // AppKit/NSDocument und GCD-Hintergrundarbeit — Swift-5-Modus erspart
    // Sendable-Zeremonie an jeder AppKit-Grenze.
    swiftLanguageModes: [.v5]
)

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SlingCore",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "SlingCore", targets: ["SlingCore"]),
        .library(name: "CyclerCore", targets: ["CyclerCore"]),
    ],
    targets: [
        .target(name: "SlingCore"),
        // The rules of cycler, on top of the engine's public API. Same import
        // rule: Foundation at most.
        .target(name: "CyclerCore", dependencies: ["SlingCore"]),
        .testTarget(name: "SlingCoreTests", dependencies: ["SlingCore"]),
        // golden.json is a link to fixtures/cycler/golden.json, which the web writes.
        .testTarget(name: "CyclerCoreTests", dependencies: ["CyclerCore", "SlingCore"], resources: [.copy("golden.json")]),
    ]
)

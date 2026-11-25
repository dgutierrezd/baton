// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Baton",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "BatonApp", targets: ["BatonApp"])],
    targets: [
        .target(name: "BatonCore"),
        // Pure SwiftUI views for the popover, driven by values + closures so they render from fixtures.
        .target(name: "BatonUI", dependencies: ["BatonCore"]),
        .executableTarget(name: "BatonApp", dependencies: ["BatonCore", "BatonUI"]),
        // Dev tool: `swift run BatonPreview <out-dir>` renders the popover from sample data to PNGs.
        .executableTarget(name: "BatonPreview", dependencies: ["BatonCore", "BatonUI"]),
        .testTarget(name: "BatonCoreTests", dependencies: ["BatonCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "BatonUITests", dependencies: ["BatonUI"]),
    ]
)

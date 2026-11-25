// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Baton",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "BatonApp", targets: ["BatonApp"])],
    targets: [
        .target(name: "BatonCore"),
        .executableTarget(name: "BatonApp", dependencies: ["BatonCore"]),
        .testTarget(name: "BatonCoreTests", dependencies: ["BatonCore"], resources: [.copy("Fixtures")]),
    ]
)

// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "aforesaid",
    platforms: [.macOS("26.0")],
    products: [.library(name: "AforesaidCore", targets: ["AforesaidCore"])],  // for engine/
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.5.0")
    ],
    targets: [
        // Rules and file formats. No audio, no interface, so everything here can be tested directly.
        .target(name: "AforesaidCore"),
        // The background app: detection, recording, local API and menu bar icon.
        .executableTarget(name: "AforesaidAgent", dependencies: ["AforesaidCore"]),
        // The command line tool.
        .executableTarget(
            name: "aforesaid",
            dependencies: [
                "AforesaidCore", .product(name: "ArgumentParser", package: "swift-argument-parser")
            ]),
        .testTarget(name: "AforesaidCoreTests", dependencies: ["AforesaidCore"]),
        .testTarget(name: "AforesaidAgentTests", dependencies: ["AforesaidAgent", "AforesaidCore"])
    ],
    swiftLanguageModes: [.v6]
)

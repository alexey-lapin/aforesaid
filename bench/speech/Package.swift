// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "speechbench",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio", revision: "7e73ea3099706a21cf06e478c4440d1e9cdd0830"),
        .package(url: "https://github.com/pantafive/gigaam-swift", exact: "0.4.1"),
    ],
    targets: [
        .executableTarget(name: "speechbench", dependencies: [
            .product(name: "FluidAudio", package: "FluidAudio"),
            .product(name: "GigaAM", package: "gigaam-swift"),
        ]),
    ],
    swiftLanguageModes: [.v5]
)

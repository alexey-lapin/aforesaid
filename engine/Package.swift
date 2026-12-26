// swift-tools-version: 6.2
import PackageDescription

// Kept apart from the recorder, which must build and run without any model library.
let package = Package(
    name: "aforesaid-engine",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(name: "aforesaid", path: ".."),
        .package(url: "https://github.com/FluidInference/FluidAudio", revision: "7e73ea3099706a21cf06e478c4440d1e9cdd0830"),
        .package(url: "https://github.com/pantafive/gigaam-swift", exact: "0.4.1"),
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.33.1")
    ],
    targets: [
        .executableTarget(
            name: "aforesaid-engine",
            dependencies: [
                .product(name: "AforesaidCore", package: "aforesaid"),
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "GigaAM", package: "gigaam-swift"),
                .product(name: "MLX", package: "mlx-swift")
            ])
    ],
    swiftLanguageModes: [.v6]
)

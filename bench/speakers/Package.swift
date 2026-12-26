// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Speakers",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(path: "../data/speakers/FluidAudio", traits: ["Diarizer"])
    ],
    targets: [
        .executableTarget(
            name: "Speakers",
            dependencies: [.product(name: "FluidAudio", package: "FluidAudio")],
            path: ".",
            exclude: ["README.md", "results.md", "run.sh", "setup.sh", "models.py", "prepare.py", "score.py", "datasets.sha256", "holdout.txt", "words.py", "attribution.md"],
            sources: ["Speakers.swift"]
        )
    ]
)

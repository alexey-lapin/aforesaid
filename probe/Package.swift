// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "aforesaid-probe",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "ProbeCore"),
        .executableTarget(name: "probe", dependencies: ["ProbeCore"]),
        .executableTarget(name: "fakecall"),
        .testTarget(name: "ProbeCoreTests", dependencies: ["ProbeCore"]),
    ],
    swiftLanguageModes: [.v5]
)

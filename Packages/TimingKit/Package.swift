// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "TimingKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "TimingCore", targets: ["TimingCore"]),
        .library(name: "TimingSimulation", targets: ["TimingSimulation"]),
        .library(name: "AudioCore", targets: ["AudioCore"]),
        .library(name: "SessionKit", targets: ["SessionKit"]),
        .library(name: "AudioIO", targets: ["AudioIO"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-atomics.git", from: "1.2.0"),
    ],
    targets: [
        .target(name: "TimingCore"),
        .target(name: "TimingSimulation", dependencies: ["TimingCore"]),
        .target(name: "AudioCore", dependencies: [
            "TimingCore",
            .product(name: "Atomics", package: "swift-atomics"),
        ]),
        .target(name: "SessionKit", dependencies: ["TimingCore", "TimingSimulation"]),
        // iOS only: every file is wrapped in `#if canImport(AVFoundation) && os(iOS)`.
        .target(name: "AudioIO", dependencies: ["AudioCore", "SessionKit", "TimingCore"]),
        .testTarget(name: "TimingCoreTests", dependencies: ["TimingCore"]),
        .testTarget(name: "TimingSimulationTests", dependencies: ["TimingSimulation", "TimingCore"]),
        .testTarget(name: "AudioCoreTests", dependencies: ["AudioCore", "TimingCore"]),
        .testTarget(name: "SessionKitTests", dependencies: ["SessionKit", "TimingCore", "TimingSimulation"]),
    ]
)

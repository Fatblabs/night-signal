// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NightSignal",
    platforms: [.macOS(.v14), .watchOS("27.3")],
    products: [.library(name: "SleepCore", targets: ["SleepCore"])],
    targets: [
        .target(name: "SleepCore", path: "SleepCore"),
        .testTarget(name: "SleepCoreTests", dependencies: ["SleepCore"], path: "SleepCoreTests")
    ]
)

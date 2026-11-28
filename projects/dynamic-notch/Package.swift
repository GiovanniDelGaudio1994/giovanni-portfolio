// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DynamicNotch",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FanSensors", linkerSettings: [.linkedFramework("IOKit")]),
        .executableTarget(name: "DynamicNotch", dependencies: ["FanSensors"])
    ]
)

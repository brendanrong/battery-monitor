// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BatteryMonitor",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BatteryKit", targets: ["BatteryKit"]),
    ],
    targets: [
        .target(name: "BatteryKit"),
        .executableTarget(name: "BatteryMonitor", dependencies: ["BatteryKit"]),
        .testTarget(
            name: "BatteryKitTests",
            dependencies: ["BatteryKit"],
            resources: [.copy("Fixtures")]
        ),
    ],
    swiftLanguageModes: [.v5]
)

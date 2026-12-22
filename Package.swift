// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Clickwheel",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Clickwheel", path: "Sources/Clickwheel", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "ClickwheelTests", dependencies: ["Clickwheel"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)

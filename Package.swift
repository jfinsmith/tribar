// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Tribar",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "TribarKit", path: "Sources/TribarKit"),
        .executableTarget(name: "Tribar", dependencies: ["TribarKit"], path: "Sources/Tribar"),
        .testTarget(name: "TribarKitTests", dependencies: ["TribarKit"], path: "Tests/TribarKitTests"),
    ]
)

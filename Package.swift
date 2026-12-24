// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sleeve",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Sleeve",
            path: "Sources/Sleeve",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "SleeveTests", dependencies: ["Sleeve"])
    ]
)

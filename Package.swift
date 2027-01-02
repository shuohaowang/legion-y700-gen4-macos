// swift-tools-version: 5.10
import PackageDescription
let package = Package(
    name: "Yudi",
    platforms: [.macOS("15.0")],
    targets: [
        .executableTarget(name: "Yudi"),
        .testTarget(name: "YudiTests", dependencies: ["Yudi"])
    ]
)

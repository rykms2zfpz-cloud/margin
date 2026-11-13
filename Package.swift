// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Margin",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Margin", path: "Sources/Margin"),
        .testTarget(name: "MarginTests", dependencies: ["Margin"], path: "Tests/MarginTests")
    ]
)

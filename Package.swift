// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "clip-af",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "clip-af", path: "Sources/clip-af")
    ]
)

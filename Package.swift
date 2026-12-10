// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "snowcamreset",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "snowcamreset")
    ]
)

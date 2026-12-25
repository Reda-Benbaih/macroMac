// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacroApp",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "MacroApp", path: "Sources/MacroApp")
    ]
)

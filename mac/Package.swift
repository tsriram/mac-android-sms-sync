// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SMSync",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "SMSync",
            path: "SMSync",
            exclude: ["Resources/Info.plist", "Resources/SMSync.entitlements", "Resources/AppIcon.icns"]
        )
    ]
)

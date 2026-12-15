// swift-tools-version: 6.2
// Build for iPhone from Linux with xtool (`xtool dev`). The Xcode project still works on a Mac.
import PackageDescription

let package = Package(
    name: "DriftPlayer",
    platforms: [.iOS("26.1")],
    products: [
        .library(name: "DriftPlayer", targets: ["DriftPlayer"]),
    ],
    targets: [
        .target(
            name: "DriftPlayer",
            path: "DriftPlayer",
            // asset catalogs need actool, which xtool doesn't have on Linux;
            // the icon comes from xtool.yml and the accent color from Theme
            exclude: ["Assets.xcassets"],
            resources: [.copy("Fonts")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

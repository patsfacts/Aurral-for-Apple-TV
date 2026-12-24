// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PlaybackKit",
    platforms: [.tvOS("27.0"), .macOS("27.0")],
    products: [.library(name: "PlaybackKit", targets: ["PlaybackKit"])],
    targets: [
        // Swift 5 mode: AVFAudio's types aren't annotated for strict concurrency.
        .target(name: "PlaybackKit", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "PlaybackKitTests", dependencies: ["PlaybackKit"],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)

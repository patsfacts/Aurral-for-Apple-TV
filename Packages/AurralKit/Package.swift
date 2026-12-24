// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AurralKit",
    platforms: [.tvOS("27.0"), .macOS(.v15)],
    products: [.library(name: "AurralKit", targets: ["AurralKit"])],
    targets: [
        .target(name: "AurralKit"),
        .testTarget(name: "AurralKitTests", dependencies: ["AurralKit"]),
    ]
)

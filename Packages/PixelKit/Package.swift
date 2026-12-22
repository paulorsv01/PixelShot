// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PixelKit",
    platforms: [.macOS(.v26)],
    products: [.library(name: "PixelKit", targets: ["PixelKit"])],
    targets: [
        .target(
            name: "PixelKit",
            // Loops over pixels are about thirty times slower without it, which makes a debug build of the app unusable.
            swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]
        ),
        .testTarget(name: "PixelKitTests", dependencies: ["PixelKit"]),
    ]
)

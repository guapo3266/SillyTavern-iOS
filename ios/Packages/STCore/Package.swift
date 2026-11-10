// swift-tools-version: 6.0
import PackageDescription

// STCore is the portable heart of the port: pure Swift + Foundation only.
// It must keep building on Windows/Linux so the logic can be tested without a Mac.
// Anything that needs an Apple framework belongs in STPlatform or STUI.
let package = Package(
    name: "STCore",
    platforms: [
        .iOS("26.0"),
        .macOS("14.0"),
    ],
    products: [
        .library(name: "STCore", targets: ["STCore"]),
    ],
    targets: [
        .target(name: "STCore"),
        .testTarget(
            name: "STCoreTests",
            dependencies: ["STCore"],
            // Read from disk through #filePath, so they need no resource bundle.
            exclude: ["Fixtures"]
        ),
    ]
)

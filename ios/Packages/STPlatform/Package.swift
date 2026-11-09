// swift-tools-version: 6.0
import PackageDescription

// STPlatform is everything that needs an Apple framework but is not UI:
// Keychain, URLSession, and later SQLite, PDFKit, ImageIO and NaturalLanguage.
let package = Package(
    name: "STPlatform",
    platforms: [
        .iOS("26.0"),
    ],
    products: [
        .library(name: "STPlatform", targets: ["STPlatform"]),
    ],
    dependencies: [
        .package(path: "../STCore"),
    ],
    targets: [
        .target(name: "STPlatform", dependencies: ["STCore"]),
    ]
)

// swift-tools-version: 6.0
import PackageDescription

// STUI is the SwiftUI layer. No WebView, no JavaScript.
let package = Package(
    name: "STUI",
    platforms: [
        .iOS("26.0"),
    ],
    products: [
        .library(name: "STUI", targets: ["STUI"]),
    ],
    dependencies: [
        .package(path: "../STCore"),
        .package(path: "../STPlatform"),
    ],
    targets: [
        .target(name: "STUI", dependencies: ["STCore", "STPlatform"]),
    ]
)

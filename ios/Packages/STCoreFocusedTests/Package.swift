// swift-tools-version: 6.0
import PackageDescription

// Focused tests that Codemagic runs on their own, apart from STCoreTests.
//
// AGENTS.md keeps tests out of Codemagic to save build minutes. On 2026-11-14
// the user made one exception: the inclusion-group warning gets its own test,
// and its output is kept as a build artifact (build/group-check-tests.log).
// A separate package only builds STCore and these files, so the many
// STCoreTests files that have never compiled can't stop it.
//
// The app doesn't use this package: ios/project.yml doesn't list it.
let package = Package(
    name: "STCoreFocusedTests",
    platforms: [
        .macOS("14.0"),
    ],
    dependencies: [
        .package(path: "../STCore"),
    ],
    targets: [
        .testTarget(
            name: "WorldInfoGroupCheckTests",
            dependencies: [.product(name: "STCore", package: "STCore")]
        ),
    ]
)

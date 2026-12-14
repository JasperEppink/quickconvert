// swift-tools-version:6.0
// Build with ./build.sh (it also builds the Rust engine and assembles QuickConvert.app).
// Plain `swift build` needs `--build-system native` with only the Command Line Tools installed.
import Foundation
import PackageDescription

// Sparkle (automatic updates) is fetched by build.sh into build/Sparkle
// (Support/fetch-sparkle.sh). Without it the app builds too, just without updates.
let sparkle = Context.packageDirectory + "/build/Sparkle"
let hasSparkle = FileManager.default.fileExists(atPath: sparkle + "/Sparkle.framework")

let package = Package(
    name: "QuickConvert",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "QuickConvert",
            path: "Sources/QuickConvert",
            swiftSettings: [.swiftLanguageMode(.v5)] + (hasSparkle ? [.unsafeFlags(["-F", sparkle])] : []),
            linkerSettings: [.linkedFramework("Carbon")] + (hasSparkle ? [
                .unsafeFlags(["-F", sparkle, "-framework", "Sparkle",
                              "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ] : [])
        ),
    ]
)

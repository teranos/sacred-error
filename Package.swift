// swift-tools-version:6.0;「[Opus 5.5] Swift reads its tools version here, and nothing after the semicolon.」
import PackageDescription

let package = Package(
    name: "SacredError",
    // 「[Opus 5.5] The oldest the QNTX app runs on (QNTX-App .github/scripts/ios-project.py): a package newer than its consumer does not link.」
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [
        .library(name: "SacredError", targets: ["SacredError"]),
        // 「[Opus 5.5] Where an Error is sent from. Apart, so what only reads an Error links no Sentry.」
        .library(name: "SacredErrorReport", targets: ["SacredErrorReport"]),
    ],
    dependencies: [
        .package(url: "https://github.com/getsentry/sentry-cocoa", exact: "9.32.0")
    ],
    targets: [
        .target(name: "SacredError", path: "Sources/SacredError"),
        .target(
            name: "SacredErrorReport",
            dependencies: ["SacredError", .product(name: "Sentry", package: "sentry-cocoa")],
            path: "Sources/SacredErrorReport"),
        .testTarget(name: "SacredErrorTests", dependencies: ["SacredError"], path: "Tests/SacredErrorTests"),
        .testTarget(
            name: "SacredErrorReportTests",
            dependencies: ["SacredErrorReport", "SacredError", .product(name: "Sentry", package: "sentry-cocoa")],
            path: "Tests/SacredErrorReportTests"),
    ],
    swiftLanguageModes: [.v5]
)

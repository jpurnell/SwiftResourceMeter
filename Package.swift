// swift-tools-version: 6.2
// legibility:description: Measure one operation's peak memory (and time) in a fresh process, the same way on macOS and Linux, and compare it with a declared resource budget. It reports; it does not regulate.
//
// 6.2, not the local toolchain's default: a tools-version above a consumer's compiler is a
// resolution failure on the machine that matters.

import PackageDescription

let package = Package(
    name: "SwiftResourceMeter",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
        .visionOS(.v1),
    ],
    products: [
        .library(
            name: "SwiftResourceMeter",
            targets: ["SwiftResourceMeter"]
        ),
        // Launches a probe in a fresh process. Separate so a probe's own executable stays dependency-free.
        .library(
            name: "SwiftResourceMeterRunner",
            targets: ["SwiftResourceMeterRunner"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-docc-plugin", from: "1.4.3"),
        .package(url: "https://github.com/jpurnell/swift-process-kernel.git", from: "1.1.0"),
        // Tests only: the portfolio's one source of seeded random generators.
        .package(url: "https://github.com/jpurnell/SwiftDeterminism.git", from: "1.4.0"),
    ],
    targets: [
        .target(
            name: "SwiftResourceMeter",
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ]
        ),
        // Compiles to almost nothing off macOS and Linux (only `ProbeRunner.isSupported`, false), and the process kernel is
        // not even linked there: iOS and visionOS cannot spawn a child.
        .target(
            name: "SwiftResourceMeterRunner",
            dependencies: [
                "SwiftResourceMeter",
                .product(name: "ProcessKernel", package: "swift-process-kernel", condition: .when(platforms: [.macOS, .linux])),
            ],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ]
        ),
        .testTarget(
            name: "SwiftResourceMeterTests",
            dependencies: [
                "SwiftResourceMeter",
                "SwiftResourceMeterRunner",
                .product(name: "ProcessKernel", package: "swift-process-kernel", condition: .when(platforms: [.macOS, .linux])),
                .product(name: "SwiftDeterminism", package: "SwiftDeterminism"),
            ],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ]
        ),
    ]
)

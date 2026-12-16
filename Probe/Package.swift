// swift-tools-version: 6.2
// legibility:description: The dogfood probe for SwiftResourceMeter: an executable that measures itself in a fresh process, and the tests that launch it. Test-only; a root package, never a dependency.
//
// This package is separate from the one in the parent directory on purpose. The probe is an executable (SwiftPM publishes every
// executable target of a package as a product) and its tests spawn processes through the runner, which resolves swift-process-kernel
// (SwiftPM resolves a manifest's dependencies for every consumer). Neither belongs in the public library's manifest, so both live
// here, and the library is reached by path. Nothing depends on this package. It is also the pattern an adopter copies. Run it with:
//
//     scripts/run-selftest.sh        (or: swift test -c release --package-path Probe)

import PackageDescription

let package = Package(
    name: "MeterProbe",
    platforms: [
        .macOS(.v14),
    ],
    dependencies: [
        .package(name: "SwiftResourceMeter", path: ".."),
    ],
    targets: [
        // Dependency-free on purpose: the probe links only the meter, never the runner or the process kernel.
        .executableTarget(
            name: "meter-selftest",
            dependencies: [.product(name: "SwiftResourceMeter", package: "SwiftResourceMeter")],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
        // Launches the probe as a child process and asserts what the meter reported.
        .testTarget(
            name: "ProbeTests",
            dependencies: [
                "meter-selftest",
                .product(name: "SwiftResourceMeter", package: "SwiftResourceMeter"),
                .product(name: "SwiftResourceMeterRunner", package: "SwiftResourceMeter"),
            ],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
    ]
)

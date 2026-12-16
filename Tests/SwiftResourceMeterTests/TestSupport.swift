import Foundation
import Testing
@testable import SwiftResourceMeter

/// A seeded SplitMix64 generator. Every stochastic test in this package draws from it, never from system randomness,
/// so a failure reproduces from its seed alone.
/// The root suite. Everything nests under it so the whole run is serialized: the process-wide CPU and memory readings the
/// live tests take are only meaningful if no other test is burning CPU in the same process.
@Suite("SwiftResourceMeter", .serialized)
struct AllTests {}

struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

enum Fixtures {
    /// The result line recorded in the design proposal (section 11) as the validation trace.
    static let validationTrace =
        "meter=1 name=t config=release os=macos arch=arm64 metric=ru_maxrss unit=bytes baseline=5603328 inherited=0 "
        + "peak=49004544 delta=43401216 xcheck_metric=phys_footprint_peak xcheck_baseline=1671576 xcheck_peak=44810696 "
        + "cpu_ns=112000000 wall_ns=119000000 outcome=ok"

    /// A valid measurement with a built mark, a cross-check and one extra, with every number distinct.
    static let sample = sample(extras: ["fuel": "77"])

    static func sample(extras: [String: String]) -> Measurement {
        Measurement(
            name: "sample", configuration: .release, os: "linux", architecture: "x86_64", metric: "VmHWM",
            baselineBytes: 1_000, builtBytes: 5_000, peakBytes: 9_000, inheritedBytes: 70,
            crossCheck: CrossCheck(metric: "ru_maxrss", baselineBytes: 1_100, peakBytes: 9_100),
            cpuNanoseconds: 123, wallNanoseconds: 456, outcome: .ok, extras: extras)
    }

    /// One measurement per run for a budget test: only the numbers a budget reads vary.
    static func run(
        configuration: BuildConfiguration = .release, baseline: UInt64 = 1_000, built: UInt64? = nil, peak: UInt64,
        cpu: UInt64 = 1, wall: UInt64 = 1, outcome: Outcome = .ok
    ) -> Measurement {
        Measurement(
            name: "b", configuration: configuration, os: "macos", architecture: "arm64", metric: "ru_maxrss",
            baselineBytes: baseline, builtBytes: built, peakBytes: peak, inheritedBytes: 0, crossCheck: nil,
            cpuNanoseconds: cpu, wallNanoseconds: wall, outcome: outcome, extras: [:])
    }

    private static let tokenAlphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789._-:/#+")
    private static let extraKeyAlphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789_")

    private static func token(_ generator: inout SeededGenerator, from alphabet: [Character], maximum: Int) -> String {
        let length = Int.random(in: 1...maximum, using: &generator)
        return String((0..<length).map { _ in alphabet[Int.random(in: 0..<alphabet.count, using: &generator)] })
    }

    /// A random valid measurement: baseline <= built <= peak, optional built and cross-check, up to three extras.
    static func randomMeasurement(_ generator: inout SeededGenerator) -> Measurement {
        let baseline = UInt64.random(in: 0...(1 << 40), using: &generator)
        let built: UInt64? = Bool.random(using: &generator) ? baseline + UInt64.random(in: 0...(1 << 30), using: &generator) : nil
        let peak = (built ?? baseline) + UInt64.random(in: 0...(1 << 30), using: &generator)
        let cross: CrossCheck? = Bool.random(using: &generator)
            ? CrossCheck(
                metric: token(&generator, from: tokenAlphabet, maximum: 20),
                baselineBytes: UInt64.random(in: 0...(1 << 40), using: &generator),
                peakBytes: UInt64.random(in: 0...UInt64.max, using: &generator))
            : nil
        var extras: [String: String] = [:]
        for _ in 0..<Int.random(in: 0...3, using: &generator) {
            let key = token(&generator, from: extraKeyAlphabet, maximum: 12)
            guard !ResultLine.reservedKeys.contains(key) else { continue }
            extras[key] = token(&generator, from: tokenAlphabet + ["="], maximum: 24)
        }
        return Measurement(
            name: token(&generator, from: tokenAlphabet, maximum: 40),
            configuration: Bool.random(using: &generator) ? .debug : .release,
            os: token(&generator, from: tokenAlphabet, maximum: 10),
            architecture: token(&generator, from: tokenAlphabet, maximum: 10),
            metric: token(&generator, from: tokenAlphabet, maximum: 12),
            baselineBytes: baseline, builtBytes: built, peakBytes: peak,
            inheritedBytes: UInt64.random(in: 0...UInt64.max, using: &generator), crossCheck: cross,
            cpuNanoseconds: UInt64.random(in: 0...UInt64.max, using: &generator),
            wallNanoseconds: UInt64.random(in: 0...UInt64.max, using: &generator),
            outcome: Bool.random(using: &generator) ? .ok : .failure, extras: extras)
    }
}

/// Foundation also declares a generic `Measurement`. A test file that imports both must say which it means; the module's
/// own declaration wins over an imported one, so this alias makes every test file unambiguous.
typealias Measurement = SwiftResourceMeter.Measurement

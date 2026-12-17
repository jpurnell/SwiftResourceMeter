import Foundation
import SwiftDeterminism
import Testing
@testable import SwiftResourceMeter

extension AllTests {
    @Suite("ResultLine codec")
    struct ResultLineTests {
        // MARK: Reference truth

        @Test("The proposal's validation-trace line parses to delta == 43_401_216, with every other field as written")
        func validationTrace() throws {
            let measurement = try ResultLine.parse(Fixtures.validationTrace)
            #expect(measurement.value(.delta) == 43_401_216)
            #expect(measurement.baselineBytes == 5_603_328)
            #expect(measurement.peakBytes == 49_004_544)
            #expect(measurement.builtBytes == nil)
            #expect(measurement.inheritedBytes == 0)
            #expect(measurement.crossCheck == CrossCheck(metric: "phys_footprint_peak", baselineBytes: 1_671_576, peakBytes: 44_810_696))
            #expect(measurement.cpuNanoseconds == 112_000_000)
            #expect(measurement.wallNanoseconds == 119_000_000)
            #expect(measurement.configuration == .release)
            #expect(measurement.os == "macos")
            #expect(measurement.architecture == "arm64")
            #expect(measurement.metric == "ru_maxrss")
            #expect(measurement.name == "t")
            #expect(measurement.outcome == .ok)
            #expect(measurement.extras.isEmpty)
        }

        @Test("A measurement writes exactly the documented field order, one line, built and run_delta only when marked")
        func lineShape() throws {
            #expect(
                Fixtures.sample.line
                    == "meter=1 name=sample config=release os=linux arch=x86_64 metric=VmHWM unit=bytes baseline=1000 inherited=70 built=5000 "
                    + "peak=9000 delta=8000 run_delta=4000 xcheck_metric=ru_maxrss xcheck_baseline=1100 xcheck_peak=9100 cpu_ns=123 wall_ns=456 "
                    + "outcome=ok x_fuel=77")
            #expect(try ResultLine.parse(Fixtures.validationTrace).line == Fixtures.validationTrace)
        }

        @Test("Extras are written in key order as x_<key>, so the line is deterministic")
        func extrasSorted() {
            let measurement = Fixtures.sample(extras: ["zeta": "1", "alpha": "2", "mid": "3"])
            #expect(measurement.line.hasSuffix("outcome=ok x_alpha=2 x_mid=3 x_zeta=1"))
        }

        // MARK: Round trip and property

        @Test("Round trip: 500 seeded random measurements parse back equal, as a line and as JSON")
        func roundTrip() throws {
            var generator = SplitMix64(seed: 0x5EED_0001)
            for index in 0..<500 {
                let measurement = Fixtures.randomMeasurement(&generator)
                let line = measurement.line
                #expect(line.utf8.count <= ResultLine.maximumLength, "case \(index)")
                #expect(try ResultLine.parse(line) == measurement, "case \(index): \(line)")
                let data = try JSONEncoder().encode(measurement)
                #expect(try JSONDecoder().decode(ResourceMeasurement.self, from: data) == measurement, "case \(index)")
            }
        }

        @Test("A line of exactly 4096 bytes parses; 4097 is refused with both numbers")
        func lengthBoundary() throws {
            let base = Fixtures.validationTrace + " x_pad="
            let exact = base + String(repeating: "a", count: ResultLine.maximumLength - base.utf8.count)
            #expect(exact.utf8.count == 4096)
            #expect(try ResultLine.parse(exact).extras["pad"]?.utf8.count == 4096 - base.utf8.count)
            #expect(throws: ResultLineError.tooLong(length: 4097, maximum: 4096)) { try ResultLine.parse(exact + "a") }
        }

        // MARK: Hostile lines, each with the exact error

        struct Hostile: CustomTestStringConvertible, Sendable {
            let label: String
            let line: String
            let error: ResultLineError
            var testDescription: String { label }
        }

        static let base = Fixtures.validationTrace

        static let hostile: [Hostile] = [
            Hostile(label: "empty", line: "", error: .empty),
            Hostile(label: "duplicate key", line: base + " peak=1", error: .duplicateKey("peak")),
            Hostile(label: "field without =", line: base + " bogus", error: .malformedField("bogus")),
            Hostile(label: "empty key", line: base + " =5", error: .malformedField("=5")),
            Hostile(label: "double space", line: base.replacingOccurrences(of: " name=", with: "  name="), error: .malformedField("")),
            Hostile(label: "trailing space", line: base + " ", error: .malformedField("")),
            Hostile(label: "non-numeric", line: base.replacingOccurrences(of: "baseline=5603328", with: "baseline=abc"), error: .invalidNumber(key: "baseline", value: "abc")),
            Hostile(label: "empty number", line: base.replacingOccurrences(of: "cpu_ns=112000000", with: "cpu_ns="), error: .invalidNumber(key: "cpu_ns", value: "")),
            Hostile(label: "plus sign", line: base.replacingOccurrences(of: "wall_ns=119000000", with: "wall_ns=+5"), error: .invalidNumber(key: "wall_ns", value: "+5")),
            Hostile(label: "negative", line: base.replacingOccurrences(of: "inherited=0", with: "inherited=-1"), error: .invalidNumber(key: "inherited", value: "-1")),
            Hostile(label: "UInt64.max + 1", line: base.replacingOccurrences(of: "inherited=0", with: "inherited=18446744073709551616"), error: .invalidNumber(key: "inherited", value: "18446744073709551616")),
            Hostile(label: "huge number", line: base.replacingOccurrences(of: "inherited=0", with: "inherited=" + String(repeating: "9", count: 3000)), error: .invalidNumber(key: "inherited", value: String(repeating: "9", count: 3000))),
            Hostile(label: "unicode value", line: base.replacingOccurrences(of: "name=t", with: "name=caf\u{E9}"), error: .nonPrintableCharacter(offset: 16)),
            Hostile(label: "unicode space", line: base.replacingOccurrences(of: "name=t", with: "name=a\u{A0}b"), error: .nonPrintableCharacter(offset: 14)),
            Hostile(label: "embedded newline", line: base + "\nmeter=1", error: .containsLineBreak(offset: Fixtures.validationTrace.utf8.count)),
            Hostile(label: "carriage return", line: base + "\r", error: .containsLineBreak(offset: Fixtures.validationTrace.utf8.count)),
            Hostile(label: "tab", line: base.replacingOccurrences(of: " name=", with: "\tname="), error: .nonPrintableCharacter(offset: 7)),
            Hostile(label: "NUL", line: base + " x_a=\u{0}", error: .nonPrintableCharacter(offset: Fixtures.validationTrace.utf8.count + 5)),
            Hostile(label: "future version", line: base.replacingOccurrences(of: "meter=1", with: "meter=2"), error: .unsupportedVersion("2")),
            Hostile(label: "no version first", line: String(base.dropFirst("meter=1 ".count)), error: .missingVersion),
            Hostile(label: "unit not bytes", line: base.replacingOccurrences(of: "unit=bytes", with: "unit=kilobytes"), error: .invalidValue(key: "unit", value: "kilobytes")),
            Hostile(label: "unknown config", line: base.replacingOccurrences(of: "config=release", with: "config=fast"), error: .invalidValue(key: "config", value: "fast")),
            Hostile(label: "unknown outcome", line: base.replacingOccurrences(of: "outcome=ok", with: "outcome=maybe"), error: .invalidValue(key: "outcome", value: "maybe")),
            Hostile(label: "missing peak", line: base.replacingOccurrences(of: " peak=49004544", with: ""), error: .missingKey("peak")),
            Hostile(label: "missing cpu_ns", line: base.replacingOccurrences(of: " cpu_ns=112000000", with: ""), error: .missingKey("cpu_ns")),
            Hostile(label: "partial cross-check", line: base.replacingOccurrences(of: " xcheck_peak=44810696", with: ""), error: .missingKey("xcheck_peak")),
            Hostile(label: "peak below baseline", line: base.replacingOccurrences(of: "peak=49004544", with: "peak=5603327").replacingOccurrences(of: "delta=43401216", with: "delta=0"), error: .peakBelowBaseline(peak: 5_603_327, baseline: 5_603_328)),
            Hostile(label: "delta disagrees with peak - baseline", line: base.replacingOccurrences(of: "delta=43401216", with: "delta=43401217"), error: .inconsistentField(key: "delta", expected: 43_401_216, found: 43_401_217)),
            Hostile(label: "missing delta", line: base.replacingOccurrences(of: " delta=43401216", with: ""), error: .missingKey("delta")),
            Hostile(label: "run_delta without built", line: base + " run_delta=5", error: .missingKey("built")),
            Hostile(label: "built after peak", line: base.replacingOccurrences(of: "inherited=0", with: "inherited=0 built=49004545") + "", error: .builtOutOfRange(built: 49_004_545, baseline: 5_603_328, peak: 49_004_544)),
            Hostile(label: "built below baseline", line: base.replacingOccurrences(of: "inherited=0", with: "inherited=0 built=1"), error: .builtOutOfRange(built: 1, baseline: 5_603_328, peak: 49_004_544)),
            Hostile(label: "built without run_delta", line: base.replacingOccurrences(of: "inherited=0", with: "inherited=0 built=6000000"), error: .missingKey("run_delta")),
            Hostile(label: "run_delta disagrees", line: base.replacingOccurrences(of: "inherited=0", with: "inherited=0 built=6000000") + " run_delta=1", error: .inconsistentField(key: "run_delta", expected: 43_004_544, found: 1)),
            Hostile(label: "extra colliding with reserved key", line: base + " x_peak=1", error: .reservedKeyCollision("peak")),
            Hostile(label: "extra with empty name", line: base + " x_=1", error: .malformedField("x_=1")),
        ]

        @Test("Each hostile line throws exactly the documented error and never crashes", arguments: hostile)
        func hostileLines(_ case: Hostile) {
            #expect(throws: `case`.error) { try ResultLine.parse(`case`.line) }
        }

        @Test("A reader ignores a key it does not know (additive within 1.x) but still checks the ones it does")
        func unknownKeysIgnored() throws {
            let measurement = try ResultLine.parse(Fixtures.validationTrace + " future=7")
            #expect(measurement.value(.delta) == 43_401_216)
            #expect(measurement.extras.isEmpty)
        }

        @Test("The errors name the numbers and fields needed to act")
        func errorDescriptions() {
            #expect(ResultLineError.tooLong(length: 4097, maximum: 4096).description.contains("4097"))
            #expect(ResultLineError.peakBelowBaseline(peak: 5, baseline: 9).description.contains("5"))
            #expect(ResultLineError.duplicateKey("peak").description.contains("peak"))
            #expect(ResultLineError.inconsistentField(key: "delta", expected: 10, found: 11).description.contains("11"))
        }

        // MARK: Seeded fuzz

        @Test("Seeded fuzz: 6000 mutated and random lines either throw ResultLineError or parse to a value that round-trips")
        func fuzz() {
            var generator = SplitMix64(seed: 0xF022_0001)
            let junk: [Character] = [" ", "=", "\n", "\r", "\t", "\u{0}", "\u{E9}", "\u{1F600}", "9", "x", "_", "-", "+", "\u{202E}", "0"]
            var parsed = 0
            var rejected = 0
            for _ in 0..<6000 {
                var characters: [Character]
                switch Int.random(in: 0..<3, using: &generator) {
                case 0: characters = Array(Fixtures.validationTrace)
                case 1: characters = Array(Fixtures.randomMeasurement(&generator).line)
                default:
                    let length = Int.random(in: 0...5000, using: &generator)
                    characters = (0..<length).map { _ in junk[Int.random(in: 0..<junk.count, using: &generator)] }
                }
                for _ in 0..<Int.random(in: 0...6, using: &generator) where !characters.isEmpty {
                    let position = Int.random(in: 0..<characters.count, using: &generator)
                    switch Int.random(in: 0..<3, using: &generator) {
                    case 0: characters.remove(at: position)
                    case 1: characters.insert(junk[Int.random(in: 0..<junk.count, using: &generator)], at: position)
                    default: characters[position] = junk[Int.random(in: 0..<junk.count, using: &generator)]
                    }
                }
                let line = String(characters)
                do throws(ResultLineError) {
                    let measurement = try ResultLine.parse(line)
                    parsed += 1
                    // Whatever a hostile line was accepted as must itself be a valid, stable measurement.
                    #expect(try ResultLine.parse(measurement.line) == measurement)
                } catch {
                    rejected += 1
                    #expect(!error.description.isEmpty)
                }
            }
            #expect(parsed + rejected == 6000)
            #expect(rejected > 5000, "measured 5283 rejected and 717 accepted at this seed; rejected \(rejected)")
            #expect(parsed > 300, "the fuzz must also reach the accepting path (mutations of a name or an extra stay valid); accepted \(parsed)")
        }
    }

    @Suite("ResourceMeasurement arithmetic")
    struct MeasurementTests {
        @Test("delta and runDelta are the checked differences, in integers")
        func differences() throws {
            let measurement = Fixtures.sample
            #expect(try measurement.delta() == 8_000)
            #expect(try measurement.runDelta() == 4_000)
            #expect(measurement.value(.delta) == 8_000)
            #expect(measurement.value(.runDelta) == 4_000)
            #expect(measurement.value(.cpuTime) == 123)
            #expect(measurement.value(.wallTime) == 456)
        }

        @Test("A peak below its baseline is an error, never a wrapped 18-quintillion delta")
        func peakBelowBaselineThrows() {
            let measurement = Fixtures.run(baseline: 2_000, peak: 1_999)
            #expect(throws: MeterError.peakBelowBaseline(peak: 1_999, baseline: 2_000)) { try measurement.delta() }
            #expect(measurement.value(.delta) == nil)
        }

        @Test("Without a built mark runDelta is nil (not measured), and a built mark outside [baseline, peak] is an error")
        func builtMark() {
            #expect(throws: Never.self) { try Fixtures.run(peak: 5_000).runDelta() }
            #expect(Fixtures.run(peak: 5_000).value(.runDelta) == nil)
            let late = Fixtures.run(baseline: 1_000, built: 6_000, peak: 5_000)
            #expect(throws: MeterError.builtOutOfRange(built: 6_000, baseline: 1_000, peak: 5_000)) { try late.runDelta() }
            let early = Fixtures.run(baseline: 1_000, built: 999, peak: 5_000)
            #expect(throws: MeterError.builtOutOfRange(built: 999, baseline: 1_000, peak: 5_000)) { try early.runDelta() }
            #expect(late.value(.runDelta) == nil)
        }

        @Test("Quantity units and mark requirements")
        func quantityMetadata() {
            #expect(Quantity.delta.unit == "bytes")
            #expect(Quantity.runDelta.unit == "bytes")
            #expect(Quantity.cpuTime.unit == "nanoseconds")
            #expect(Quantity.wallTime.unit == "nanoseconds")
            #expect(Quantity.runDelta.requiresBuiltMark)
            #expect(!Quantity.delta.requiresBuiltMark)
            #expect(!Quantity.cpuTime.requiresBuiltMark)
        }

        @Test("The build configuration of this test run matches how it was compiled")
        func configuration() {
            #if DEBUG
            #expect(BuildConfiguration.current == .debug)
            #else
            #expect(BuildConfiguration.current == .release)
            #endif
        }
    }
}

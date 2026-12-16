import Foundation
import Testing
@testable import SwiftResourceMeter

extension AllTests {
    @Suite("Adding extras, the first-class time reference, per-run references")
    struct APIGapTests {
        static func reference(_ before: UInt64, _ after: UInt64) -> TimeReference {
            TimeReference(beforeNanoseconds: before, afterNanoseconds: after)
        }

        /// A run whose own reference is embedded in its extras, as a probe does it.
        static func run(cpu: UInt64, reference: TimeReference?, configuration: BuildConfiguration = .release) throws -> ResourceMeasurement {
            let base = Fixtures.run(configuration: configuration, peak: 1_001, cpu: cpu)
            guard let reference else { return base }
            return try base.adding(extras: reference.extras)
        }

        static let cpuRelative = Budget(
            id: "t", ceilings: [], relativeCeilings: [RelativeCeiling(quantity: .cpuTime, ratio: 3.5, configuration: .release)])

        // MARK: adding(extras:)

        @Test("adding(extras:) keeps every field and adds the new keys to the value and to the line")
        func addingAddsKeys() throws {
            let base = Fixtures.sample(extras: ["fuel": "77"])
            let grown = try base.adding(extras: ["rows": "12", "codec": "avc1"])
            #expect(grown.extras == ["fuel": "77", "rows": "12", "codec": "avc1"])
            #expect(grown.line.contains(" x_rows=12"))
            #expect(grown.line.contains(" x_fuel=77"))
            #expect(try ResultLine.parse(grown.line) == grown)
            let same = ResourceMeasurement(
                name: base.name, configuration: base.configuration, os: base.os, architecture: base.architecture, metric: base.metric,
                baselineBytes: base.baselineBytes, builtBytes: base.builtBytes, peakBytes: base.peakBytes, inheritedBytes: base.inheritedBytes,
                crossCheck: base.crossCheck, cpuNanoseconds: base.cpuNanoseconds, wallNanoseconds: base.wallNanoseconds,
                outcome: base.outcome, extras: grown.extras)
            #expect(grown == same)
            #expect(try base.adding(extras: [:]) == base)
        }

        @Test("adding(extras:) refuses a key already present, naming it, and changes nothing")
        func addingRefusesDuplicate() {
            let base = Fixtures.sample(extras: ["fuel": "77"])
            #expect(throws: MeterError.duplicateExtraKey("fuel")) { try base.adding(extras: ["fuel": "78"]) }
            #expect(base.extras == ["fuel": "77"])
        }

        @Test("adding(extras:) applies the same validation as finish: reserved key, bad key, bad value")
        func addingValidates() {
            let base = Fixtures.sample(extras: [:])
            #expect(throws: MeterError.reservedExtraKey("peak")) { try base.adding(extras: ["peak": "1"]) }
            #expect(throws: MeterError.self) { try base.adding(extras: ["a b": "1"]) }
            #expect(throws: MeterError.self) { try base.adding(extras: ["a=b": "1"]) }
            #expect(throws: MeterError.self) { try base.adding(extras: ["codec": "aac "]) }
            #expect(throws: MeterError.self) { try base.adding(extras: ["codec": ""]) }
            #expect(throws: MeterError.self) { try base.adding(extras: ["codec": String(repeating: "a", count: 129)]) }
        }

        @Test("adding(extras:) and Run.validate(extras:) share one rule: whatever one refuses the other refuses")
        func sharedValidator() {
            let base = Fixtures.sample(extras: [:])
            let cases: [[String: String]] = [
                ["peak": "1"], ["a b": "1"], ["a=b": "1"], ["codec": "aac "], ["codec": ""], ["ok": "fine"], ["ok": "fine", "bad": "x y"],
            ]
            for extras in cases {
                let validated: MeterError? = {
                    do throws(MeterError) { try Run.validate(extras: extras); return nil } catch { return error }
                }()
                let added: MeterError? = {
                    do throws(MeterError) { _ = try base.adding(extras: extras); return nil } catch { return error }
                }()
                #expect(validated == added, "\(extras)")
            }
        }

        @Test("adding(extras:) re-checks the line stays within the maximum length")
        func addingChecksLength() throws {
            var extras: [String: String] = [:]
            for index in 0..<40 { extras["k\(index)"] = String(repeating: "v", count: 100) }
            let base = Fixtures.sample(extras: [:])
            #expect(throws: MeterError.self) { try base.adding(extras: extras) }
            let small = try base.adding(extras: ["k": "v"])
            #expect(small.line.utf8.count <= ResultLine.maximumLength)
            // Exactly at the limit passes; one byte over fails. Fill the base with extras until under 128 bytes of room remain.
            var filler: [String: String] = [:]
            var index = 0
            while ResultLine.maximumLength - Fixtures.sample(extras: filler).line.utf8.count - " x_p=".utf8.count > 128 {
                filler["f\(index)"] = String(repeating: "f", count: 100)
                index += 1
            }
            let full = Fixtures.sample(extras: filler)
            let room = ResultLine.maximumLength - full.line.utf8.count - " x_p=".utf8.count
            #expect(room > 0 && room <= 128)
            let atLimit = try full.adding(extras: ["p": String(repeating: "z", count: room)])
            #expect(atLimit.line.utf8.count == ResultLine.maximumLength)
            #expect(throws: MeterError.lineTooLong(length: ResultLine.maximumLength + 1, maximum: ResultLine.maximumLength)) {
                try full.adding(extras: ["p": String(repeating: "z", count: room + 1)])
            }
        }

        @Test("Run.finish documents and applies the same rule: a value with a space is refused")
        func finishRefusesSpace() throws {
            let run = try Run.begin()
            #expect(throws: MeterError.self) { try run.finish(name: "n", outcome: .ok, extras: ["codec": "aac "]) }
            #expect(throws: MeterError.self) { try Run.validate(extras: ["codec": "aac "]) }
            #expect(throws: Never.self) { try Run.validate(extras: ["codec": "aac"]) }
        }

        // MARK: TimeReference first class

        @Test("TimeReference.extras has the two keys with decimal values")
        func referenceExtras() {
            #expect(Self.reference(12, 345).extras == ["ref_before_ns": "12", "ref_after_ns": "345"])
            #expect(Self.reference(0, UInt64.max).extras["ref_after_ns"] == "18446744073709551615")
        }

        @Test("A reference round-trips through a measurement, its line and a parse")
        func referenceRoundTrip() throws {
            let reference = Self.reference(25_000_000, 26_500_000)
            let measurement = try Fixtures.sample(extras: ["fuel": "1"]).adding(extras: reference.extras)
            #expect(measurement.line.contains(" x_ref_before_ns=25000000"))
            #expect(measurement.line.contains(" x_ref_after_ns=26500000"))
            #expect(measurement.timeReference == reference)
            #expect(TimeReference(from: measurement) == reference)
            let parsed = try ResultLine.parse(measurement.line)
            #expect(parsed.timeReference == reference)
        }

        @Test("TimeReference(from:) is nil when a key is absent or a value is not a decimal UInt64")
        func referenceNilWhenAbsentOrMalformed() {
            #expect(TimeReference(from: Fixtures.sample(extras: [:])) == nil)
            #expect(Fixtures.sample(extras: [:]).timeReference == nil)
            #expect(TimeReference(from: Fixtures.sample(extras: ["ref_before_ns": "5"])) == nil)
            #expect(TimeReference(from: Fixtures.sample(extras: ["ref_after_ns": "5"])) == nil)
            for bad in ["abc", "-1", "+5", "1.5", "0x10", "18446744073709551616", "5e3"] {
                let extras = ["ref_before_ns": bad, "ref_after_ns": "5"]
                #expect(TimeReference(from: Fixtures.sample(extras: extras)) == nil, "before=\(bad)")
                let flipped = ["ref_before_ns": "5", "ref_after_ns": bad]
                #expect(TimeReference(from: Fixtures.sample(extras: flipped)) == nil, "after=\(bad)")
            }
        }

        // MARK: Per-run references

        @Test("With no reference argument, the run with the SMALLEST observed/own-reference ratio decides, reported with its own reference")
        func perRunDecidingRun() throws {
            // ratios: 5.0, 12000/4000 = 3.0, 9.0, 50000/8000 = 6.25. The second run decides; neither the smallest raw time (9000) nor the largest reference (8000) does.
            let runs = [
                try Self.run(cpu: 10_000, reference: Self.reference(1_000, 2_000)),
                try Self.run(cpu: 12_000, reference: Self.reference(4_000, 3_000)),
                try Self.run(cpu: 9_000, reference: Self.reference(1_000, 900)),
                try Self.run(cpu: 50_000, reference: Self.reference(8_000, 7_000)),
            ]
            let verdict = Self.cpuRelative.evaluate(runs)
            let finding = try #require(verdict.findings.first)
            #expect(verdict.findings.count == 1)
            #expect(finding.minimum == 12_000)
            #expect(finding.limit == 14_000)
            #expect(finding.reference == 4_000)
            let ratio = try #require(finding.ratio)
            #expect(abs(ratio - 3.5) < 1e-12)
            #expect(finding.runValues == [10_000, 12_000, 9_000, 50_000])
            #expect(finding.status == .within(headroom: 2_000))
            #expect(verdict.passed)

            let tight = Budget(
                id: "t", ceilings: [], relativeCeilings: [RelativeCeiling(quantity: .cpuTime, ratio: 2.9, configuration: .release)])
            let failed = tight.evaluate(runs)
            #expect(failed.findings.first?.limit == 11_600)
            #expect(failed.findings.first?.minimum == 12_000)
            #expect(failed.findings.first?.status == .exceeded(by: 400))
            #expect(!failed.passed)
        }

        @Test("A single run behaves as the explicit reference does")
        func perRunMatchesExplicitForOneRun() throws {
            let reference = Self.reference(1_000, 4_000)
            let run = try Self.run(cpu: 12_000, reference: reference)
            #expect(Self.cpuRelative.evaluate([run]) == Self.cpuRelative.evaluate([run], reference: reference))
        }

        @Test("An explicit reference wins over the embedded ones, exactly as before")
        func explicitWins() throws {
            let runs = [
                try Self.run(cpu: 12_000, reference: Self.reference(4_000, 4_000)),
                try Self.run(cpu: 30_000, reference: Self.reference(100, 100)),
            ]
            let explicit = Self.reference(10_000, 10_000)
            let verdict = Self.cpuRelative.evaluate(runs, reference: explicit)
            #expect(verdict.findings.first?.reference == 10_000)
            #expect(verdict.findings.first?.limit == 35_000)
            #expect(verdict.findings.first?.minimum == 12_000)
        }

        @Test("A bound run without an embedded reference makes the quantity notMeasured, never silently skipped")
        func missingEmbeddedReference() throws {
            let runs = [
                try Self.run(cpu: 12_000, reference: Self.reference(4_000, 4_000)),
                try Self.run(cpu: 1_000, reference: nil),
            ]
            let verdict = Self.cpuRelative.evaluate(runs)
            #expect(verdict.findings.isEmpty)
            #expect(verdict.notMeasured == [.cpuTime])
            #expect(!verdict.passed)
            // Malformed counts as absent.
            let malformed = try Self.run(cpu: 1_000, reference: nil).adding(extras: ["ref_before_ns": "x", "ref_after_ns": "5"])
            #expect(Self.cpuRelative.evaluate([malformed]).notMeasured == [.cpuTime])
        }

        @Test("Runs of the other configuration do not need an embedded reference")
        func otherConfigurationIgnored() throws {
            let runs = [
                try Self.run(cpu: 12_000, reference: Self.reference(4_000, 4_000)),
                try Self.run(cpu: 1, reference: nil, configuration: .debug),
            ]
            let verdict = Self.cpuRelative.evaluate(runs)
            #expect(verdict.notMeasured.isEmpty)
            #expect(verdict.passed)
        }

        @Test("An embedded reference of 0 ns is invalid, not a pass")
        func zeroEmbeddedReference() throws {
            let runs = [try Self.run(cpu: 12_000, reference: Self.reference(0, 0))]
            let verdict = Self.cpuRelative.evaluate(runs)
            guard case .invalid = verdict.findings.first?.status else {
                Issue.record("a zero embedded reference must be invalid")
                return
            }
            #expect(!verdict.passed)
        }

        @Test("A failed run is still a problem under per-run references")
        func failedRunStillProblem() throws {
            let failing = Fixtures.run(peak: 1_001, cpu: 1, outcome: .failure)
            let runs = [try Self.run(cpu: 12_000, reference: Self.reference(4_000, 4_000)), failing]
            #expect(!Self.cpuRelative.evaluate(runs).passed)
        }
    }
}

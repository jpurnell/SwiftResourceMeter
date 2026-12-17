import Foundation
import SwiftDeterminism
import Testing
@testable import SwiftResourceMeter

extension AllTests {
    @Suite("Budget evaluation")
    struct BudgetTests {
        /// Five runs whose `delta` values are exactly `deltas` (baseline 1000, so peak = 1000 + delta).
        static func runs(_ deltas: [UInt64], configuration: BuildConfiguration = .release) -> [ResourceMeasurement] {
            deltas.map { Fixtures.run(configuration: configuration, baseline: 1_000, peak: 1_000 + $0) }
        }

        static func budget(limit: UInt64, configuration: BuildConfiguration = .release, quantity: Quantity = .delta) -> Budget {
            Budget(id: "t", ceilings: [Ceiling(quantity: quantity, limit: limit, configuration: configuration)])
        }

        // MARK: The minimum decides

        @Test("The MINIMUM of the runs is compared with the ceiling, with exact integer headroom")
        func minimumDecides() {
            let verdict = Self.budget(limit: 45).evaluate(Self.runs([50, 41, 47, 90, 43]))
            #expect(verdict.passed)
            #expect(verdict.findings.count == 1)
            #expect(verdict.findings.first?.minimum == 41)
            #expect(verdict.findings.first?.status == .within(headroom: 4))
            #expect(verdict.findings.first?.runValues == [50, 41, 47, 90, 43])
            #expect(verdict.findings.first?.limit == 45)
            #expect(verdict.notMeasured.isEmpty)
        }

        @Test("Seeded noisy sets: one quiet run decides, so the median or maximum would have failed what the minimum passes")
        func minimumNotMedianOrMaximum() {
            var generator = SplitMix64(seed: 0xB0D6_0001)
            for trial in 0..<200 {
                let limit = UInt64.random(in: 100_000...50_000_000, using: &generator)
                let headroom = UInt64.random(in: 1...1_000, using: &generator)
                var deltas = (0..<4).map { _ in limit + UInt64.random(in: 1...10_000, using: &generator) }
                deltas.insert(limit - headroom, at: Int.random(in: 0...4, using: &generator))
                let verdict = Self.budget(limit: limit).evaluate(Self.runs(deltas))
                #expect(verdict.passed, "trial \(trial): deltas \(deltas) limit \(limit)")
                #expect(verdict.findings.first?.status == .within(headroom: headroom), "trial \(trial)")
                #expect(verdict.findings.first?.minimum == limit - headroom, "trial \(trial)")
            }
        }

        @Test("A minimum above the ceiling is exceeded by exactly the difference; at the ceiling it passes with zero headroom")
        func exceededAndBoundary() {
            let over = Self.budget(limit: 45).evaluate(Self.runs([60, 70, 61]))
            #expect(!over.passed)
            #expect(over.findings.first?.status == .exceeded(by: 15))
            let exact = Self.budget(limit: 45).evaluate(Self.runs([45, 80]))
            #expect(exact.passed)
            #expect(exact.findings.first?.status == .within(headroom: 0))
            let justOver = Self.budget(limit: 45).evaluate(Self.runs([46]))
            #expect(!justOver.passed)
            #expect(justOver.findings.first?.status == .exceeded(by: 1))
        }

        @Test("Headroom is integer arithmetic: no precision is lost at the top of the 64-bit range")
        func headroomIsExactAtLargeValues() {
            let verdict = Self.budget(limit: UInt64.max).evaluate(Self.runs([1]))
            #expect(verdict.findings.first?.status == .within(headroom: UInt64.max - 1))
            let big = UInt64.max - 1_000
            let run = Fixtures.run(baseline: 0, peak: big)
            let tight = Self.budget(limit: big - 1).evaluate([run])
            #expect(tight.findings.first?.status == .exceeded(by: 1))
        }

        // MARK: Configurations

        @Test("A ceiling for the other configuration is ignored, even one the runs would badly violate")
        func otherConfigurationIgnored() {
            let budget = Budget(id: "t", ceilings: [
                Ceiling(quantity: .delta, limit: 1, configuration: .debug),
                Ceiling(quantity: .delta, limit: 100, configuration: .release),
            ])
            let verdict = budget.evaluate(Self.runs([50, 60]))
            #expect(verdict.passed)
            #expect(verdict.findings.count == 1)
            #expect(verdict.findings.first?.configuration == .release)
            let debug = budget.evaluate(Self.runs([50, 60], configuration: .debug))
            #expect(!debug.passed)
            #expect(debug.findings.count == 1)
            #expect(debug.findings.first?.configuration == .debug)
            #expect(debug.findings.first?.status == .exceeded(by: 49))
        }

        @Test("Runs of the other configuration do not enter a ceiling's minimum")
        func otherConfigurationRunsIgnored() {
            let mixed = Self.runs([100]) + Self.runs([5], configuration: .debug)
            let verdict = Self.budget(limit: 50).evaluate(mixed)
            #expect(verdict.findings.first?.minimum == 100)
            #expect(verdict.findings.first?.status == .exceeded(by: 50))
        }

        @Test("With no ceiling for the runs' configuration nothing is asserted, and that is a failed verdict, never a pass")
        func nothingApplicable() {
            let verdict = Self.budget(limit: 1, configuration: .debug).evaluate(Self.runs([500]))
            #expect(verdict.findings.isEmpty)
            #expect(!verdict.passed)
            #expect(verdict.description.contains("NOT ASSERTED"))
            #expect(verdict.description.contains("FAILED"))
        }

        // MARK: Never a pass without a number

        @Test("A runDelta ceiling with no built mark is notMeasured and the verdict does not pass")
        func runDeltaWithoutBuiltMark() {
            let verdict = Self.budget(limit: 1_000_000, quantity: .runDelta).evaluate(Self.runs([10, 20]))
            #expect(!verdict.passed)
            #expect(verdict.notMeasured == [.runDelta])
            #expect(verdict.findings.isEmpty)
            #expect(verdict.description.contains("runDelta"))
        }

        @Test("A runDelta ceiling with a built mark is measured as peak - built")
        func runDeltaWithBuiltMark() {
            let run = Fixtures.run(baseline: 1_000, built: 4_000, peak: 4_300)
            let verdict = Self.budget(limit: 400, quantity: .runDelta).evaluate([run])
            #expect(verdict.passed)
            #expect(verdict.findings.first?.minimum == 300)
            #expect(verdict.findings.first?.status == .within(headroom: 100))
        }

        @Test("A peak below its baseline is an invalid finding, never a wrapped value and never a pass")
        func peakBelowBaselineIsInvalid() {
            let run = Fixtures.run(baseline: 2_000, peak: 1_999)
            let verdict = Self.budget(limit: UInt64.max).evaluate([run])
            #expect(!verdict.passed)
            guard case .invalid(let reason)? = verdict.findings.first?.status else {
                Issue.record("expected an invalid finding, got \(String(describing: verdict.findings.first?.status))")
                return
            }
            #expect(reason.contains("1999") && reason.contains("2000"))
            #expect(verdict.findings.first?.minimum == nil)
        }

        @Test("A built mark after the peak makes a runDelta finding invalid")
        func builtAfterPeakIsInvalid() {
            let run = Fixtures.run(baseline: 1_000, built: 9_000, peak: 5_000)
            let verdict = Self.budget(limit: UInt64.max, quantity: .runDelta).evaluate([run])
            #expect(!verdict.passed)
            guard case .invalid? = verdict.findings.first?.status else {
                Issue.record("expected an invalid finding")
                return
            }
        }

        @Test("A run whose outcome is failure never passes a verdict, however small its numbers")
        func failureOutcome() {
            let runs = Self.runs([10, 20]) + [Fixtures.run(peak: 1_001, outcome: .failure)]
            let verdict = Self.budget(limit: 1_000).evaluate(runs)
            #expect(!verdict.passed)
            #expect(verdict.problems.count == 1)
            #expect(verdict.problems.first?.contains("run 2") == true)
            #expect(verdict.findings.first?.runValues == [10, 20])
        }

        @Test("No runs at all is a failed verdict that says why")
        func noRuns() {
            let verdict = Self.budget(limit: 1_000).evaluate([])
            #expect(!verdict.passed)
            #expect(verdict.problems == ["no runs were measured"])
        }

        // MARK: Time ceilings

        @Test("Absolute time ceilings use the same minimum: cpuTime and wallTime in nanoseconds")
        func absoluteTime() {
            let runs = [Fixtures.run(peak: 1_001, cpu: 900, wall: 5_000), Fixtures.run(peak: 1_001, cpu: 700, wall: 4_000)]
            let budget = Budget(id: "t", ceilings: [
                Ceiling(quantity: .cpuTime, limit: 750, configuration: .release),
                Ceiling(quantity: .wallTime, limit: 3_999, configuration: .release),
            ])
            let verdict = budget.evaluate(runs)
            #expect(!verdict.passed)
            #expect(verdict.findings.map(\.status) == [.within(headroom: 50), .exceeded(by: 1)])
        }

        @Test("A relative ceiling compares the minimum with the LARGER of the reference measured before and after")
        func relativeUsesLargerReference() {
            let budget = Budget(id: "t", ceilings: [], relativeCeilings: [RelativeCeiling(quantity: .cpuTime, ratio: 3.0, configuration: .release)])
            let reference = TimeReference(beforeNanoseconds: 1_000, afterNanoseconds: 4_000)
            let pass = budget.evaluate([Fixtures.run(peak: 1_001, cpu: 12_000)], reference: reference)
            #expect(pass.passed)
            #expect(pass.findings.first?.limit == 12_000)
            #expect(pass.findings.first?.status == .within(headroom: 0))
            #expect(pass.findings.first?.reference == 4_000)
            let fail = budget.evaluate([Fixtures.run(peak: 1_001, cpu: 12_001)], reference: reference)
            #expect(!fail.passed)
            #expect(fail.findings.first?.status == .exceeded(by: 1))
            let swapped = budget.evaluate([Fixtures.run(peak: 1_001, cpu: 12_001)], reference: TimeReference(beforeNanoseconds: 4_000, afterNanoseconds: 1_000))
            #expect(swapped.findings.first?.status == .exceeded(by: 1))
        }

        @Test("A relative ceiling without a reference is notMeasured, a zero reference or a byte quantity is invalid")
        func relativeEdges() {
            let budget = Budget(id: "t", ceilings: [], relativeCeilings: [RelativeCeiling(quantity: .wallTime, ratio: 2.0, configuration: .release)])
            let none = budget.evaluate([Fixtures.run(peak: 1_001)])
            #expect(!none.passed)
            #expect(none.notMeasured == [.wallTime])
            let zero = budget.evaluate([Fixtures.run(peak: 1_001)], reference: TimeReference(beforeNanoseconds: 0, afterNanoseconds: 0))
            guard case .invalid? = zero.findings.first?.status else {
                Issue.record("a zero reference must be invalid")
                return
            }
            #expect(!zero.passed)
            let bytes = Budget(id: "t", ceilings: [], relativeCeilings: [RelativeCeiling(quantity: .delta, ratio: 2.0, configuration: .release)])
            let wrong = bytes.evaluate([Fixtures.run(peak: 1_001)], reference: TimeReference(beforeNanoseconds: 5, afterNanoseconds: 5))
            guard case .invalid? = wrong.findings.first?.status else {
                Issue.record("a relative ceiling on a byte quantity must be invalid")
                return
            }
            for ratio in [0.0, -1.0, Double.nan, Double.infinity, 1e30] {
                let odd = Budget(id: "t", ceilings: [], relativeCeilings: [RelativeCeiling(quantity: .cpuTime, ratio: ratio, configuration: .release)])
                let verdict = odd.evaluate([Fixtures.run(peak: 1_001)], reference: TimeReference(beforeNanoseconds: 1_000_000_000, afterNanoseconds: 5))
                guard case .invalid? = verdict.findings.first?.status else {
                    Issue.record("ratio \(ratio) must be invalid")
                    continue
                }
                #expect(!verdict.passed)
            }
        }

        // MARK: Text and Codable

        @Test("The verdict text carries every number: limit, minimum, headroom and each run's value")
        func descriptionCarriesNumbers() {
            let verdict = Self.budget(limit: 45_000_123).evaluate(Self.runs([50_000_001, 41_000_007, 47_000_009]))
            let text = verdict.description
            for number in ["45000123", "41000007", "50000001", "47000009", "4000116"] {
                #expect(text.contains(number), "missing \(number) in: \(text)")
            }
            #expect(text.contains("delta"))
            #expect(text.contains("release"))
        }

        @Test("Budget and Ceiling round-trip through JSON")
        func codable() throws {
            let budget = Budget(
                id: "extraction.realistic-8mib",
                ceilings: [Ceiling(quantity: .runDelta, limit: 40_000_000, configuration: .release)],
                relativeCeilings: [RelativeCeiling(quantity: .cpuTime, ratio: 8.5, configuration: .release)])
            let decoded = try JSONDecoder().decode(Budget.self, from: JSONEncoder().encode(budget))
            #expect(decoded == budget)
        }
    }

    @Suite("TimeReference")
    struct TimeReferenceTests {
        @Test("The fixed workload equals values computed independently (Python xorshift64 reference)")
        func workMatchesIndependentReference() {
            #expect(TimeReference.work(steps: 1_000, seed: 1) == 11_424_263_524_947_666_213)
            #expect(TimeReference.work(steps: 1_000, seed: 0x2545_F491_4F6C_DD1D) == 9_387_287_988_735_234_595)
            #expect(TimeReference.work(steps: 1, seed: 1) == 1_082_269_811)
            #expect(TimeReference.work(steps: 0, seed: 5) == 5)
        }

        @Test("The reference is the larger of the two readings")
        func largerOfTwo() {
            #expect(TimeReference(beforeNanoseconds: 7, afterNanoseconds: 9).nanoseconds == 9)
            #expect(TimeReference(beforeNanoseconds: 9, afterNanoseconds: 7).nanoseconds == 9)
        }

        @Test("measure() reports a positive duration; bracket() returns the operation's value with both readings positive")
        func measureAndBracket() {
            #expect(TimeReference.measure(runs: 2) > .zero)
            let result = TimeReference.bracket(runs: 2) { TimeReference.work(steps: 1_000, seed: 1) }
            #expect(result.value == 11_424_263_524_947_666_213)
            #expect(result.reference.beforeNanoseconds > 0)
            #expect(result.reference.afterNanoseconds > 0)
        }

        @Test("A fixed workload five times larger takes about five times the reference: the ratio ceiling can tell")
        func relativeCeilingSeparatesFiveTimesSlower() {
            // Generous bounds (noted): thread CPU time, minimum of three, ratio 5 expected; the two cases only need to fall on
            // opposite sides of 2.5, which a 2x error in either direction does not cross.
            let steps = TimeReference.stepsPerRun
            let (_, reference) = TimeReference.bracket(runs: 3) { TimeReference.work(steps: steps, seed: 7) }
            func minimumCPU(steps count: Int) -> UInt64 {
                (0..<3).map { _ in
                    let start = TimeReference.threadCPUNanoseconds()
                    _ = TimeReference.work(steps: count, seed: 7)
                    return TimeReference.threadCPUNanoseconds() &- start
                }.min() ?? 0
            }
            let same = minimumCPU(steps: steps)
            let slower = minimumCPU(steps: steps * 5)
            let ceiling = Budget(id: "t", ceilings: [], relativeCeilings: [RelativeCeiling(quantity: .cpuTime, ratio: 2.5, configuration: .release)])
            let fast = ceiling.evaluate([Fixtures.run(peak: 1_001, cpu: same)], reference: reference)
            let slow = ceiling.evaluate([Fixtures.run(peak: 1_001, cpu: slower)], reference: reference)
            #expect(fast.passed, "\(fast)")
            #expect(!slow.passed, "\(slow)")
        }
    }
}

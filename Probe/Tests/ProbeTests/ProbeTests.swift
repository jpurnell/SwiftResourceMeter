import Foundation
import SwiftResourceMeter
import SwiftResourceMeterRunner
import Testing

#if os(macOS) || os(Linux)

private final class Anchor {}

private let mebibyte: UInt64 = 1_048_576

/// The self-test band for 64 MiB the design proposal fixes: the allocation, and the allocation plus 5%.
private let band64 = (UInt64(64) * mebibyte - mebibyte) ... UInt64(70_464_307)

private func runner() throws -> ProbeRunner {
    ProbeRunner(executable: try ProbeRunner.locate("meter-selftest", anchors: ProbeLocator.anchors(for: Anchor.self)), timeout: .seconds(120))
}

private func millisecondsToNanoseconds(_ milliseconds: UInt64) -> UInt64 { milliseconds * 1_000_000 }

/// Everything here runs the probe in a REAL fresh child process. The root package's tests cannot: they run inside a test runner
/// whose own peak and threads pollute every in-process reading.
@Suite("meter-selftest in a fresh process", .serialized)
struct ProbeTests {
    @Test("The 64 MiB self-test's delta lands in [66,060,288, 70,464,307] and its line parses back to an equal measurement")
    func selfTestBand() throws {
        let measurement = try runner().run(["--selftest-allocate", "64"])
        let delta = try measurement.delta()
        print("SELFTEST 64 MiB \(measurement.metric) \(measurement.configuration.rawValue) delta \(delta) xcheck \(String(describing: measurement.crossCheck))")
        #expect(band64.contains(delta), "allocated and touched \(64 * mebibyte) bytes; the meter read \(delta); expected within \(band64). \(measurement.line)")
        #expect(measurement.name == "allocate-64mib")
        #expect(measurement.outcome == .ok)
        #expect(measurement.extras["checksum"] != nil)
        #expect(try ResultLine.parse(measurement.line) == measurement)
        #expect(measurement.metric == (measurement.os == "linux" ? "VmHWM" : "ru_maxrss"))
    }

    @Test("verifyMeter accepts the real self-test, so a probe's meter is checked in one call")
    func verifyMeterOnTheRealProbe() throws {
        try runner().verifyMeter(mebibytes: 64, tolerance: 0.05)
        try runner().verifyMeter(mebibytes: 16, tolerance: 0.1)
    }

    @Test("The meter's slope is right: 48 MiB more allocated reads as 48 MiB more growth")
    func slope() throws {
        let small = try runner().run(["--selftest-allocate", "16"]).delta()
        let large = try runner().run(["--selftest-allocate", "64"]).delta()
        let slack = UInt64(3) * mebibyte
        #expect(large > small)
        #expect(large - small + slack >= UInt64(48) * mebibyte, "16 MiB read \(small), 64 MiB read \(large)")
        #expect(large - small <= UInt64(48) * mebibyte + slack, "16 MiB read \(small), 64 MiB read \(large)")
    }

    @Test("CPU time does not exceed wall time for a single-thread spin: the strict form an in-process test cannot assert")
    func cpuNotAboveWall() throws {
        let measurement = try runner().run(["--spin", "300"])
        print("SPIN cpu \(measurement.cpuNanoseconds) wall \(measurement.wallNanoseconds)")
        #expect(measurement.cpuNanoseconds <= measurement.wallNanoseconds, "cpu \(measurement.cpuNanoseconds) ns exceeds wall \(measurement.wallNanoseconds) ns")
        #expect(measurement.wallNanoseconds >= millisecondsToNanoseconds(300), "the spin ran for \(measurement.wallNanoseconds) ns, under its 300 ms")
        #expect(measurement.cpuNanoseconds > 0, "a spin that used no CPU was not a spin")
    }

    @Test("A 200 ms sleep has wall time of at least 200 ms and CPU time under 50 ms")
    func sleepIsWallNotCPU() throws {
        let measurement = try runner().run(["--sleep", "200"])
        print("SLEEP cpu \(measurement.cpuNanoseconds) wall \(measurement.wallNanoseconds)")
        #expect(measurement.wallNanoseconds >= millisecondsToNanoseconds(200), "wall \(measurement.wallNanoseconds) ns")
        #expect(measurement.cpuNanoseconds < millisecondsToNanoseconds(50), "cpu \(measurement.cpuNanoseconds) ns")
    }

    @Test("Five fresh runs: the minimum passes a generous ceiling and fails a ceiling of one byte")
    func budgetOnFreshRuns() throws {
        let runs = try runner().runSet(["--selftest-allocate", "64"], runs: 5)
        #expect(runs.count == 5)
        let configuration = try #require(runs.first).configuration
        let deltas = try runs.map { try $0.delta() }
        print("FIVE RUNS \(configuration.rawValue) deltas \(deltas)")
        let generous = Budget(id: "probe.generous", ceilings: [Ceiling(quantity: .delta, limit: 128 * mebibyte, configuration: configuration)])
        let impossible = Budget(id: "probe.one-byte", ceilings: [Ceiling(quantity: .delta, limit: 1, configuration: configuration)])
        let passing = generous.evaluate(runs)
        let failing = impossible.evaluate(runs)
        #expect(passing.passed, "\(passing)")
        #expect(!failing.passed, "\(failing)")
        #expect(failing.findings.first?.minimum == deltas.min(), "the verdict must report the minimum of the runs: \(failing)")
    }

    @Test("The declared budget in Examples/resource-budget.json, read as data, passes on five fresh runs of the probe it names")
    func declaredBudgetEndToEnd() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/resource-budget.json")
        let inventory = try BudgetInventory.load(file)
        let budget = try #require(inventory.budget(id: "meter-selftest.allocate-64mib"), "the example declares no such budget")
        let runs = try runner().runSet(["--selftest-allocate", "64"], runs: 5)
        let verdict = budget.evaluate(runs)
        print("DECLARED \(verdict)")
        #expect(verdict.passed, "\(verdict)")
        #expect(!verdict.findings.isEmpty, "a verdict that asserted nothing has not passed")
    }

    @Test("A larger runner does not shrink the child's delta: inherited peak must not contaminate a fresh process")
    func largerRunnerDoesNotContaminate() throws {
        // Raise this process's own peak well above the 64 MiB the child will allocate, then release it. On Linux ru_maxrss is
        // inherited across exec, so a probe that read it would see a delta near zero; VmHWM is per address space and must not.
        do {
            let ballast = [UInt8](repeating: 0xC3, count: 512 * Int(mebibyte))
            #expect(ballast.last == 0xC3)
        }
        let measurement = try runner().run(["--selftest-allocate", "64"])
        let delta = try measurement.delta()
        print("CONTAMINATION \(measurement.os) metric \(measurement.metric) inherited \(measurement.inheritedBytes) delta \(delta)")
        #expect(band64.contains(delta), "after this process peaked at 512 MiB the 64 MiB self-test read \(delta); expected within \(band64). \(measurement.line)")
    }

    @Test("A usage error is exit status 2 and fails the run with the probe's message; it is never a measurement")
    func usageErrors() throws {
        for arguments in [["--bogus"], ["--spin"], ["--spin", "abc"], ["--selftest-allocate", "0"], ["--sleep", "-5"], []] {
            let error = try #require(thrownError { _ = try runner().run(arguments) }, "arguments \(arguments) were accepted")
            guard case .exitedNonZero(let status, let output) = error else {
                Issue.record("arguments \(arguments): expected exitedNonZero, got \(error)")
                continue
            }
            #expect(status == 2, "arguments \(arguments): status \(status)")
            #expect(output.contains("meter-selftest"), "the usage message names the program: \(output)")
        }
    }
}

private func thrownError(_ body: () throws -> Void) -> ProbeError? {
    do {
        try body()
        return nil
    } catch let error as ProbeError {
        return error
    } catch {
        return .launchFailed("\(error)")
    }
}

#endif

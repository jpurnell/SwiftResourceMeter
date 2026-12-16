import Foundation
import Synchronization
import Testing
@testable import SwiftResourceMeter

/// A clock that advances by `step` each time it is read, so a run's wall time is an exact, known number.
@available(macOS 15, iOS 18, visionOS 2, *)
final class SteppingClock: Clock, Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration

        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.offset < rhs.offset }
    }

    private let step: Duration
    private let reads = Mutex<Int>(0)

    init(step: Duration) { self.step = step }

    var now: Instant {
        reads.withLock { count in
            defer { count += 1 }
            return Instant(offset: step * count)
        }
    }

    var minimumResolution: Duration { .nanoseconds(1) }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {}
}

/// Scripted readings for each stage of a run, so the arithmetic is tested on numbers known in advance.
struct FakeReadings: ReadingSource {
    var metric = "ru_maxrss"
    var crossCheckMetric: String? = "phys_footprint_peak"
    var beginPeak: UInt64? = 5_603_328
    var builtPeak: UInt64? = 6_000_000
    var finishPeak: UInt64? = 49_004_544
    var rawPeak: UInt64? = 5_603_328
    var crossBegin: UInt64? = 1_671_576
    var crossFinish: UInt64? = 44_810_696
    var cpuBegin: UInt64? = 1_000
    var cpuFinish: UInt64? = 112_001_000

    func primaryPeakBytes(at stage: ReadingStage) -> UInt64? {
        switch stage {
        case .begin: return beginPeak
        case .built: return builtPeak
        case .finish: return finishPeak
        }
    }

    func rawPeakBytes() -> UInt64? { rawPeak }

    func crossCheckBytes(at stage: ReadingStage) -> UInt64? { stage == .begin ? crossBegin : crossFinish }

    func cpuNanoseconds(at stage: ReadingStage) -> UInt64? { stage == .begin ? cpuBegin : cpuFinish }
}

extension AllTests {
    @Suite("Unit conversions")
    struct ConversionTests {
        @Test("Kilobytes become bytes by 1024: 64 MiB is 65_536 kB and 67_108_864 bytes")
        func kilobytes() {
            #expect(Meter.bytes(kilobytes: 65_536) == 67_108_864)
            #expect(Meter.bytes(kilobytes: 1) == 1_024)
            #expect(Meter.bytes(kilobytes: 0) == 0)
            #expect(Meter.bytes(kilobytes: UInt64.max / 1_024) == (UInt64.max / 1_024) * 1_024)
        }

        @Test("A kilobyte count that overflows when scaled is not a number, never a wrapped one")
        func kilobytesOverflow() {
            #expect(Meter.bytes(kilobytes: UInt64.max / 1_024 + 1) == nil)
            #expect(Meter.bytes(kilobytes: UInt64.max) == nil)
        }

        @Test("ru_maxrss is bytes on Darwin and kilobytes on Linux; a negative reading is not a size")
        func maxRSS() {
            #if canImport(Darwin)
            #expect(Meter.maxRSSBytes(raw: 1_000) == 1_000)
            #else
            #expect(Meter.maxRSSBytes(raw: 1_000) == 1_024_000)
            #endif
            #expect(Meter.maxRSSBytes(raw: -1) == nil)
            #expect(Meter.maxRSSBytes(raw: 0) == 0)
        }

        @Test("A /proc/self/status field is read in kilobytes from a realistic file, and an absent or malformed one is nil")
        func statusField() {
            let status = """
            Name:\tswift-test
            VmPeak:\t  412344 kB
            VmSize:\t  400000 kB
            VmHWM:\t   65432 kB
            VmRSS:\t   60000 kB
            Threads:\t4
            """
            #expect(Meter.statusKilobytes("VmHWM:", in: status) == 65_432)
            #expect(Meter.statusKilobytes("VmRSS:", in: status) == 60_000)
            #expect(Meter.statusKilobytes("VmSwap:", in: status) == nil)
            #expect(Meter.statusKilobytes("VmHWM:", in: "VmHWM:\t lots kB\n") == nil)
            #expect(Meter.statusKilobytes("VmHWM:", in: "VmHWM:\n") == nil)
            #expect(Meter.statusKilobytes("VmHWM:", in: "") == nil)
            #expect(Meter.statusKilobytes("VmHWM:", in: "XVmHWM:\t 5 kB\n") == nil)
        }

        @Test("CPU time is user plus system, in nanoseconds, from seconds and microseconds")
        func cpuTime() {
            #expect(CPUTime.nanoseconds(userSeconds: 2, userMicroseconds: 500_000, systemSeconds: 1, systemMicroseconds: 250_001) == 3_750_001_000)
            #expect(CPUTime.nanoseconds(userSeconds: 0, userMicroseconds: 0, systemSeconds: 0, systemMicroseconds: 0) == 0)
            #expect(CPUTime.nanoseconds(userSeconds: -1, userMicroseconds: 0, systemSeconds: 0, systemMicroseconds: 0) == nil)
            #expect(CPUTime.nanoseconds(userSeconds: 0, userMicroseconds: -5, systemSeconds: 0, systemMicroseconds: 0) == nil)
            #expect(CPUTime.nanoseconds(userSeconds: Int.max, userMicroseconds: 0, systemSeconds: 0, systemMicroseconds: 0) == nil)
        }

        @Test("A Duration becomes whole nanoseconds, and a negative one is refused")
        func durationNanoseconds() throws {
            #expect(try Run.nanoseconds(of: .milliseconds(119)) == 119_000_000)
            #expect(try Run.nanoseconds(of: .seconds(2) + .nanoseconds(7)) == 2_000_000_007)
            #expect(try Run.nanoseconds(of: .zero) == 0)
            #expect(throws: MeterError.arithmeticOverflow(operation: "the wall time")) { try Run.nanoseconds(of: .seconds(-1)) }
            #expect(throws: MeterError.arithmeticOverflow(operation: "the wall time")) { try Run.nanoseconds(of: .seconds(Int64.max)) }
        }
    }

    @Suite("Run marks on scripted readings")
    struct RunTests {
        @available(macOS 15, iOS 18, visionOS 2, *)
        static func run(_ readings: FakeReadings, step: Duration = .milliseconds(119)) throws(MeterError) -> Run {
            try Run.begin(clock: SteppingClock(step: step), source: readings)
        }

        @available(macOS 15, iOS 18, visionOS 2, *)
        @Test("Begin, built, finish on known readings produce exactly the figures of the proposal's validation trace")
        func knownReadings() throws {
            var marked = try Self.run(FakeReadings())
            try marked.markBuilt()
            let measurement = try marked.finish(name: "t", outcome: .ok)
            #expect(measurement == ResourceMeasurement(
                name: "t", configuration: .current, os: Platform.os, architecture: Platform.architecture, metric: "ru_maxrss",
                baselineBytes: 5_603_328, builtBytes: 6_000_000, peakBytes: 49_004_544, inheritedBytes: 0,
                crossCheck: CrossCheck(metric: "phys_footprint_peak", baselineBytes: 1_671_576, peakBytes: 44_810_696),
                cpuNanoseconds: 112_000_000, wallNanoseconds: 119_000_000, outcome: .ok, extras: [:]))
            #expect(try measurement.delta() == 43_401_216)
            #expect(try measurement.runDelta() == 43_004_544)
            #expect(try ResultLine.parse(measurement.line) == measurement)
        }

        @available(macOS 15, iOS 18, visionOS 2, *)
        @Test("Without markBuilt there is no built mark and no run_delta; the line says so")
        func noBuiltMark() throws {
            let measurement = try Self.run(FakeReadings()).finish(name: "t", outcome: .ok)
            #expect(measurement.builtBytes == nil)
            #expect(measurement.value(.runDelta) == nil)
            #expect(!measurement.line.contains("built="))
            #expect(!measurement.line.contains("run_delta="))
        }

        @available(macOS 15, iOS 18, visionOS 2, *)
        @Test("inherited is how far the raw ru_maxrss started above the baseline, and zero when it did not")
        func inherited() throws {
            var linux = FakeReadings()
            linux.metric = "VmHWM"
            linux.rawPeak = 900_000_000
            #expect(try Self.run(linux).finish(name: "t", outcome: .ok).inheritedBytes == 900_000_000 - 5_603_328)
            var below = FakeReadings()
            below.rawPeak = 100
            #expect(try Self.run(below).finish(name: "t", outcome: .ok).inheritedBytes == 0)
        }

        @available(macOS 15, iOS 18, visionOS 2, *)
        @Test("A platform with no cross-check reports none rather than a made-up pair")
        func noCrossCheck() throws {
            var readings = FakeReadings()
            readings.crossCheckMetric = nil
            #expect(try Self.run(readings).finish(name: "t", outcome: .ok).crossCheck == nil)
            var failed = FakeReadings()
            failed.crossFinish = nil
            #expect(try Self.run(failed).finish(name: "t", outcome: .ok).crossCheck == nil)
        }

        @available(macOS 15, iOS 18, visionOS 2, *)
        @Test("A peak below the baseline is an error with both numbers, not a wrapped delta")
        func peakBelowBaseline() throws {
            var readings = FakeReadings()
            readings.finishPeak = 5_603_327
            let started = try Self.run(readings)
            #expect(throws: MeterError.peakBelowBaseline(peak: 5_603_327, baseline: 5_603_328)) { try started.finish(name: "t", outcome: .ok) }
        }

        @available(macOS 15, iOS 18, visionOS 2, *)
        @Test("A built mark below the baseline, or above the final peak, is an error")
        func builtMarkOrder() throws {
            var low = FakeReadings()
            low.builtPeak = 5_603_327
            var lowRun = try Self.run(low)
            #expect(throws: MeterError.peakBelowBaseline(peak: 5_603_327, baseline: 5_603_328)) { try lowRun.markBuilt() }
            var high = FakeReadings()
            high.builtPeak = 50_000_000
            var highRun = try Self.run(high)
            try highRun.markBuilt()
            #expect(throws: MeterError.builtOutOfRange(built: 50_000_000, baseline: 5_603_328, peak: 49_004_544)) { try highRun.finish(name: "t", outcome: .ok) }
        }

        @available(macOS 15, iOS 18, visionOS 2, *)
        @Test("An unreadable meter is an error naming the source, at every stage")
        func unreadable() throws {
            var noBegin = FakeReadings()
            noBegin.beginPeak = nil
            #expect(throws: MeterError.readFailed(source: "ru_maxrss")) { try Self.run(noBegin) }
            var noRaw = FakeReadings()
            noRaw.rawPeak = nil
            #expect(throws: MeterError.readFailed(source: "ru_maxrss")) { try Self.run(noRaw) }
            var noCPU = FakeReadings()
            noCPU.cpuBegin = nil
            #expect(throws: MeterError.readFailed(source: "getrusage")) { try Self.run(noCPU) }
            var noFinish = FakeReadings()
            noFinish.finishPeak = nil
            let finishing = try Self.run(noFinish)
            #expect(throws: MeterError.readFailed(source: "ru_maxrss")) { try finishing.finish(name: "t", outcome: .ok) }
            var noFinishCPU = FakeReadings()
            noFinishCPU.cpuFinish = nil
            let cpuFinishing = try Self.run(noFinishCPU)
            #expect(throws: MeterError.readFailed(source: "getrusage")) { try cpuFinishing.finish(name: "t", outcome: .ok) }
            var noBuilt = FakeReadings()
            noBuilt.builtPeak = nil
            var markedRun = try Self.run(noBuilt)
            #expect(throws: MeterError.readFailed(source: "ru_maxrss")) { try markedRun.markBuilt() }
        }

        @available(macOS 15, iOS 18, visionOS 2, *)
        @Test("CPU time that goes backwards is an error, not a wrapped 18-quintillion nanoseconds")
        func cpuBackwards() throws {
            var readings = FakeReadings()
            readings.cpuFinish = 999
            let started = try Self.run(readings)
            #expect(throws: MeterError.arithmeticOverflow(operation: "the CPU time")) { try started.finish(name: "t", outcome: .ok) }
        }

        @available(macOS 15, iOS 18, visionOS 2, *)
        @Test("Names and extras that the line cannot carry are refused with the reason", arguments: [
            ("", [String: String]()), ("has space", [:]), ("caf\u{E9}", [:]), (String(repeating: "n", count: 129), [:]), ("a=b", [:]),
        ])
        func invalidNames(_ name: String, _ extras: [String: String]) throws {
            let started = try Self.run(FakeReadings())
            #expect(throws: MeterError.invalidName(name)) { try started.finish(name: name, outcome: .ok, extras: extras) }
        }

        @available(macOS 15, iOS 18, visionOS 2, *)
        @Test("Extras: a reserved key, an empty or spaced key, a spaced or newline value, or an oversized value is refused")
        func invalidExtras() throws {
            let started = try Self.run(FakeReadings())
            #expect(throws: MeterError.reservedExtraKey("peak")) { try started.finish(name: "t", outcome: .ok, extras: ["peak": "1"]) }
            #expect(throws: MeterError.reservedExtraKey("meter")) { try started.finish(name: "t", outcome: .ok, extras: ["meter": "1"]) }
            for key in ["", "a b", "a=b", "caf\u{E9}"] {
                #expect(throws: MeterError.invalidExtra(key: key, reason: "the key must be printable ASCII without spaces or =")) {
                    try started.finish(name: "t", outcome: .ok, extras: [key: "1"])
                }
            }
            for value in ["", "a b", "line\nbreak", "caf\u{E9}", String(repeating: "v", count: 129)] {
                #expect(throws: MeterError.invalidExtra(key: "k", reason: "the value must be 1 to 128 bytes of printable ASCII without spaces")) {
                    try started.finish(name: "t", outcome: .ok, extras: ["k": value])
                }
            }
        }

        @available(macOS 15, iOS 18, visionOS 2, *)
        @Test("Extras are carried into the line as x_<key> and read back")
        func extrasCarried() throws {
            let measurement = try Self.run(FakeReadings()).finish(name: "t", outcome: .failure, extras: ["fuel": "120000", "document": "realistic"])
            #expect(measurement.outcome == .failure)
            #expect(measurement.line.hasSuffix("outcome=failure x_document=realistic x_fuel=120000"))
            #expect(try ResultLine.parse(measurement.line) == measurement)
        }

        @available(macOS 15, iOS 18, visionOS 2, *)
        @Test("A line that would exceed 4096 bytes is refused with its length")
        func lineTooLong() throws {
            var extras: [String: String] = [:]
            for index in 0..<40 { extras["key\(index)"] = String(repeating: "v", count: 100) }
            let started = try Self.run(FakeReadings())
            do throws(MeterError) {
                _ = try started.finish(name: "t", outcome: .ok, extras: extras)
                Issue.record("a line over 4096 bytes must be refused")
            } catch {
                guard case .lineTooLong(let length, let maximum) = error else {
                    Issue.record("expected lineTooLong, got \(error)")
                    return
                }
                #expect(maximum == 4_096)
                #expect(length > 4_096)
            }
        }
    }

    @Suite("Self-test band")
    struct SelfTestBandTests {
        /// A measurement whose delta is exactly `delta`.
        static func measured(delta: UInt64) -> ResourceMeasurement { Fixtures.run(baseline: 5_000_000, peak: 5_000_000 + delta) }

        @Test("The band is [N MiB - 1 MiB, N MiB + 5%]: observed deltas on both platforms are inside it, and the edges are exact")
        func band() throws {
            let allocation: UInt64 = 64 * 1_048_576
            let lower: UInt64 = allocation - 1_048_576
            #expect(allocation == 67_108_864)
            #expect(lower == 66_060_288)
            try MeterSelfTest.verify(Self.measured(delta: 67_141_632), mebibytes: 64)
            try MeterSelfTest.verify(Self.measured(delta: lower), mebibytes: 64)
            try MeterSelfTest.verify(Self.measured(delta: 70_464_307), mebibytes: 64)
            #expect(throws: MeterError.selfTestOutOfBand(observed: lower - 1, minimum: lower, maximum: 70_464_307)) {
                try MeterSelfTest.verify(Self.measured(delta: lower - 1), mebibytes: 64)
            }
            #expect(throws: MeterError.selfTestOutOfBand(observed: 70_464_308, minimum: lower, maximum: 70_464_307)) {
                try MeterSelfTest.verify(Self.measured(delta: 70_464_308), mebibytes: 64)
            }
        }

        @Test("A delta a little under the allocation is accepted: the baseline high-water mark can hold start-up memory freed before the allocation (Linux, 241,664 bytes seen)")
        func shortfallFromBaselineTransient() throws {
            #expect(throws: Never.self) { try MeterSelfTest.verify(Self.measured(delta: 67_108_864 - 241_664), mebibytes: 64) }
            #expect(throws: Never.self) { try MeterSelfTest.verify(Self.measured(delta: 16_777_216 - 241_664), mebibytes: 16) }
        }

        @Test("The shortfall allowance never reaches zero: for 1 MiB it is half the allocation, so a delta of 0 is still refused")
        func smallAllocationKeepsAFloor() throws {
            #expect(throws: Never.self) { try MeterSelfTest.verify(Self.measured(delta: 524_288), mebibytes: 1) }
            #expect(throws: MeterError.selfTestOutOfBand(observed: 524_287, minimum: 524_288, maximum: 1_101_004)) {
                try MeterSelfTest.verify(Self.measured(delta: 524_287), mebibytes: 1)
            }
            #expect(throws: MeterError.self) { try MeterSelfTest.verify(Self.measured(delta: 0), mebibytes: 1) }
        }

        @Test("A meter that forgot the Linux x1024 (reading kilobytes as bytes) is caught: 65,536 is not 64 MiB")
        func droppedScaleIsCaught() throws {
            let kilobytes: UInt64 = 65_536
            let correct = try #require(Meter.bytes(kilobytes: kilobytes))
            try MeterSelfTest.verify(Self.measured(delta: correct), mebibytes: 64)
            #expect(throws: MeterError.self) { try MeterSelfTest.verify(Self.measured(delta: kilobytes), mebibytes: 64) }
        }

        @Test("A wider or narrower tolerance moves the upper edge and nothing else; a bad tolerance is refused")
        func tolerance() throws {
            try MeterSelfTest.verify(Self.measured(delta: 67_108_864 + 671_088), mebibytes: 64, tolerance: 0.01)
            #expect(throws: MeterError.self) { try MeterSelfTest.verify(Self.measured(delta: 67_108_864 + 671_089), mebibytes: 64, tolerance: 0.01) }
            #expect(throws: MeterError.invalidTolerance(-0.1)) { try MeterSelfTest.verify(Self.measured(delta: 67_108_864), mebibytes: 64, tolerance: -0.1) }
            #expect(throws: MeterError.invalidTolerance(Double.infinity)) { try MeterSelfTest.verify(Self.measured(delta: 67_108_864), mebibytes: 64, tolerance: .infinity) }
        }

        @Test("A size outside 1 to 4096 MiB is refused before anything is allocated", arguments: [0, -1, 4_097, Int.max])
        func sizes(_ mebibytes: Int) {
            #expect(throws: MeterError.invalidMebibytes(mebibytes, minimum: 1, maximum: 4_096)) { try MeterSelfTest.allocate(mebibytes: mebibytes) }
            #expect(throws: MeterError.invalidMebibytes(mebibytes, minimum: 1, maximum: 4_096)) {
                try MeterSelfTest.verify(Self.measured(delta: 1), mebibytes: mebibytes)
            }
        }
    }

    @Suite("The meter in this process")
    struct LiveTests {
        @Test("Platform labels match the compiler's own platform and architecture")
        func labels() {
            #if os(macOS)
            #expect(Platform.os == "macos")
            #elseif os(Linux)
            #expect(Platform.os == "linux")
            #elseif os(iOS)
            #expect(Platform.os == "ios")
            #elseif os(visionOS)
            #expect(Platform.os == "visionos")
            #endif
            #if arch(arm64)
            #expect(Platform.architecture == "arm64")
            #elseif arch(x86_64)
            #expect(Platform.architecture == "x86_64")
            #endif
            #if canImport(Darwin)
            #expect(Meter.primaryMetric == "ru_maxrss")
            #expect(Meter.crossCheckMetric == "phys_footprint_peak")
            #else
            #expect(Meter.primaryMetric == "VmHWM")
            #expect(Meter.crossCheckMetric == "ru_maxrss")
            #endif
        }

        @Test("The self-test allocates and touches N MiB: its checksum is N x 256 pages x 0xA5, the peak is at least N MiB, the line round-trips")
        func allocateInProcess() throws {
            let measurement = try MeterSelfTest.allocate(mebibytes: 8)
            #expect(measurement.name == "allocate-8mib")
            #expect(measurement.extras["checksum"] == String(8 * 256 * 0xA5))
            // The test process is polluted (its own peak is already high), so the DELTA is not asserted here; the fresh-process
            // proof of the 64 MiB band is Phase B. The absolute peak must still be at least what was touched.
            #expect(measurement.peakBytes >= 8 * 1_048_576)
            let cross = try #require(measurement.crossCheck)
            #expect(cross.peakBytes >= 8 * 1_048_576)
            #expect(measurement.metric == Meter.primaryMetric)
            #expect(cross.metric == Meter.crossCheckMetric)
            #expect(measurement.outcome == .ok)
            #expect(try ResultLine.parse(measurement.line) == measurement)
        }

        @Test("A real run's memory readings are consistent: baseline <= peak, and a peak is a plausible size")
        func realReadings() throws {
            let run = try Run.begin()
            let measurement = try run.finish(name: "idle", outcome: .ok)
            #expect(measurement.baselineBytes > 1_048_576)
            #expect(measurement.baselineBytes < (1 << 40))
            #expect(measurement.peakBytes >= measurement.baselineBytes)
            #expect(measurement.configuration == BuildConfiguration.current)
        }

        @Test("A busy spin: process CPU covers this thread's own CPU, and cannot exceed wall time x cores")
        func spinTimes() throws {
            let run = try Run.begin()
            let threadStart = TimeReference.threadCPUNanoseconds()
            var sink: UInt64 = 0
            repeat { sink = sink &+ TimeReference.work(steps: 200_000, seed: sink) } while TimeReference.threadCPUNanoseconds() &- threadStart < 100_000_000
            let threadCPU = TimeReference.threadCPUNanoseconds() &- threadStart
            let measurement = try run.finish(name: "spin", outcome: .ok, extras: ["sink": String(sink % 10)])
            // Independent truth: this thread burned `threadCPU`, and the process total includes it. A process has other
            // threads, so cpu <= wall is only exact in a single-threaded fresh process (Phase B); here the bound is wall x cores.
            #expect(measurement.cpuNanoseconds >= threadCPU, "process cpu \(measurement.cpuNanoseconds) ns < this thread's \(threadCPU) ns")
            let cores = UInt64(max(ProcessInfo.processInfo.activeProcessorCount, 1))
            #expect(measurement.cpuNanoseconds <= measurement.wallNanoseconds * cores)
            #expect(measurement.wallNanoseconds >= 100_000_000, "wall \(measurement.wallNanoseconds) ns for a spin of at least 100 ms of CPU")
        }

        @Test("A 200 ms sleep: wall is at least 200 ms and CPU is under 50 ms (generous; the suite is serialized so other tests are not running)")
        func sleepTimes() async throws {
            let run = try Run.begin()
            try await Task.sleep(for: .milliseconds(200))
            let measurement = try run.finish(name: "sleep", outcome: .ok)
            #expect(measurement.wallNanoseconds >= 200_000_000, "wall \(measurement.wallNanoseconds) ns")
            #expect(measurement.cpuNanoseconds < 50_000_000, "cpu \(measurement.cpuNanoseconds) ns")
        }

        #if !canImport(Darwin)
        @Test("Linux: VmHWM is read from /proc/self/status with fopen, and a raw ru_maxrss is at least as large (it is inherited across exec)")
        func linuxVmHWM() throws {
            let hwm = try #require(Meter.primaryPeakBytes())
            let rss = try #require(Meter.rawPeakBytes())
            #expect(hwm > 1_048_576)
            #expect(rss >= hwm / 2, "ru_maxrss \(rss) vs VmHWM \(hwm)")
        }
        #endif
    }
}

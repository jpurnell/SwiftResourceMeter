import Foundation
import Synchronization
import Testing
@testable import SwiftResourceMeter

/// An ordered record of the readings a run takes, shared by a clock and a reading source.
@available(macOS 15, iOS 18, visionOS 2, *)
final class EventLog: Sendable {
    private let events = Mutex<[String]>([])

    func record(_ event: String) { events.withLock { $0.append(event) } }

    var snapshot: [String] { events.withLock { $0 } }
}

/// A clock that records each read into a log and otherwise steps like ``SteppingClock``.
@available(macOS 15, iOS 18, visionOS 2, *)
final class LoggingClock: Clock, Sendable {
    struct Instant: InstantProtocol {
        var offset: Duration

        func advanced(by duration: Duration) -> Instant { Instant(offset: offset + duration) }
        func duration(to other: Instant) -> Duration { other.offset - offset }
        static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.offset < rhs.offset }
    }

    private let log: EventLog
    private let reads = Mutex<Int>(0)

    init(log: EventLog) { self.log = log }

    var now: Instant {
        log.record("wall")
        return reads.withLock { count in
            defer { count += 1 }
            return Instant(offset: .milliseconds(count))
        }
    }

    var minimumResolution: Duration { .nanoseconds(1) }

    func sleep(until deadline: Instant, tolerance: Duration?) async throws {}
}

/// Scripted readings that record when the CPU counter is read.
@available(macOS 15, iOS 18, visionOS 2, *)
struct LoggingReadings: ReadingSource {
    let log: EventLog
    let inner = FakeReadings()

    var metric: String { inner.metric }
    var crossCheckMetric: String? { inner.crossCheckMetric }

    func primaryPeakBytes(at stage: ReadingStage) -> UInt64? { inner.primaryPeakBytes(at: stage) }

    func rawPeakBytes() -> UInt64? { inner.rawPeakBytes() }

    func crossCheckBytes(at stage: ReadingStage) -> UInt64? { inner.crossCheckBytes(at: stage) }

    func cpuNanoseconds(at stage: ReadingStage) -> UInt64? {
        log.record(stage == .begin ? "cpu-begin" : "cpu-finish")
        return inner.cpuNanoseconds(at: stage)
    }
}

extension AllTests {
    @Suite("Run reads its clocks in nested order")
    struct RunOrderTests {
        @available(macOS 15, iOS 18, visionOS 2, *)
        @Test("The wall interval contains the CPU interval: wall starts before CPU starts and stops after CPU stops")
        func wallContainsCPU() throws {
            let log = EventLog()
            let run = try Run.begin(clock: LoggingClock(log: log), source: LoggingReadings(log: log))
            _ = try run.finish(name: "t", outcome: .ok)
            #expect(log.snapshot == ["wall", "cpu-begin", "cpu-finish", "wall"], "readings were taken in the order \(log.snapshot)")
        }
    }
}

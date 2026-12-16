#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A reference for time ceilings: how long a fixed, seeded piece of CPU work takes in this process, now.
///
/// An absolute time bound ("under 1.5 s") is a claim about one machine on a quiet day; it failed when a host's load average
/// reached the hundreds while memory figures did not move. A bound **relative** to a reference measured in the same process,
/// immediately before and after the operation, moves with the machine: if the machine is twice as slow, so is the
/// reference, and the ratio holds. ``Budget/evaluate(_:reference:)`` compares the operation's time with the **larger** of
/// the reference measured before and the reference measured after, so a load spike during the operation shows in at least
/// one of them. The absolute times are still reported, as information.
///
/// The reference is timed in the calling thread's CPU time (`CLOCK_THREAD_CPUTIME_ID`: user plus system), so time spent
/// waiting for a core is not counted, and other threads of a test runner are not either. Time a synchronous call on the
/// same thread, and compare it against the process CPU time (``Quantity/cpuTime``) only in a probe that runs nothing else.
public struct TimeReference: Sendable, Equatable {
    /// The reference measured before the operation, in nanoseconds.
    public let beforeNanoseconds: UInt64
    /// The reference measured after the operation, in nanoseconds.
    public let afterNanoseconds: UInt64

    /// Creates a bracket from its two readings.
    public init(beforeNanoseconds: UInt64, afterNanoseconds: UInt64) {
        self.beforeNanoseconds = beforeNanoseconds
        self.afterNanoseconds = afterNanoseconds
    }

    /// The larger of the two readings, in nanoseconds: the figure a relative ceiling is taken against.
    public var nanoseconds: UInt64 { max(beforeNanoseconds, afterNanoseconds) }

    /// Steps of the reference loop: about 25 ms in a release build; a debug build is slower per step, so it runs fewer.
    public static var stepsPerRun: Int {
        #if DEBUG
        return 1_000_000
        #else
        return 20_000_000
        #endif
    }

    /// The reference workload's time: the best (smallest) of `runs` runs of ``stepsPerRun`` steps, in the calling thread's CPU time.
    ///
    /// - Parameter runs: how many runs to take the best of; values below 1 are treated as 1.
    public static func measure(runs: Int = 5) -> Duration {
        .nanoseconds(Int64(clamping: measureNanoseconds(runs: runs)))
    }

    /// Runs `operation` between two measurements of the reference.
    ///
    /// - Parameters:
    ///   - runs: how many runs each reference measurement takes the best of.
    ///   - operation: the work to bracket; its value is returned.
    /// - Returns: the operation's value and the reference measured before and after it.
    public static func bracket<Value, Failure: Error>(
        runs: Int = 5, around operation: () throws(Failure) -> Value
    ) throws(Failure) -> (value: Value, reference: TimeReference) {
        let before = measureNanoseconds(runs: runs)
        let value = try operation()
        let after = measureNanoseconds(runs: runs)
        return (value, TimeReference(beforeNanoseconds: before, afterNanoseconds: after))
    }

    static func measureNanoseconds(runs: Int) -> UInt64 {
        var best = UInt64.max
        var sink: UInt64 = 0
        for run in 0..<max(runs, 1) {
            let seed = UInt64(truncatingIfNeeded: run &+ 1) &* seedStride
            let start = threadCPUNanoseconds()
            sink = sink &+ work(steps: stepsPerRun, seed: seed)
            let elapsed = threadCPUNanoseconds() &- start
            best = min(best, elapsed)
        }
        // The sink is read so the work is observable; the result is the time, so a zero sink only ever means the loop was removed.
        return sink == 0 ? 0 : best
    }

    /// The calling thread's CPU time (user plus system) in nanoseconds, or 0 if the clock cannot be read.
    static func threadCPUNanoseconds() -> UInt64 {
        var spec = timespec()
        guard clock_gettime(CLOCK_THREAD_CPUTIME_ID, &spec) == 0, spec.tv_sec >= 0, spec.tv_nsec >= 0 else { return 0 }
        let (seconds, overflow) = UInt64(spec.tv_sec).multipliedReportingOverflow(by: nanosecondsPerSecond)
        guard !overflow else { return 0 }
        return seconds &+ UInt64(spec.tv_nsec)
    }

    static let nanosecondsPerSecond: UInt64 = 1_000_000_000
    private static let seedStride: UInt64 = 0x2545_F491_4F6C_DD1D
    private static let tableSeed: UInt64 = 0x9E37_79B9_7F4A_7C15
    private static let tableSize = 4_096

    /// The table the reference loop reads: 4 KiB filled from a fixed seed, so every run does the same work.
    private static let table: [UInt8] = {
        var state = tableSeed
        return (0..<tableSize).map { _ in
            state = step(state)
            return UInt8(truncatingIfNeeded: state >> 24)
        }
    }()

    @inline(__always)
    private static func step(_ value: UInt64) -> UInt64 {
        var state = value
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }

    /// The fixed workload: an xorshift64 generator whose every step also folds in a data-dependent table lookup. The result
    /// depends on every step, so the loop cannot be removed.
    @inline(never)
    static func work(steps: Int, seed: UInt64) -> UInt64 {
        var state = seed
        var sum: UInt64 = 0
        table.withUnsafeBufferPointer { table in
            for _ in 0..<max(steps, 0) {
                state = step(state)
                sum = sum &+ UInt64(table[Int(truncatingIfNeeded: state ^ sum) & (tableSize - 1)])
            }
        }
        return sum &+ state
    }
}

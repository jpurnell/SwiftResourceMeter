/// Which mark a reading belongs to.
enum ReadingStage: Sendable, Equatable {
    /// The baseline, before the input or the operation.
    case begin
    /// The `built` mark: the operation's input now exists.
    case built
    /// The end of the measured interval.
    case finish
}

/// The kernel readings a ``Run`` takes. The live one reads the process; a test scripts one so the arithmetic is checked on known numbers.
protocol ReadingSource: Sendable {
    /// The primary metric's name (`ru_maxrss` or `VmHWM`).
    var metric: String { get }
    /// The cross-check metric's name, or `nil` where the platform has none.
    var crossCheckMetric: String? { get }
    /// The primary peak in bytes at `stage`, or `nil` if it cannot be read.
    func primaryPeakBytes(at stage: ReadingStage) -> UInt64?
    /// The raw `ru_maxrss` in bytes, to report how far it started above the baseline.
    func rawPeakBytes() -> UInt64?
    /// The cross-check peak in bytes at `stage`, or `nil`.
    func crossCheckBytes(at stage: ReadingStage) -> UInt64?
    /// The process's CPU time so far in nanoseconds, or `nil` if it cannot be read.
    func cpuNanoseconds(at stage: ReadingStage) -> UInt64?
}

/// The readings of this process.
struct LiveReadings: ReadingSource {
    var metric: String { Meter.primaryMetric }
    var crossCheckMetric: String? { Meter.crossCheckMetric }
    func primaryPeakBytes(at stage: ReadingStage) -> UInt64? { Meter.primaryPeakBytes() }
    func rawPeakBytes() -> UInt64? { Meter.rawPeakBytes() }
    func crossCheckBytes(at stage: ReadingStage) -> UInt64? { Meter.crossCheckPeakBytes() }
    func cpuNanoseconds(at stage: ReadingStage) -> UInt64? { CPUTime.processNanoseconds() }
}

/// One run's marks. A probe is a fresh process that does nothing else.
///
/// ```swift
/// var run = try Run.begin()                                   // the baseline, taken before the input exists
/// let input = [UInt8](repeating: 7, count: 8_000_000)         // the generator is part of the whole job, not of the operation
/// try run.markBuilt()                                         // optional: the input now exists
/// let checksum = input.reduce(0) { $0 &+ Int($1) }            // the operation being measured
/// let measurement = try run.finish(name: "sum-8mb", outcome: .ok, extras: ["checksum": String(checksum)])
/// print(measurement.line)
/// ```
///
/// Take the baseline **before** the input is built: a baseline taken after hides the operation's own growth.
public struct Run: Sendable {
    private let source: any ReadingSource
    private let elapsed: @Sendable () -> Duration
    private let baselineBytes: UInt64
    private let inheritedBytes: UInt64
    private let crossBaseline: UInt64?
    private let cpuStart: UInt64
    private var builtBytes: UInt64?

    private init(
        source: any ReadingSource, elapsed: @escaping @Sendable () -> Duration, baselineBytes: UInt64, inheritedBytes: UInt64,
        crossBaseline: UInt64?, cpuStart: UInt64
    ) {
        self.source = source
        self.elapsed = elapsed
        self.baselineBytes = baselineBytes
        self.inheritedBytes = inheritedBytes
        self.crossBaseline = crossBaseline
        self.cpuStart = cpuStart
    }

    /// Takes the baseline mark, and starts the CPU and wall clocks.
    ///
    /// - Parameter clock: where wall time is read from; the default is the monotonic `ContinuousClock`. A test passes its own, so the
    ///   run's wall time is a known number and no code reads the system clock behind its back.
    /// - Throws: ``MeterError/readFailed(source:)`` if a kernel reading fails.
    public static func begin<C: Clock & Sendable>(clock: C = ContinuousClock()) throws(MeterError) -> Run
    where C.Duration == Duration, C.Instant: Sendable {
        try begin(clock: clock, source: LiveReadings())
    }

    static func begin<C: Clock & Sendable>(clock: C, source: any ReadingSource) throws(MeterError) -> Run
    where C.Duration == Duration, C.Instant: Sendable {
        // The wall clock starts BEFORE the CPU counter is read and stops AFTER it is read again (see `finish`), so the wall
        // interval contains the CPU interval and a single-thread run can never report more CPU than wall.
        let start = clock.now
        guard let baseline = source.primaryPeakBytes(at: .begin) else { throw .readFailed(source: source.metric) }
        guard let raw = source.rawPeakBytes() else { throw .readFailed(source: "ru_maxrss") }
        guard let cpu = source.cpuNanoseconds(at: .begin) else { throw .readFailed(source: "getrusage") }
        let elapsed: @Sendable () -> Duration = { start.duration(to: clock.now) }
        // `inherited` is information: how far the raw value started above the baseline (the launcher's peak on Linux).
        let inherited = raw > baseline ? raw - baseline : 0
        return Run(
            source: source, elapsed: elapsed, baselineBytes: baseline, inheritedBytes: inherited,
            crossBaseline: source.crossCheckBytes(at: .begin), cpuStart: cpu)
    }

    /// Marks that the operation's input now exists, so `runDelta` (peak minus this mark) is the operation's own growth.
    ///
    /// - Throws: ``MeterError/readFailed(source:)``, or ``MeterError/peakBelowBaseline(peak:baseline:)`` if the reading is below the baseline.
    public mutating func markBuilt() throws(MeterError) {
        guard let built = source.primaryPeakBytes(at: .built) else { throw .readFailed(source: source.metric) }
        guard built >= baselineBytes else { throw .peakBelowBaseline(peak: built, baseline: baselineBytes) }
        builtBytes = built
    }

    /// Takes the peak, stops the clocks and returns the measurement.
    ///
    /// - Parameters:
    ///   - name: what was measured; printable ASCII without spaces or `=`, at most 128 bytes.
    ///   - outcome: whether the operation completed.
    ///   - extras: the adopter's own counters, never content. Keys are printable ASCII without spaces or `=`, not a reserved key;
    ///     values are 1 to 128 bytes of printable ASCII **without spaces**. They are written as `x_<key>`.
    ///
    ///     **A value with a space fails here, at run time, not at the call site.** A four-character code such as `"aac "` (trailing
    ///     space) must be trimmed or encoded before it is passed (`"aac"`, or its hex); an empty value fails too. A probe can check
    ///     its extras at start with ``Run/validate(extras:)``. Anything only known after this call goes on with
    ///     ``ResourceMeasurement/adding(extras:)``.
    /// - Throws: ``MeterError`` for a failed reading, a peak below the baseline, a built mark outside the interval, a name or extra the
    ///   line cannot carry, or a line over ``ResultLine/maximumLength``.
    public func finish(name: String, outcome: Outcome, extras: [String: String] = [:]) throws(MeterError) -> ResourceMeasurement {
        guard ResultLine.isExtraKey(name) else { throw .invalidName(name) }
        try Run.validate(extras: extras)
        guard let peak = source.primaryPeakBytes(at: .finish) else { throw .readFailed(source: source.metric) }
        guard let cpuEnd = source.cpuNanoseconds(at: .finish) else { throw .readFailed(source: "getrusage") }
        guard cpuEnd >= cpuStart else { throw .arithmeticOverflow(operation: "the CPU time") }
        let wall = try Run.nanoseconds(of: elapsed())

        var cross: CrossCheck?
        if let metric = source.crossCheckMetric, let start = crossBaseline, let end = source.crossCheckBytes(at: .finish) {
            cross = CrossCheck(metric: metric, baselineBytes: start, peakBytes: end)
        }
        let measurement = ResourceMeasurement(
            name: name, configuration: .current, os: Platform.os, architecture: Platform.architecture, metric: source.metric,
            baselineBytes: baselineBytes, builtBytes: builtBytes, peakBytes: peak, inheritedBytes: inheritedBytes, crossCheck: cross,
            cpuNanoseconds: cpuEnd - cpuStart, wallNanoseconds: wall, outcome: outcome, extras: extras)
        _ = try measurement.delta()
        _ = try measurement.runDelta()
        let length = measurement.line.utf8.count
        guard length <= ResultLine.maximumLength else { throw .lineTooLong(length: length, maximum: ResultLine.maximumLength) }
        return measurement
    }

    /// Checks `extras` against the rule ``finish(name:outcome:extras:)`` and ``ResourceMeasurement/adding(extras:)`` apply, so a probe
    /// can find a bad extra at its start instead of at the end of a long run.
    ///
    /// Keys are printable ASCII without spaces or `=` and not a reserved key; values are 1 to 128 bytes of printable ASCII **without
    /// spaces** (a four-character code such as `"aac "` must be trimmed first). Nothing is measured and nothing is stored.
    ///
    /// - Throws: ``MeterError/reservedExtraKey(_:)`` or ``MeterError/invalidExtra(key:reason:)``, naming the first offending key in sorted order.
    public static func validate(extras: [String: String]) throws(MeterError) {
        try ResultLine.validate(extras: extras)
    }

    /// A non-negative `Duration` as whole nanoseconds, checked.
    static func nanoseconds(of duration: Duration) throws(MeterError) -> UInt64 {
        let components = duration.components
        guard components.seconds >= 0, components.attoseconds >= 0 else { throw .arithmeticOverflow(operation: "the wall time") }
        let (fromSeconds, overflow) = UInt64(components.seconds).multipliedReportingOverflow(by: TimeReference.nanosecondsPerSecond)
        let (total, addOverflow) = fromSeconds.addingReportingOverflow(UInt64(components.attoseconds) / attosecondsPerNanosecond)
        guard !overflow, !addOverflow else { throw .arithmeticOverflow(operation: "the wall time") }
        return total
    }

    private static let attosecondsPerNanosecond: UInt64 = 1_000_000_000
}

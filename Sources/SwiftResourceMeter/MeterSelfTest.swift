/// Checks the meter against a number it did not read: a known amount of memory allocated and touched.
///
/// The reference is the number of bytes the self-test itself allocates, known before any reading, so the check is not
/// circular. Run ``allocate(mebibytes:)`` in a **fresh process** (a probe), because a process that has already used more memory than
/// the allocation (a test runner, say) has a peak the allocation cannot raise, and the delta then reads near zero. Then
/// ``verify(_:mebibytes:tolerance:)`` the line it printed.
public enum MeterSelfTest {
    /// The smallest and largest allowed allocation, in mebibytes (1 to 4096).
    public static let mebibyteRange = 1...4_096

    private static let bytesPerMebibyte = 1_048_576
    private static let pageSize = 4_096
    private static let fill: UInt8 = 0xA5

    /// Allocates and touches exactly `mebibytes` MiB, then reports the same line shape as any run.
    ///
    /// Every byte is written (so every page is resident) and a checksum is read back from one byte per page and reported as
    /// `x_checksum`, so the allocation cannot be elided. The measurement is named `allocate-<n>mib`.
    ///
    /// - Parameter mebibytes: a whole number from 1 to 4096.
    /// - Throws: ``MeterError/invalidMebibytes(_:minimum:maximum:)`` or any error a ``Run`` raises.
    public static func allocate(mebibytes: Int) throws(MeterError) -> ResourceMeasurement {
        try allocate(mebibytes: mebibytes, clock: ContinuousClock(), source: LiveReadings())
    }

    static func allocate<C: Clock & Sendable>(mebibytes: Int, clock: C, source: any ReadingSource) throws(MeterError) -> ResourceMeasurement
    where C.Duration == Duration, C.Instant: Sendable {
        try requireInRange(mebibytes)
        let run = try Run.begin(clock: clock, source: source)
        let checksum = touch(count: mebibytes * bytesPerMebibyte)
        return try run.finish(name: "allocate-\(mebibytes)mib", outcome: .ok, extras: ["checksum": String(checksum)])
    }

    /// Checks a self-test's measurement: its `delta` must be within a small shortfall of the allocation and at most the
    /// allocation plus `tolerance`.
    ///
    /// The shortfall is allowed because a delta is the growth of a *high-water mark*: the baseline mark can include start-up
    /// memory that was freed before the allocation, so the delta can read a little under the allocation (240 KiB below was
    /// seen on Linux). The allowance is 1 MiB, or half the allocation if that is smaller, so it is always far below a unit
    /// or scale error and never lets a delta of zero through. The band is computed in integers; the deltas adopter 1
    /// measured (67,141,632 at 64 MiB on macOS, 67,178,496 on Linux) lie inside `[64 MiB - 1 MiB, 64 MiB + 5%]`.
    ///
    /// - Parameters:
    ///   - measurement: the line the self-test printed, parsed.
    ///   - mebibytes: the size that was allocated.
    ///   - tolerance: the allowed overshoot as a fraction of the allocation, from 0 to 1 (default 0.05).
    /// - Throws: ``MeterError/selfTestOutOfBand(observed:minimum:maximum:)`` if the delta is outside the band, which means
    ///   the meter is not reading correctly; ``MeterError/invalidTolerance(_:)`` or ``MeterError/invalidMebibytes(_:minimum:maximum:)``
    ///   for unusable arguments.
    public static func verify(_ measurement: ResourceMeasurement, mebibytes: Int, tolerance: Double = 0.05) throws(MeterError) {
        try requireInRange(mebibytes)
        guard tolerance.isFinite, tolerance >= 0, tolerance <= 1 else { throw .invalidTolerance(tolerance) }
        let allocation = UInt64(mebibytes * bytesPerMebibyte)
        let shortfall = min(UInt64(bytesPerMebibyte), allocation / 2)
        let minimum = allocation - shortfall
        let overshoot = UInt64((Double(allocation) * tolerance).rounded(.down))
        let maximum = allocation + overshoot
        let observed = try measurement.delta()
        guard observed >= minimum, observed <= maximum else {
            throw .selfTestOutOfBand(observed: observed, minimum: minimum, maximum: maximum)
        }
    }

    private static func requireInRange(_ mebibytes: Int) throws(MeterError) {
        guard mebibyteRange.contains(mebibytes) else {
            throw .invalidMebibytes(mebibytes, minimum: mebibyteRange.lowerBound, maximum: mebibyteRange.upperBound)
        }
    }

    /// Allocates `count` bytes of heap memory, writes every byte and returns a checksum read back from one byte per page.
    private static func touch(count: Int) -> UInt64 {
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: count)
        defer { buffer.deallocate() }
        buffer.initialize(repeating: fill, count: count)
        var checksum: UInt64 = 0
        for offset in stride(from: 0, to: count, by: pageSize) {
            checksum &+= UInt64(buffer[offset])
        }
        return checksum
    }
}

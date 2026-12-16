/// What a budget can constrain.
public enum Quantity: String, Sendable, Codable, Equatable, CaseIterable {
    /// `peak - baseline` in bytes: the whole job, its input included.
    case delta
    /// `peak - built` in bytes: the operation's own growth, with its input already held. Needs a `built` mark.
    case runDelta
    /// User plus system CPU time over the measured interval, in nanoseconds.
    case cpuTime
    /// Monotonic elapsed time over the measured interval, in nanoseconds.
    case wallTime

    /// The unit a limit on this quantity is written in: `bytes` or `nanoseconds`.
    public var unit: String {
        switch self {
        case .delta, .runDelta: return "bytes"
        case .cpuTime, .wallTime: return "nanoseconds"
        }
    }

    /// Whether the probe must record a `built` mark for this quantity to exist.
    public var requiresBuiltMark: Bool { self == .runDelta }
}

/// Whether the measured operation completed.
public enum Outcome: String, Sendable, Codable, Equatable {
    /// The operation ran to completion; its numbers are a result.
    case ok
    /// The operation failed; its numbers describe a broken run and a budget never accepts them.
    case failure
}

/// A second reading of the same quantity through a different kernel interface, so a unit or interface mistake in the
/// primary metric cannot go unseen: `phys_footprint_peak` on macOS, `ru_maxrss` on Linux.
public struct CrossCheck: Sendable, Equatable, Codable {
    /// The name of the cross-check metric.
    public let metric: String
    /// The reading taken with the baseline, in bytes.
    public let baselineBytes: UInt64
    /// The reading taken with the peak, in bytes.
    public let peakBytes: UInt64

    /// Creates a cross-check from its metric name and its two readings.
    public init(metric: String, baselineBytes: UInt64, peakBytes: UInt64) {
        self.metric = metric
        self.baselineBytes = baselineBytes
        self.peakBytes = peakBytes
    }
}

/// One run's result: peak memory, CPU time and wall time, with the labels that say how they were read.
///
/// A `ResourceMeasurement` is a plain value. ``line`` writes it as the one result line a probe prints, and ``ResultLine/parse(_:)``
/// reads it back. It carries sizes and counts only, never content.
public struct ResourceMeasurement: Sendable, Equatable, Codable {
    /// The probe's name for what was measured.
    public let name: String
    /// The configuration this measurement was taken under.
    public let configuration: BuildConfiguration
    /// The operating system label (`macos`, `linux`, `ios`, `visionos`).
    public let os: String
    /// The architecture label (`arm64`, `x86_64`).
    public let architecture: String
    /// The primary metric: `ru_maxrss` on macOS, `VmHWM` on Linux.
    public let metric: String
    /// The peak before the operation, in bytes.
    public let baselineBytes: UInt64
    /// The peak when the operation's input existed, in bytes, if the probe marked it.
    public let builtBytes: UInt64?
    /// The peak after the operation, in bytes.
    public let peakBytes: UInt64
    /// How far the raw `ru_maxrss` started above the baseline (the launcher's peak, carried across `exec` on Linux). Information only.
    public let inheritedBytes: UInt64
    /// The cross-check readings, where the platform has them.
    public let crossCheck: CrossCheck?
    /// User plus system CPU time over the interval, in nanoseconds.
    public let cpuNanoseconds: UInt64
    /// Monotonic elapsed time over the interval, in nanoseconds.
    public let wallNanoseconds: UInt64
    /// Whether the operation completed.
    public let outcome: Outcome
    /// The adopter's own labelled counters (fuel, document), never content. Written as `x_<key>`.
    public let extras: [String: String]

    /// Creates a measurement from its parts. This does not validate; ``Run/finish(name:outcome:extras:)`` and
    /// ``ResultLine/parse(_:)`` do, and ``delta()`` and ``runDelta()`` report an impossible ordering as an error.
    public init(
        name: String, configuration: BuildConfiguration, os: String, architecture: String, metric: String,
        baselineBytes: UInt64, builtBytes: UInt64?, peakBytes: UInt64, inheritedBytes: UInt64, crossCheck: CrossCheck?,
        cpuNanoseconds: UInt64, wallNanoseconds: UInt64, outcome: Outcome, extras: [String: String]
    ) {
        self.name = name
        self.configuration = configuration
        self.os = os
        self.architecture = architecture
        self.metric = metric
        self.baselineBytes = baselineBytes
        self.builtBytes = builtBytes
        self.peakBytes = peakBytes
        self.inheritedBytes = inheritedBytes
        self.crossCheck = crossCheck
        self.cpuNanoseconds = cpuNanoseconds
        self.wallNanoseconds = wallNanoseconds
        self.outcome = outcome
        self.extras = extras
    }

    /// `peak - baseline` when the peak is not below the baseline, else `nil`. The one place the subtraction happens.
    var validDelta: UInt64? {
        guard peakBytes >= baselineBytes else { return nil }
        return peakBytes - baselineBytes
    }

    /// `peak - built` when a built mark exists and lies in `[baseline, peak]`, else `nil`.
    var validRunDelta: UInt64? {
        guard let builtBytes, builtBytes >= baselineBytes, builtBytes <= peakBytes else { return nil }
        return peakBytes - builtBytes
    }

    /// `peak - baseline`, in bytes.
    ///
    /// - Throws: ``MeterError/peakBelowBaseline(peak:baseline:)`` if the peak is below the baseline.
    public func delta() throws(MeterError) -> UInt64 {
        guard let delta = validDelta else { throw .peakBelowBaseline(peak: peakBytes, baseline: baselineBytes) }
        return delta
    }

    /// `peak - built`, in bytes, or `nil` if the probe recorded no `built` mark.
    ///
    /// - Throws: ``MeterError/builtOutOfRange(built:baseline:peak:)`` if the mark is not between the baseline and the peak.
    public func runDelta() throws(MeterError) -> UInt64? {
        guard let builtBytes else { return nil }
        guard let runDelta = validRunDelta else { throw .builtOutOfRange(built: builtBytes, baseline: baselineBytes, peak: peakBytes) }
        return runDelta
    }

    /// The value of `quantity`, or `nil` when it is not available: a `runDelta` without a `built` mark, or an ordering
    /// that makes a difference meaningless. A budget distinguishes the two through ``delta()`` and ``runDelta()``.
    public func value(_ quantity: Quantity) -> UInt64? {
        switch quantity {
        case .delta: return validDelta
        case .runDelta: return validRunDelta
        case .cpuTime: return cpuNanoseconds
        case .wallTime: return wallNanoseconds
        }
    }

    /// A copy of this measurement with `extras` added, for a counter only known after ``Run/finish(name:outcome:extras:)``: the time
    /// reference measured after the operation, or the result of checking the output.
    ///
    /// The extras are validated by the same rule as `finish` (see ``Run/validate(extras:)``): keys printable ASCII without spaces or
    /// `=` and not reserved, values 1 to 128 bytes of printable ASCII **without spaces** (trim a code like `"aac "` first). A key the
    /// measurement already carries is refused, never overwritten. The line must stay within ``ResultLine/maximumLength``.
    ///
    /// ```swift
    /// let run = try Run.begin()
    /// let measured = try run.finish(name: "merge", outcome: .ok)
    /// let reference = TimeReference(beforeNanoseconds: 1, afterNanoseconds: 2)   // in a probe: from TimeReference.bracket
    /// let complete = try measured.adding(extras: reference.extras)
    /// ```
    ///
    /// - Throws: ``MeterError/reservedExtraKey(_:)``, ``MeterError/invalidExtra(key:reason:)``, ``MeterError/duplicateExtraKey(_:)`` or
    ///   ``MeterError/lineTooLong(length:maximum:)``. On a throw nothing has changed: a measurement is a value.
    public func adding(extras added: [String: String]) throws(MeterError) -> ResourceMeasurement {
        try ResultLine.validate(extras: added)
        for key in added.keys.sorted() where extras[key] != nil { throw .duplicateExtraKey(key) }
        let merged = extras.merging(added) { existing, _ in existing }
        let result = ResourceMeasurement(
            name: name, configuration: configuration, os: os, architecture: architecture, metric: metric, baselineBytes: baselineBytes,
            builtBytes: builtBytes, peakBytes: peakBytes, inheritedBytes: inheritedBytes, crossCheck: crossCheck,
            cpuNanoseconds: cpuNanoseconds, wallNanoseconds: wallNanoseconds, outcome: outcome, extras: merged)
        let length = result.line.utf8.count
        guard length <= ResultLine.maximumLength else { throw .lineTooLong(length: length, maximum: ResultLine.maximumLength) }
        return result
    }

    /// The time reference carried in the extras (`x_ref_before_ns`, `x_ref_after_ns`), or `nil` when it is absent or malformed.
    /// See ``TimeReference/init(from:)``.
    public var timeReference: TimeReference? { TimeReference(from: self) }

    /// The one result line (`meter=1 ...`), at most ``ResultLine/maximumLength`` bytes for any measurement a ``Run`` produces.
    ///
    /// `delta` and `run_delta` are derived from the stored peaks. If the stored numbers are impossible (a peak below its
    /// baseline) the derived key is left out, so the line fails to parse rather than carrying an invented number.
    public var line: String { ResultLine.format(self) }
}

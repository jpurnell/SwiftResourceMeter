#if os(macOS) || os(Linux)

import Foundation
import ProcessKernel
import SwiftResourceMeter

extension ProbeRunner {
    /// Finds the probe `name` beside `anchors`; see ``ProbeLocator``.
    ///
    /// - Throws: ``ProbeError/executableNotFound(searched:)`` listing every path tried.
    public static func locate(_ name: String, anchors: [URL]) throws(ProbeError) -> URL {
        try ProbeLocator.locate(name, anchors: anchors)
    }

    /// Starts the probe once, in a fresh process, and returns the measurement it printed.
    ///
    /// Standard error is merged into standard output, so a diagnostic cannot be lost, and a child that exits non-zero fails the
    /// run even if it printed a valid line. This call **blocks** until the child exits or the timeout passes (the kernel offers a
    /// synchronous runner); call it from a test, not from a UI thread.
    ///
    /// - Parameter arguments: the probe's arguments (none by default).
    /// - Throws: ``ProbeError``: every harness failure, none of them a skip.
    public func run(_ arguments: [String] = []) throws(ProbeError) -> ResourceMeasurement {
        let seconds = try timeoutSeconds()
        guard ProbeLocator.isRunnableFile(executable) else { throw .executableNotFound(searched: [executable.path]) }
        let finished: ProcessRunner.Output
        do {
            finished = try ProcessRunner.run(executable.path, arguments: arguments, mergeStderr: true, timeout: seconds)
        } catch {
            throw .launchFailed(String(describing: error))
        }
        return try Self.interpret(output: finished.stdout, exitCode: finished.exitCode)
    }

    /// Starts the probe `runs` times in sequence, each in its own fresh process, and returns every measurement in order.
    ///
    /// The first failing run ends the set with that run's error: a set with a hole in it is not evidence.
    ///
    /// - Parameters:
    ///   - arguments: the probe's arguments.
    ///   - runs: how many runs, from 1 to ``maximumRuns`` (default 5; a budget compares the minimum of them).
    /// - Throws: ``ProbeError/invalidArgument(_:)`` for a bad count, otherwise as ``run(_:)``.
    public func runSet(_ arguments: [String] = [], runs: Int = 5) throws(ProbeError) -> [ResourceMeasurement] {
        guard (1...Self.maximumRuns).contains(runs) else {
            throw .invalidArgument("runs must be from 1 to \(Self.maximumRuns), not \(runs)")
        }
        var measurements: [ResourceMeasurement] = []
        measurements.reserveCapacity(runs)
        for _ in 0..<runs {
            measurements.append(try run(arguments))
        }
        return measurements
    }

    /// Runs the probe's self-test and checks that the meter read the known allocation.
    ///
    /// The probe must understand `--selftest-allocate <MiB>` (or pass `arguments` for its own spelling) and print one result
    /// line for it, as `meter-selftest` in this package's `Probe/` does with `MeterSelfTest.allocate(mebibytes:)`. The
    /// delta must land in `[N MiB - 1 MiB, N MiB x (1 + tolerance)]` (the shortfall is half of N MiB when N is 1).
    ///
    /// - Parameters:
    ///   - mebibytes: the size to allocate, from 1 to 4096 (default 64).
    ///   - tolerance: the allowed overshoot as a fraction, 0 to 1 (default 0.05).
    ///   - arguments: the probe's own arguments for the self-test, if it does not use `--selftest-allocate <MiB>`.
    /// - Throws: ``ProbeError/selfTestOutOfBand(observed:minimum:maximum:)`` if the meter misreads;
    ///   ``ProbeError/invalidArgument(_:)`` for unusable arguments (checked before anything starts); otherwise as ``run(_:)``.
    public func verifyMeter(mebibytes: Int = 64, tolerance: Double = 0.05, arguments: [String]? = nil) throws(ProbeError) {
        guard MeterSelfTest.mebibyteRange.contains(mebibytes) else {
            throw .invalidArgument("mebibytes must be from \(MeterSelfTest.mebibyteRange.lowerBound) to \(MeterSelfTest.mebibyteRange.upperBound), not \(mebibytes)")
        }
        guard tolerance.isFinite, tolerance >= 0, tolerance <= 1 else {
            throw .invalidArgument("tolerance must be a finite number from 0 to 1, not \(tolerance)")
        }
        let measurement = try run(arguments ?? ["--selftest-allocate", String(mebibytes)])
        do {
            try MeterSelfTest.verify(measurement, mebibytes: mebibytes, tolerance: tolerance)
        } catch {
            switch error {
            case .selfTestOutOfBand(let observed, let minimum, let maximum):
                throw .selfTestOutOfBand(observed: observed, minimum: minimum, maximum: maximum)
            default:
                throw .invalidArgument(error.description)
            }
        }
    }

    /// The timeout in seconds for the kernel, refusing one that is not positive and finite.
    private func timeoutSeconds() throws(ProbeError) -> TimeInterval {
        let parts = timeout.components
        let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        guard seconds.isFinite, seconds > 0, seconds <= ProcessRunner.maximumTimeout else {
            throw .invalidArgument("the timeout must be positive and at most \(ProcessRunner.maximumTimeout) seconds, not \(timeout)")
        }
        return seconds
    }

    /// Turns a finished child's output and status into a measurement or the error that explains why not.
    static func interpret(output: String, exitCode: Int32) throws(ProbeError) -> ResourceMeasurement {
        let kept = bounded(output.trimmingCharacters(in: .whitespacesAndNewlines))
        guard exitCode != 124 else { throw .timedOut(output: kept) }
        guard exitCode == 0 else { throw .exitedNonZero(status: exitCode, output: kept) }
        let lines = output
            .split(whereSeparator: \.isNewline)
            .filter { $0.hasPrefix("meter=") }
        guard let line = lines.first else { throw .noResultLine(output: kept) }
        guard lines.count == 1 else { throw .tooManyLines(count: lines.count) }
        let length = line.utf8.count
        guard length <= ResultLine.maximumLength else {
            throw .outputTooLarge(length: length, maximum: ResultLine.maximumLength)
        }
        do {
            return try ResultLine.parse(String(line))
        } catch {
            throw .malformed(error, line: String(line))
        }
    }

    /// `text` cut to ``outputLimit`` bytes, with a note of how much was dropped.
    static func bounded(_ text: String) -> String {
        let total = text.utf8.count
        guard total > outputLimit else { return text }
        let head = String(decoding: Array(text.utf8.prefix(outputLimit)), as: UTF8.self)
        return head + "\n[output truncated: \(total) bytes in all, the first \(outputLimit) kept]"
    }
}

#endif

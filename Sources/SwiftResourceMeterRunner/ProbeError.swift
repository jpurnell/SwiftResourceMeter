#if os(macOS) || os(Linux)

import SwiftResourceMeter

/// Why a probe run could not produce a measurement.
///
/// Every case is a **failure** of the harness and none is a skip: a test that cannot get a figure must fail, because a test
/// that quietly passes without one asserts nothing. Each case carries what is needed to act on it (the paths searched, the
/// child's exit status, the output it produced, the numbers a self-test read).
public enum ProbeError: Error, Sendable, Equatable, CustomStringConvertible {
    /// No runnable file of that name exists. `searched` lists every path tried, in the order tried.
    case executableNotFound(searched: [String])
    /// The file exists but the operating system would not start it; `String` is the system's reason.
    case launchFailed(String)
    /// The child did not finish within the runner's timeout and was terminated (its process group included).
    /// `output` is what it had printed, bounded to ``ProbeRunner/outputLimit`` bytes.
    case timedOut(output: String)
    /// The child exited with a non-zero status. A probe that fails never has its numbers used, even if it printed a line.
    case exitedNonZero(status: Int32, output: String)
    /// The child exited cleanly but printed no line starting with `meter=`.
    case noResultLine(output: String)
    /// The child printed more than one result line: a probe measures one operation, in one process.
    case tooManyLines(count: Int)
    /// A result line longer than ``ResultLine/maximumLength`` bytes; it is not parsed.
    case outputTooLarge(length: Int, maximum: Int)
    /// A line that started like a result but did not parse. `reason` is the codec's own error and `line` the offending line.
    case malformed(ResultLineError, line: String)
    /// The self-test's delta fell outside the band its known allocation allows: the meter is not reading correctly.
    case selfTestOutOfBand(observed: UInt64, minimum: UInt64, maximum: UInt64)
    /// An argument the runner refuses before starting anything (a run count, a timeout, a tolerance).
    case invalidArgument(String)

    /// A sentence naming the failure and the evidence needed to act on it.
    public var description: String {
        switch self {
        case .executableNotFound(let searched):
            let list = searched.isEmpty ? "(no anchors were given, so no directory was searched)" : searched.joined(separator: ", ")
            return "the probe executable was not found; build it before the test runs. Searched: \(list)"
        case .launchFailed(let reason):
            return "the probe could not be launched: \(reason)"
        case .timedOut(let output):
            return "the probe did not finish within its time limit and was terminated. Output so far: \(output)"
        case .exitedNonZero(let status, let output):
            return "the probe exited with status \(status). Output: \(output)"
        case .noResultLine(let output):
            return "the probe printed no result line (a line starting with \"meter=\"). Output: \(output)"
        case .tooManyLines(let count):
            return "the probe printed \(count) result lines; it must print exactly one"
        case .outputTooLarge(let length, let maximum):
            return "the probe's result line is \(length) bytes, over the maximum of \(maximum)"
        case .malformed(let reason, let line):
            return "the probe printed a malformed result line (\(reason)): \(line)"
        case .selfTestOutOfBand(let observed, let minimum, let maximum):
            return "the self-test measured \(observed) bytes, outside its known band of \(minimum) to \(maximum) bytes: the meter is not reading correctly"
        case .invalidArgument(let reason):
            return "invalid argument: \(reason)"
        }
    }
}

#endif

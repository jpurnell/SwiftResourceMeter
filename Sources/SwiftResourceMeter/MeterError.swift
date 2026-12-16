/// Why a reading could not be taken or a measurement could not be formed.
///
/// Every case carries the numbers or names needed to act on it; nothing is swallowed and nothing is clamped to zero. A
/// measurement that cannot be trusted is an error, never a smaller number.
public enum MeterError: Error, Sendable, Equatable, CustomStringConvertible {
    /// A kernel interface refused or returned a value that cannot be a size. `source` names it (for example `getrusage`).
    case readFailed(source: String)
    /// The peak is below the baseline taken before it. The peak is a high-water mark and cannot fall, so one of the two
    /// readings is wrong; a wrapped subtraction would have reported about 18 quintillion bytes.
    case peakBelowBaseline(peak: UInt64, baseline: UInt64)
    /// The built mark is not between the baseline and the peak, so `runDelta` has no meaning.
    case builtOutOfRange(built: UInt64, baseline: UInt64, peak: UInt64)
    /// An unsigned operation would overflow; `operation` says which.
    case arithmeticOverflow(operation: String)
    /// A measurement name is empty, too long, or contains a character the result line cannot carry.
    case invalidName(String)
    /// An extras key or value cannot be written into the result line; `reason` says why.
    case invalidExtra(key: String, reason: String)
    /// An extras key equals one of the line's reserved keys.
    case reservedExtraKey(String)
    /// ``ResourceMeasurement/adding(extras:)`` was given a key the measurement already carries; an existing extra is never overwritten.
    case duplicateExtraKey(String)
    /// The finished line would exceed ``ResultLine/maximumLength`` bytes.
    case lineTooLong(length: Int, maximum: Int)
    /// A self-test size outside the allowed range of whole mebibytes.
    case invalidMebibytes(Int, minimum: Int, maximum: Int)
    /// The self-test's delta fell outside the band its known allocation allows.
    case selfTestOutOfBand(observed: UInt64, minimum: UInt64, maximum: UInt64)
    /// A self-test tolerance that is not a finite number from 0 to 1.
    case invalidTolerance(Double)

    /// A sentence naming the failure and the numbers needed to act on it.
    public var description: String {
        switch self {
        case .readFailed(let source): return "the \(source) reading failed"
        case .peakBelowBaseline(let peak, let baseline):
            return "the peak (\(peak) bytes) is below its baseline (\(baseline) bytes); a high-water mark cannot fall, so a reading is wrong"
        case .builtOutOfRange(let built, let baseline, let peak):
            return "the built mark (\(built) bytes) is not between the baseline (\(baseline)) and the peak (\(peak))"
        case .arithmeticOverflow(let operation): return "\(operation) overflows a 64-bit unsigned integer"
        case .invalidName(let name): return "the measurement name \"\(name)\" is empty, too long, or has a character the result line cannot carry"
        case .invalidExtra(let key, let reason): return "the extra \"\(key)\" cannot be written: \(reason)"
        case .reservedExtraKey(let key): return "the extra key \"\(key)\" is reserved by the result line"
        case .duplicateExtraKey(let key): return "the extra \"\(key)\" is already on the measurement; an existing extra is not overwritten"
        case .lineTooLong(let length, let maximum): return "the result line would be \(length) bytes, over the maximum of \(maximum)"
        case .invalidMebibytes(let value, let minimum, let maximum):
            return "\(value) MiB is outside the self-test range of \(minimum) to \(maximum) MiB"
        case .selfTestOutOfBand(let observed, let minimum, let maximum):
            return "the self-test measured \(observed) bytes, outside its known band of \(minimum) to \(maximum) bytes: the meter is not reading correctly"
        case .invalidTolerance(let tolerance): return "the self-test tolerance \(tolerance) is not a finite number from 0 to 1"
        }
    }
}

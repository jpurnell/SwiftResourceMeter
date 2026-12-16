/// Why a result line could not be read. Each case carries the field or the numbers that explain it.
public enum ResultLineError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The line is empty.
    case empty
    /// The line is longer than the maximum.
    case tooLong(length: Int, maximum: Int)
    /// A line break at this byte offset: a result is exactly one line.
    case containsLineBreak(offset: Int)
    /// A byte outside printable ASCII (and the single space separator) at this byte offset.
    case nonPrintableCharacter(offset: Int)
    /// A field without `=`, with an empty key, or an empty field (two spaces, or a trailing space).
    case malformedField(String)
    /// A key given twice.
    case duplicateKey(String)
    /// The first field is not `meter=<version>`.
    case missingVersion
    /// The line's `meter=` version is not 1.
    case unsupportedVersion(String)
    /// A required key is absent.
    case missingKey(String)
    /// A number that is not a plain run of decimal digits fitting in 64 bits.
    case invalidNumber(key: String, value: String)
    /// A value outside the key's vocabulary (`unit`, `config`, `outcome`).
    case invalidValue(key: String, value: String)
    /// The peak is below the baseline.
    case peakBelowBaseline(peak: UInt64, baseline: UInt64)
    /// The built mark is not between the baseline and the peak.
    case builtOutOfRange(built: UInt64, baseline: UInt64, peak: UInt64)
    /// A derived number that disagrees with the numbers it derives from.
    case inconsistentField(key: String, expected: UInt64, found: UInt64)
    /// An `x_` extra whose name is one of the reserved keys.
    case reservedKeyCollision(String)

    /// A sentence naming the failure and the numbers needed to act on it.
    public var description: String {
        switch self {
        case .empty: return "the result line is empty"
        case .tooLong(let length, let maximum): return "the result line is \(length) bytes, over the maximum of \(maximum)"
        case .containsLineBreak(let offset): return "the result has a line break at byte \(offset); it must be exactly one line"
        case .nonPrintableCharacter(let offset): return "the result has a byte outside printable ASCII at byte \(offset)"
        case .malformedField(let field): return "the field \"\(field)\" is not key=value"
        case .duplicateKey(let key): return "the key \"\(key)\" appears more than once"
        case .missingVersion: return "the line does not start with meter=<version>"
        case .unsupportedVersion(let version): return "the line is format meter=\(version); this reader reads meter=1"
        case .missingKey(let key): return "the line has no \"\(key)\""
        case .invalidNumber(let key, let value): return "\"\(key)\" is \"\(value)\", not a whole number that fits in 64 bits"
        case .invalidValue(let key, let value): return "\"\(key)\" is \"\(value)\", which this format does not allow"
        case .peakBelowBaseline(let peak, let baseline): return "peak \(peak) is below baseline \(baseline)"
        case .builtOutOfRange(let built, let baseline, let peak): return "built \(built) is not between baseline \(baseline) and peak \(peak)"
        case .inconsistentField(let key, let expected, let found): return "\"\(key)\" is \(found), but the numbers it derives from give \(expected)"
        case .reservedKeyCollision(let key): return "the extra \"x_\(key)\" collides with the reserved key \"\(key)\""
        }
    }
}

/// The result-line codec, format `meter=1`.
///
/// One line of space-separated `key=value` fields, at most ``maximumLength`` bytes of printable ASCII, every number in bytes
/// or nanoseconds. The first field is `meter=1`. The adopter's own counters are written as `x_<key>`, so they cannot
/// collide with the reserved keys. A reader ignores a key it does not know (the format grows additively within 1.x) but a
/// malformed field, a duplicated key, an unparseable number or an inconsistent derived number fails loudly.
public enum ResultLine {
    /// The longest line, in bytes, that is written or read.
    public static let maximumLength = 4096

    /// The longest measurement name or extras value, in bytes.
    static let maximumTokenLength = 128

    static let version = "1"
    static let extraPrefix = "x_"
    static let digitsInMaximum = 20

    /// The keys the format reserves; an extra with one of these names is refused.
    static let reservedKeys: Set<String> = [
        "meter", "name", "config", "os", "arch", "metric", "unit", "baseline", "inherited", "built", "peak", "delta",
        "run_delta", "xcheck_metric", "xcheck_baseline", "xcheck_peak", "cpu_ns", "wall_ns", "outcome",
    ]

    private static let space: UInt8 = 0x20
    private static let lineFeed: UInt8 = 0x0A
    private static let carriageReturn: UInt8 = 0x0D
    private static let printableRange: ClosedRange<UInt8> = 0x21...0x7E
    private static let zeroDigit: UInt8 = 0x30
    private static let nineDigit: UInt8 = 0x39

    // MARK: Writing

    static func format(_ measurement: ResourceMeasurement) -> String {
        var fields = [
            "meter=\(version)", "name=\(measurement.name)", "config=\(measurement.configuration.rawValue)",
            "os=\(measurement.os)", "arch=\(measurement.architecture)", "metric=\(measurement.metric)", "unit=bytes",
            "baseline=\(measurement.baselineBytes)", "inherited=\(measurement.inheritedBytes)",
        ]
        if let built = measurement.builtBytes { fields.append("built=\(built)") }
        fields.append("peak=\(measurement.peakBytes)")
        if let delta = measurement.validDelta { fields.append("delta=\(delta)") }
        if let runDelta = measurement.validRunDelta { fields.append("run_delta=\(runDelta)") }
        if let cross = measurement.crossCheck {
            fields.append("xcheck_metric=\(cross.metric)")
            fields.append("xcheck_baseline=\(cross.baselineBytes)")
            fields.append("xcheck_peak=\(cross.peakBytes)")
        }
        fields.append("cpu_ns=\(measurement.cpuNanoseconds)")
        fields.append("wall_ns=\(measurement.wallNanoseconds)")
        fields.append("outcome=\(measurement.outcome.rawValue)")
        for key in measurement.extras.keys.sorted() {
            fields.append("\(extraPrefix)\(key)=\(measurement.extras[key] ?? "")")
        }
        return fields.joined(separator: " ")
    }

    /// Whether `text` is a non-empty run of printable ASCII (no space) of at most ``maximumTokenLength`` bytes.
    static func isToken(_ text: String) -> Bool {
        let bytes = text.utf8
        guard !bytes.isEmpty, bytes.count <= maximumTokenLength else { return false }
        return bytes.allSatisfy { printableRange.contains($0) }
    }

    /// Whether `key` can be an extras key: a token without `=`.
    static func isExtraKey(_ key: String) -> Bool {
        isToken(key) && !key.utf8.contains(UInt8(ascii: "="))
    }

    /// The one rule for adopter extras, shared by ``Run/finish(name:outcome:extras:)``, ``Run/validate(extras:)`` and
    /// ``ResourceMeasurement/adding(extras:)``: keys in sorted order, so the first failure is reproducible.
    static func validate(extras: [String: String]) throws(MeterError) {
        for key in extras.keys.sorted() {
            guard !reservedKeys.contains(key) else { throw .reservedExtraKey(key) }
            guard isExtraKey(key) else {
                throw .invalidExtra(key: key, reason: "the key must be printable ASCII without spaces or =")
            }
            guard isToken(extras[key] ?? "") else {
                throw .invalidExtra(key: key, reason: "the value must be 1 to \(maximumTokenLength) bytes of printable ASCII without spaces")
            }
        }
    }

    // MARK: Reading

    /// Parses one result line.
    ///
    /// - Parameter line: exactly one line, at most ``maximumLength`` bytes of printable ASCII.
    /// - Returns: the measurement the line describes.
    /// - Throws: ``ResultLineError`` for any line that is not a well-formed, consistent `meter=1` line. The numbers are
    ///   checked: a peak below its baseline, a `delta` or `run_delta` that disagrees with the peaks, and a built mark
    ///   outside `[baseline, peak]` are all errors.
    public static func parse(_ line: String) throws(ResultLineError) -> ResourceMeasurement {
        try checkBytes(line)
        let fields = try splitFields(line)
        guard let first = fields.first, first.key == "meter" else { throw .missingVersion }
        guard first.value == version else { throw .unsupportedVersion(first.value) }

        var values: [String: String] = [:]
        var extras: [String: String] = [:]
        for field in fields.dropFirst() {
            if field.key.hasPrefix(extraPrefix) {
                let name = String(field.key.dropFirst(extraPrefix.count))
                guard !name.isEmpty else { throw .malformedField("\(field.key)=\(field.value)") }
                guard !reservedKeys.contains(name) else { throw .reservedKeyCollision(name) }
                guard extras.updateValue(field.value, forKey: name) == nil else { throw .duplicateKey(field.key) }
            } else {
                guard values.updateValue(field.value, forKey: field.key) == nil else { throw .duplicateKey(field.key) }
            }
        }
        if values["meter"] != nil { throw .duplicateKey("meter") }

        func text(_ key: String) throws(ResultLineError) -> String {
            guard let value = values[key] else { throw .missingKey(key) }
            return value
        }
        func number(_ key: String) throws(ResultLineError) -> UInt64 {
            try decimal(try text(key), key: key)
        }

        guard let configuration = BuildConfiguration(rawValue: try text("config")) else {
            throw .invalidValue(key: "config", value: values["config"] ?? "")
        }
        guard let outcome = Outcome(rawValue: try text("outcome")) else {
            throw .invalidValue(key: "outcome", value: values["outcome"] ?? "")
        }
        guard try text("unit") == "bytes" else { throw .invalidValue(key: "unit", value: values["unit"] ?? "") }

        let baseline = try number("baseline")
        let peak = try number("peak")
        let inherited = try number("inherited")
        let cpu = try number("cpu_ns")
        let wall = try number("wall_ns")
        guard peak >= baseline else { throw .peakBelowBaseline(peak: peak, baseline: baseline) }
        let delta = try number("delta")
        guard delta == peak - baseline else { throw .inconsistentField(key: "delta", expected: peak - baseline, found: delta) }

        var built: UInt64?
        if values["built"] != nil {
            let mark = try number("built")
            guard mark >= baseline, mark <= peak else { throw .builtOutOfRange(built: mark, baseline: baseline, peak: peak) }
            let runDelta = try number("run_delta")
            guard runDelta == peak - mark else { throw .inconsistentField(key: "run_delta", expected: peak - mark, found: runDelta) }
            built = mark
        } else if values["run_delta"] != nil {
            throw .missingKey("built")
        }

        var cross: CrossCheck?
        if values["xcheck_metric"] != nil || values["xcheck_baseline"] != nil || values["xcheck_peak"] != nil {
            cross = CrossCheck(
                metric: try text("xcheck_metric"), baselineBytes: try number("xcheck_baseline"), peakBytes: try number("xcheck_peak"))
        }

        return ResourceMeasurement(
            name: try text("name"), configuration: configuration, os: try text("os"), architecture: try text("arch"),
            metric: try text("metric"), baselineBytes: baseline, builtBytes: built, peakBytes: peak, inheritedBytes: inherited,
            crossCheck: cross, cpuNanoseconds: cpu, wallNanoseconds: wall, outcome: outcome, extras: extras)
    }

    private static func checkBytes(_ line: String) throws(ResultLineError) {
        let bytes = line.utf8
        guard !bytes.isEmpty else { throw .empty }
        guard bytes.count <= maximumLength else { throw .tooLong(length: bytes.count, maximum: maximumLength) }
        for (offset, byte) in bytes.enumerated() {
            if byte == lineFeed || byte == carriageReturn { throw .containsLineBreak(offset: offset) }
            guard byte == space || printableRange.contains(byte) else { throw .nonPrintableCharacter(offset: offset) }
        }
    }

    private static func splitFields(_ line: String) throws(ResultLineError) -> [(key: String, value: String)] {
        var fields: [(key: String, value: String)] = []
        for part in line.split(separator: " ", omittingEmptySubsequences: false) {
            guard let equals = part.firstIndex(of: "="), equals != part.startIndex else { throw .malformedField(String(part)) }
            fields.append((key: String(part[part.startIndex..<equals]), value: String(part[part.index(after: equals)...])))
        }
        return fields
    }

    private static func decimal(_ text: String, key: String) throws(ResultLineError) -> UInt64 {
        let bytes = text.utf8
        guard !bytes.isEmpty, bytes.count <= digitsInMaximum, bytes.allSatisfy({ $0 >= zeroDigit && $0 <= nineDigit }),
              let value = UInt64(text) else { throw .invalidNumber(key: key, value: text) }
        return value
    }
}

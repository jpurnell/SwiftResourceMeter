/// The comparison of one ceiling with the runs that bind it.
public struct Finding: Sendable, Equatable, CustomStringConvertible {
    /// How the minimum compares with the limit.
    public enum Status: Sendable, Equatable {
        /// At or under the limit by `headroom` (in the quantity's unit; zero at the limit).
        case within(headroom: UInt64)
        /// Over the limit by `by`.
        case exceeded(by: UInt64)
        /// No honest number exists (an impossible ordering, a zero reference, a ratio that is not usable); never a pass.
        case invalid(reason: String)
    }

    /// The quantity the ceiling bounds.
    public let quantity: Quantity
    /// The configuration the ceiling binds.
    public let configuration: BuildConfiguration
    /// The limit in the quantity's unit. For a relative ceiling it is `ratio x reference`, rounded down; `nil` when invalid.
    public let limit: UInt64?
    /// The smallest value over the runs, or `nil` when invalid.
    public let minimum: UInt64?
    /// Each bound run's value in run order (the runs whose configuration the ceiling binds, and whose outcome is ok).
    public let runValues: [UInt64]
    /// For a relative ceiling, the ratio the budget declares.
    public let ratio: Double?
    /// For a relative ceiling, the larger reference reading in nanoseconds.
    public let reference: UInt64?
    /// The comparison.
    public let status: Status

    /// A line carrying every number: quantity, configuration, limit, minimum, headroom or excess, and each run's value.
    public var description: String {
        let unit = quantity.unit
        var text = "\(configuration.rawValue) \(quantity.rawValue): "
        if let ratio, let reference {
            text += "ratio ceiling \(ratio) x reference \(reference) ns"
            text += limit.map { " = limit \($0) \(unit)" } ?? ""
        } else {
            text += limit.map { "limit \($0) \(unit)" } ?? "no limit"
        }
        if let minimum { text += ", minimum \(minimum) \(unit)" }
        switch status {
        case .within(let headroom): text += ", within by \(headroom) \(unit)"
        case .exceeded(let excess): text += ", EXCEEDED by \(excess) \(unit)"
        case .invalid(let reason): text += ", INVALID: \(reason)"
        }
        text += ", runs [\(runValues.map(String.init).joined(separator: ", "))]"
        return text
    }

    var isWithin: Bool {
        if case .within = status { return true }
        return false
    }
}

/// The result of comparing runs with a ``Budget``.
///
/// `passed` is true only if at least one ceiling was asserted, there is no problem, nothing was left unmeasured, and every finding is within its limit. A budget with no ceiling for the runs' configuration asserts nothing, and a verdict that asserted nothing has not passed (declare a debug sanity bound, or a ceiling for each configuration that runs). A
/// quantity that could not be measured is listed in ``notMeasured``: it is reported, never counted as a pass.
public struct Verdict: Sendable, Equatable, CustomStringConvertible {
    /// The budget's id.
    public let budgetID: String
    /// Whether at least one ceiling was asserted and every ceiling that binds the runs holds, with nothing unmeasured and no problem.
    public let passed: Bool
    /// One finding per ceiling that binds the runs: limit, minimum observed, headroom, each run's value.
    public let findings: [Finding]
    /// Quantities a ceiling asked for that this run set could not provide (a `runDelta` with no `built` mark, a relative
    /// ceiling with no reference): reported, never a pass.
    public let notMeasured: [Quantity]
    /// Problems with the run set itself: no runs, or a run whose outcome is `failure`.
    public let problems: [String]

    init(budgetID: String, findings: [Finding], notMeasured: [Quantity], problems: [String]) {
        self.budgetID = budgetID
        self.findings = findings
        self.notMeasured = notMeasured
        self.problems = problems
        self.passed = problems.isEmpty && notMeasured.isEmpty && !findings.isEmpty && findings.allSatisfy(\.isWithin)
    }

    /// The whole verdict, one line per finding, problem and unmeasured quantity, every number included.
    public var description: String {
        var lines = ["budget \(budgetID): \(passed ? "PASSED" : "FAILED")"]
        lines += findings.map { "  \($0.description)" }
        lines += problems.map { "  PROBLEM: \($0)" }
        lines += notMeasured.map { "  NOT MEASURED: \($0.rawValue) (\($0.unit)); not counted as a pass" }
        if findings.isEmpty && problems.isEmpty && notMeasured.isEmpty {
            lines.append("  NOT ASSERTED: no ceiling applies to these runs' configuration, so nothing was checked; not counted as a pass")
        }
        return lines.joined(separator: "\n")
    }
}

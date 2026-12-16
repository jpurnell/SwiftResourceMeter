/// An absolute ceiling: a limit in bytes or nanoseconds that binds one build configuration.
///
/// A debug ceiling is a sanity bound; a release ceiling is the budget.
public struct Ceiling: Sendable, Equatable, Codable {
    /// The quantity bounded.
    public let quantity: Quantity
    /// The limit, in the quantity's unit (bytes or nanoseconds). A value at the limit passes.
    public let limit: UInt64
    /// The configuration this ceiling binds; runs of the other configuration are not compared with it.
    public let configuration: BuildConfiguration

    /// Creates a ceiling.
    public init(quantity: Quantity, limit: UInt64, configuration: BuildConfiguration) {
        self.quantity = quantity
        self.limit = limit
        self.configuration = configuration
    }
}

/// A time ceiling relative to a reference workload measured in the same process: `time(operation) <= ratio x reference`.
///
/// Only ``Quantity/cpuTime`` and ``Quantity/wallTime`` can be relative. The reference is a ``TimeReference``, and the larger
/// of its two readings is used.
public struct RelativeCeiling: Sendable, Equatable, Codable {
    /// The time quantity bounded (`cpuTime` or `wallTime`).
    public let quantity: Quantity
    /// The largest allowed ratio of the operation's time to the reference's time.
    public let ratio: Double
    /// The configuration this ceiling binds.
    public let configuration: BuildConfiguration

    /// Creates a relative ceiling.
    public init(quantity: Quantity, ratio: Double, configuration: BuildConfiguration) {
        self.quantity = quantity
        self.ratio = ratio
        self.configuration = configuration
    }
}

/// A declared resource budget: the ceilings one operation must stay under.
///
/// It lives in the dependency-free product so a test and a checker read the same value. It measures and compares; it
/// regulates nothing.
public struct Budget: Sendable, Equatable, Codable {
    /// The id in `resource-budget.json` and in the design proposal.
    public let id: String
    /// The absolute ceilings.
    public let ceilings: [Ceiling]
    /// The ceilings relative to a time reference.
    public let relativeCeilings: [RelativeCeiling]

    /// Creates a budget.
    public init(id: String, ceilings: [Ceiling], relativeCeilings: [RelativeCeiling] = []) {
        self.id = id
        self.ceilings = ceilings
        self.relativeCeilings = relativeCeilings
    }

    /// Compares the **minimum** over `runs` of each quantity with the ceilings that bind the runs' configuration.
    ///
    /// The minimum is used because noise only ever adds: the quietest run is the closest to the operation's own cost.
    ///
    /// **Relative ceilings without a `reference` argument.** Consistent with "the minimum decides", the deciding run is the one with
    /// the smallest `observed / own reference` (its time relative to ITS reference, the larger of that run's two readings): the
    /// quietest run relative to the machine state it ran in. The finding reports that run's observed time as `minimum`,
    /// `ratio x` that run's reference as the limit, that reference as `reference`, and every bound run's time as `runValues`. If any
    /// bound run has no usable embedded reference the quantity is ``Verdict/notMeasured``, never silently skipped. An explicit
    /// `reference` argument wins and behaves exactly as it always has.
    ///
    /// A ceiling for the other configuration is ignored, and so are runs of the other configuration. A run whose outcome
    /// is `failure` is a problem, not a data point. A quantity that cannot be measured (a `runDelta` with no `built` mark,
    /// a relative ceiling with no `reference`) is listed in ``Verdict/notMeasured`` and the verdict does not pass. A peak
    /// below its baseline, or a built mark outside `[baseline, peak]`, is an ``Finding/Status/invalid(reason:)`` finding,
    /// never a wrapped number.
    ///
    /// - Parameters:
    ///   - runs: the measurements of fresh runs of the operation.
    ///   - reference: the time reference measured around the operation, used by every relative ceiling when given. When `nil`, each
    ///     relative ceiling uses each bound run's **own** embedded reference (``ResourceMeasurement/timeReference``, carried as
    ///     `x_ref_before_ns` and `x_ref_after_ns`), because every fresh run measures its own. See below.
    /// - Returns: the verdict, with a finding per applicable ceiling.
    public func evaluate(_ runs: [ResourceMeasurement], reference: TimeReference? = nil) -> Verdict {
        var problems: [String] = []
        if runs.isEmpty { problems.append("no runs were measured") }
        for (index, run) in runs.enumerated() where run.outcome == .failure {
            problems.append("run \(index) reported outcome=failure; its numbers describe a broken run")
        }
        var findings: [Finding] = []
        var notMeasured: [Quantity] = []
        func missing(_ quantity: Quantity) {
            if !notMeasured.contains(quantity) { notMeasured.append(quantity) }
        }

        for ceiling in ceilings {
            let bound = bind(runs, to: ceiling.configuration)
            guard !bound.isEmpty else { continue }
            guard let observed = observe(ceiling.quantity, in: bound) else {
                missing(ceiling.quantity)
                continue
            }
            findings.append(compare(
                observed, quantity: ceiling.quantity, configuration: ceiling.configuration, limit: ceiling.limit, ratio: nil, reference: nil))
        }
        for ceiling in relativeCeilings {
            let bound = bind(runs, to: ceiling.configuration)
            guard !bound.isEmpty else { continue }
            if let reference {
                findings.append(relativeFinding(ceiling, bound: bound, reference: reference))
            } else if let finding = perRunRelativeFinding(ceiling, bound: bound) {
                findings.append(finding)
            } else {
                missing(ceiling.quantity)
            }
        }
        return Verdict(budgetID: id, findings: findings, notMeasured: notMeasured, problems: problems)
    }

    // MARK: Internals

    private enum Observation {
        case values([UInt64])
        case invalid(String)
    }

    /// The runs a ceiling for `configuration` binds, with their positions: right configuration, outcome ok.
    private func bind(_ runs: [ResourceMeasurement], to configuration: BuildConfiguration) -> [(index: Int, run: ResourceMeasurement)] {
        runs.enumerated().filter { $0.element.configuration == configuration && $0.element.outcome == .ok }
            .map { (index: $0.offset, run: $0.element) }
    }

    /// Every bound run's value of `quantity`, or `nil` if the quantity is not measured (no built mark for `runDelta`).
    private func observe(_ quantity: Quantity, in bound: [(index: Int, run: ResourceMeasurement)]) -> Observation? {
        var values: [UInt64] = []
        var reasons: [String] = []
        for (index, run) in bound {
            if quantity == .runDelta && run.builtBytes == nil { return nil }
            if let value = run.value(quantity) {
                values.append(value)
            } else if quantity == .delta {
                reasons.append("run \(index): peak \(run.peakBytes) is below baseline \(run.baselineBytes)")
            } else {
                reasons.append("run \(index): built \(run.builtBytes ?? 0) is not between baseline \(run.baselineBytes) and peak \(run.peakBytes)")
            }
        }
        return reasons.isEmpty ? .values(values) : .invalid(reasons.joined(separator: "; "))
    }

    private func compare(
        _ observation: Observation, quantity: Quantity, configuration: BuildConfiguration, limit: UInt64, ratio: Double?, reference: UInt64?
    ) -> Finding {
        switch observation {
        case .invalid(let reason):
            return Finding(
                quantity: quantity, configuration: configuration, limit: limit, minimum: nil, runValues: [], ratio: ratio,
                reference: reference, status: .invalid(reason: reason))
        case .values(let values):
            guard let minimum = values.min() else {
                return Finding(
                    quantity: quantity, configuration: configuration, limit: limit, minimum: nil, runValues: [], ratio: ratio,
                    reference: reference, status: .invalid(reason: "no run values"))
            }
            let status: Finding.Status = minimum <= limit ? .within(headroom: limit - minimum) : .exceeded(by: minimum - limit)
            return Finding(
                quantity: quantity, configuration: configuration, limit: limit, minimum: minimum, runValues: values, ratio: ratio,
                reference: reference, status: status)
        }
    }

    private func relativeFinding(_ ceiling: RelativeCeiling, bound: [(index: Int, run: ResourceMeasurement)], reference: TimeReference) -> Finding {
        func invalid(_ reason: String) -> Finding {
            Finding(
                quantity: ceiling.quantity, configuration: ceiling.configuration, limit: nil, minimum: nil, runValues: [],
                ratio: ceiling.ratio, reference: reference.nanoseconds, status: .invalid(reason: reason))
        }
        guard ceiling.quantity == .cpuTime || ceiling.quantity == .wallTime else {
            return invalid("a relative ceiling bounds a time, not \(ceiling.quantity.rawValue)")
        }
        guard reference.nanoseconds > 0 else { return invalid("the reference measured 0 ns, so no ratio exists") }
        guard ceiling.ratio.isFinite, ceiling.ratio > 0 else { return invalid("the ratio \(ceiling.ratio) is not a positive finite number") }
        let product = (ceiling.ratio * Double(reference.nanoseconds)).rounded(.down)
        guard let limit = UInt64(exactly: product) else { return invalid("ratio \(ceiling.ratio) x reference \(reference.nanoseconds) ns does not fit in 64 bits") }
        guard let observed = observe(ceiling.quantity, in: bound) else { return invalid("not measured") }
        return compare(
            observed, quantity: ceiling.quantity, configuration: ceiling.configuration, limit: limit, ratio: ceiling.ratio,
            reference: reference.nanoseconds)
    }

    /// The relative finding when each bound run carries its own reference, or `nil` if any bound run has none (not measured).
    private func perRunRelativeFinding(_ ceiling: RelativeCeiling, bound: [(index: Int, run: ResourceMeasurement)]) -> Finding? {
        let references = bound.map { $0.run.timeReference }
        guard references.allSatisfy({ $0 != nil }) else { return nil }
        let nanoseconds = references.compactMap { $0?.nanoseconds }
        func invalid(_ reason: String, reference: UInt64? = nil) -> Finding {
            Finding(
                quantity: ceiling.quantity, configuration: ceiling.configuration, limit: nil, minimum: nil, runValues: [],
                ratio: ceiling.ratio, reference: reference, status: .invalid(reason: reason))
        }
        guard ceiling.quantity == .cpuTime || ceiling.quantity == .wallTime else {
            return invalid("a relative ceiling bounds a time, not \(ceiling.quantity.rawValue)")
        }
        if let zero = nanoseconds.firstIndex(of: 0) {
            return invalid("run \(bound[zero].index) measured its reference as 0 ns, so no ratio exists")
        }
        guard ceiling.ratio.isFinite, ceiling.ratio > 0 else { return invalid("the ratio \(ceiling.ratio) is not a positive finite number") }
        guard let observation = observe(ceiling.quantity, in: bound) else { return invalid("not measured") }
        guard case .values(let values) = observation, values.count == nanoseconds.count else {
            if case .invalid(let reason) = observation { return invalid(reason) }
            return invalid("no run values")
        }
        // The run with the smallest time relative to its own reference decides; the first of equals. a/b < c/d is compared as a*d < c*b
        // in exact 128-bit products, so no division is taken and nothing rounds.
        var decider = 0
        for position in 1..<values.count {
            let candidate = values[position].multipliedFullWidth(by: nanoseconds[decider])
            let incumbent = values[decider].multipliedFullWidth(by: nanoseconds[position])
            if candidate.high < incumbent.high || (candidate.high == incumbent.high && candidate.low < incumbent.low) { decider = position }
        }
        let referenceNanoseconds = nanoseconds[decider]
        let product = (ceiling.ratio * Double(referenceNanoseconds)).rounded(.down)
        guard let limit = UInt64(exactly: product) else {
            return invalid("ratio \(ceiling.ratio) x reference \(referenceNanoseconds) ns does not fit in 64 bits", reference: referenceNanoseconds)
        }
        let observed = values[decider]
        let status: Finding.Status = observed <= limit ? .within(headroom: limit - observed) : .exceeded(by: observed - limit)
        return Finding(
            quantity: ceiling.quantity, configuration: ceiling.configuration, limit: limit, minimum: observed, runValues: values,
            ratio: ceiling.ratio, reference: referenceNanoseconds, status: status)
    }
}

import Foundation

/// Why a `resource-budget.json` could not be accepted. Each case names the budget and the quantity to fix.
public enum InventoryError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The file could not be read.
    case unreadable(path: String)
    /// The file is not valid JSON, or a field has the wrong type or is missing.
    case malformed(String)
    /// The file has no `schemaVersion`.
    case missingSchemaVersion
    /// The `schemaVersion` is not one this reader reads.
    case unknownSchemaVersion(found: Int, supported: Int)
    /// A budget has an empty `id`.
    case emptyID
    /// Two budgets share an `id`.
    case duplicateBudgetID(String)
    /// A budget declares no ceilings.
    case emptyCeilings(budget: String)
    /// A ceiling does not say what unit its limit is in.
    case missingUnit(budget: String, quantity: Quantity)
    /// A ceiling's unit is not the unit of its quantity (`bytes`, `nanoseconds`, or `ratio` for a relative ceiling).
    case wrongUnit(budget: String, quantity: Quantity, expected: String, found: String)
    /// A ceiling bounds a quantity whose mark the budget does not declare (`runDelta` needs the `built` mark).
    case missingMark(budget: String, quantity: Quantity, mark: String)
    /// An absolute limit of zero.
    case zeroLimit(budget: String, quantity: Quantity)
    /// A ceiling with neither a `limit` nor a `ratio`.
    case missingLimit(budget: String, quantity: Quantity)
    /// A ceiling with both a `limit` and a `ratio`.
    case ambiguousCeiling(budget: String, quantity: Quantity)
    /// A relative ceiling on a quantity that is not a time.
    case relativeNotTime(budget: String, quantity: Quantity)
    /// A ratio that is not a positive finite number.
    case invalidRatio(budget: String, quantity: Quantity)

    /// A sentence naming the budget and quantity to fix.
    public var description: String {
        switch self {
        case .unreadable(let path): return "the budget inventory at \(path) could not be read"
        case .malformed(let reason): return "the budget inventory is malformed: \(reason)"
        case .missingSchemaVersion: return "the budget inventory has no schemaVersion"
        case .unknownSchemaVersion(let found, let supported):
            return "the budget inventory has schemaVersion \(found); this reader reads \(supported)"
        case .emptyID: return "a budget has an empty id"
        case .duplicateBudgetID(let id): return "the budget id \"\(id)\" is declared more than once"
        case .emptyCeilings(let budget): return "the budget \"\(budget)\" declares no ceilings"
        case .missingUnit(let budget, let quantity): return "the \(quantity.rawValue) ceiling of budget \"\(budget)\" has no unit"
        case .wrongUnit(let budget, let quantity, let expected, let found):
            return "the \(quantity.rawValue) ceiling of budget \"\(budget)\" is in \"\(found)\"; it must be in \"\(expected)\""
        case .missingMark(let budget, let quantity, let mark):
            return "the \(quantity.rawValue) ceiling of budget \"\(budget)\" needs the \"\(mark)\" mark, which the budget does not declare in marks"
        case .zeroLimit(let budget, let quantity): return "the \(quantity.rawValue) ceiling of budget \"\(budget)\" has a limit of zero"
        case .missingLimit(let budget, let quantity): return "the \(quantity.rawValue) ceiling of budget \"\(budget)\" has neither a limit nor a ratio"
        case .ambiguousCeiling(let budget, let quantity): return "the \(quantity.rawValue) ceiling of budget \"\(budget)\" has both a limit and a ratio"
        case .relativeNotTime(let budget, let quantity):
            return "the \(quantity.rawValue) ceiling of budget \"\(budget)\" is relative, and only cpuTime and wallTime can be"
        case .invalidRatio(let budget, let quantity):
            return "the \(quantity.rawValue) ceiling of budget \"\(budget)\" has a ratio that is not a positive finite number"
        }
    }
}

/// The `resource-budget.json` declaration (schemaVersion 1): the budgets a package commits to, as data a test and a checker both read.
///
/// ```json
/// { "schemaVersion": 1, "budgets": [ { "id": "extraction.realistic-8mib", "marks": ["built"],
///   "ceilings": [ {"quantity": "runDelta", "limit": 40000000, "unit": "bytes", "configuration": "release"},
///                 {"quantity": "cpuTime", "ratio": 8.5, "unit": "ratio", "configuration": "release"} ] } ] }
/// ```
///
/// ``decode(_:)`` and ``load(_:)`` refuse an unknown `schemaVersion`, an empty `ceilings`, a missing or wrong unit, and a
/// quantity without its mark (`runDelta` needs `"built"` in `marks`). A key the reader does not know is ignored, so the
/// format grows additively within 1.x. The package decodes and validates the file; it does not decide what a checker does with it.
public struct BudgetInventory: Sendable, Equatable {
    /// The schema version this reader reads.
    public static let supportedSchemaVersion = 1

    /// One ceiling as declared, validated: exactly one of `limit` and `ratio` is present, and `unit` matches.
    public struct Declaration: Sendable, Equatable {
        /// The quantity bounded.
        public let quantity: Quantity
        /// The absolute limit in the quantity's unit, for an absolute ceiling.
        public let limit: UInt64?
        /// The ratio to the time reference, for a relative ceiling.
        public let ratio: Double?
        /// The declared unit: `bytes`, `nanoseconds`, or `ratio`.
        public let unit: String
        /// The configuration the ceiling binds.
        public let configuration: BuildConfiguration
    }

    /// One declared budget.
    public struct Entry: Sendable, Equatable {
        /// The budget's id, as in the design proposal.
        public let id: String
        /// Where the budget is written down (a proposal anchor), if declared.
        public let proposal: String?
        /// The probe that measures it, if declared.
        public let probe: String?
        /// The marks the probe records (`built`).
        public let marks: [String]
        /// The ceilings, validated.
        public let ceilings: [Declaration]

        /// The budget as a ``Budget`` value.
        public var budget: Budget {
            Budget(
                id: id,
                ceilings: ceilings.compactMap { declaration in
                    declaration.limit.map { Ceiling(quantity: declaration.quantity, limit: $0, configuration: declaration.configuration) }
                },
                relativeCeilings: ceilings.compactMap { declaration in
                    declaration.ratio.map { RelativeCeiling(quantity: declaration.quantity, ratio: $0, configuration: declaration.configuration) }
                })
        }
    }

    /// The file's `schemaVersion` (always ``supportedSchemaVersion`` for a decoded inventory).
    public let schemaVersion: Int
    /// The declared budgets.
    public let budgets: [Entry]

    /// The budget with `id`, or `nil`.
    public func budget(id: String) -> Budget? {
        budgets.first { $0.id == id }?.budget
    }

    /// Reads and validates the file at `url`.
    ///
    /// - Throws: ``InventoryError/unreadable(path:)`` if it cannot be read, otherwise as ``decode(_:)``.
    public static func load(_ url: URL) throws(InventoryError) -> BudgetInventory {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw .unreadable(path: url.path)
        }
        return try decode(data)
    }

    /// Decodes and validates an inventory.
    ///
    /// - Parameter data: the JSON bytes.
    /// - Throws: an ``InventoryError`` naming the first problem found.
    public static func decode(_ data: Data) throws(InventoryError) -> BudgetInventory {
        let decoder = JSONDecoder()
        let header: Header
        do {
            header = try decoder.decode(Header.self, from: data)
        } catch let error as DecodingError {
            switch error {
            case .keyNotFound(let key, _) where key.stringValue == "schemaVersion": throw .missingSchemaVersion
            case .typeMismatch: throw .malformed("schemaVersion must be a whole number")
            default: throw .malformed("the file is not valid JSON")
            }
        } catch {
            throw .malformed("the file is not valid JSON")
        }
        guard header.schemaVersion == supportedSchemaVersion else {
            throw .unknownSchemaVersion(found: header.schemaVersion, supported: supportedSchemaVersion)
        }
        let raw: Raw
        do {
            raw = try decoder.decode(Raw.self, from: data)
        } catch {
            throw .malformed("a ceiling or budget field has the wrong type or is missing")
        }
        var seen = Set<String>()
        var entries: [Entry] = []
        for budget in raw.budgets {
            guard !budget.id.isEmpty else { throw .emptyID }
            guard seen.insert(budget.id).inserted else { throw .duplicateBudgetID(budget.id) }
            entries.append(try validate(budget))
        }
        return BudgetInventory(schemaVersion: header.schemaVersion, budgets: entries)
    }

    // MARK: Validation

    private static let builtMark = "built"
    private static let ratioUnit = "ratio"

    private static func validate(_ budget: Raw.Budget) throws(InventoryError) -> Entry {
        guard !budget.ceilings.isEmpty else { throw .emptyCeilings(budget: budget.id) }
        let marks = budget.marks ?? []
        var declarations: [Declaration] = []
        for ceiling in budget.ceilings {
            declarations.append(try validate(ceiling, budget: budget.id, marks: marks))
        }
        return Entry(id: budget.id, proposal: budget.proposal, probe: budget.probe, marks: marks, ceilings: declarations)
    }

    private static func validate(_ ceiling: Raw.Ceiling, budget: String, marks: [String]) throws(InventoryError) -> Declaration {
        let quantity = ceiling.quantity
        switch (ceiling.limit, ceiling.ratio) {
        case (.some, .some): throw .ambiguousCeiling(budget: budget, quantity: quantity)
        case (.none, .none): throw .missingLimit(budget: budget, quantity: quantity)
        case (.none, .some(let ratio)):
            guard quantity == .cpuTime || quantity == .wallTime else { throw .relativeNotTime(budget: budget, quantity: quantity) }
            guard ratio.isFinite, ratio > 0 else { throw .invalidRatio(budget: budget, quantity: quantity) }
        case (.some(let limit), .none):
            guard limit > 0 else { throw .zeroLimit(budget: budget, quantity: quantity) }
        }
        guard let unit = ceiling.unit else { throw .missingUnit(budget: budget, quantity: quantity) }
        let expected = ceiling.ratio == nil ? quantity.unit : ratioUnit
        guard unit == expected else { throw .wrongUnit(budget: budget, quantity: quantity, expected: expected, found: unit) }
        if quantity.requiresBuiltMark && !marks.contains(builtMark) {
            throw .missingMark(budget: budget, quantity: quantity, mark: builtMark)
        }
        return Declaration(quantity: quantity, limit: ceiling.limit, ratio: ceiling.ratio, unit: unit, configuration: ceiling.configuration)
    }

    private struct Header: Decodable {
        let schemaVersion: Int
    }

    private struct Raw: Decodable {
        struct Ceiling: Decodable {
            let quantity: Quantity
            let limit: UInt64?
            let ratio: Double?
            let unit: String?
            let configuration: BuildConfiguration
        }

        struct Budget: Decodable {
            let id: String
            let proposal: String?
            let probe: String?
            let marks: [String]?
            let ceilings: [Ceiling]
        }

        let budgets: [Budget]
    }
}

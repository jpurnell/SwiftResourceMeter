import Foundation
import Testing
@testable import SwiftResourceMeter

extension AllTests {
    @Suite("BudgetInventory")
    struct InventoryTests {
        static let valid = """
        {
          "schemaVersion": 1,
          "budgets": [
            {
              "id": "extraction.realistic-8mib",
              "proposal": "plans/proposals/ExtractionRules.md#9-resource-budget",
              "probe": "Probe",
              "marks": ["built"],
              "ceilings": [
                {"quantity": "runDelta", "limit": 40000000, "unit": "bytes", "configuration": "release"},
                {"quantity": "delta", "limit": 50000000, "unit": "bytes", "configuration": "release"},
                {"quantity": "delta", "limit": 120000000, "unit": "bytes", "configuration": "debug"},
                {"quantity": "cpuTime", "ratio": 8.5, "unit": "ratio", "configuration": "release"}
              ]
            }
          ]
        }
        """

        static func decode(_ json: String) throws(InventoryError) -> BudgetInventory {
            try BudgetInventory.decode(Data(json.utf8))
        }

        @Test("A valid file decodes to the declared budgets, ceilings and marks")
        func validFile() throws {
            let inventory = try Self.decode(Self.valid)
            #expect(inventory.schemaVersion == 1)
            #expect(inventory.budgets.count == 1)
            let entry = inventory.budgets[0]
            #expect(entry.id == "extraction.realistic-8mib")
            #expect(entry.proposal == "plans/proposals/ExtractionRules.md#9-resource-budget")
            #expect(entry.probe == "Probe")
            #expect(entry.marks == ["built"])
            #expect(entry.ceilings.count == 4)
            let budget = try #require(inventory.budget(id: "extraction.realistic-8mib"))
            #expect(budget.id == "extraction.realistic-8mib")
            #expect(budget.ceilings == [
                Ceiling(quantity: .runDelta, limit: 40_000_000, configuration: .release),
                Ceiling(quantity: .delta, limit: 50_000_000, configuration: .release),
                Ceiling(quantity: .delta, limit: 120_000_000, configuration: .debug),
            ])
            #expect(budget.relativeCeilings == [RelativeCeiling(quantity: .cpuTime, ratio: 8.5, configuration: .release)])
            #expect(inventory.budget(id: "absent") == nil)
        }

        @Test("A declared budget evaluates the same as the equivalent Swift value")
        func inventoryBudgetEvaluates() throws {
            let budget = try #require(try Self.decode(Self.valid).budget(id: "extraction.realistic-8mib"))
            let run = Fixtures.run(baseline: 1_000, built: 10_000_000, peak: 49_000_000)
            let verdict = budget.evaluate([run], reference: TimeReference(beforeNanoseconds: 10, afterNanoseconds: 10))
            #expect(verdict.passed)
            #expect(verdict.findings.count == 4 - 1)
        }

        @Test("load(_:) reads a file; a missing file is an error naming the path")
        func loadFile() throws {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("resource-budget-\(UUID().uuidString).json")
            try Data(Self.valid.utf8).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            #expect(try BudgetInventory.load(url).budgets.count == 1)
            let missing = url.appendingPathExtension("absent")
            #expect(throws: InventoryError.unreadable(path: missing.path)) { try BudgetInventory.load(missing) }
        }

        struct Invalid: CustomTestStringConvertible, Sendable {
            let label: String
            let json: String
            let error: InventoryError
            var testDescription: String { label }
        }

        static func budgetJSON(id: String = "b", marks: String = "", ceilings: String) -> String {
            "{\"schemaVersion\":1,\"budgets\":[{\"id\":\"\(id)\"\(marks),\"ceilings\":[\(ceilings)]}]}"
        }

        static let invalid: [Invalid] = [
            Invalid(label: "unknown schemaVersion", json: "{\"schemaVersion\":2,\"budgets\":[{\"shape\":\"unknown\"}]}", error: .unknownSchemaVersion(found: 2, supported: 1)),
            Invalid(label: "schemaVersion 0", json: "{\"schemaVersion\":0,\"budgets\":[]}", error: .unknownSchemaVersion(found: 0, supported: 1)),
            Invalid(label: "no schemaVersion", json: "{\"budgets\":[]}", error: .missingSchemaVersion),
            Invalid(label: "not JSON", json: "this is not json", error: .malformed("the file is not valid JSON")),
            Invalid(label: "empty ceilings", json: budgetJSON(ceilings: ""), error: .emptyCeilings(budget: "b")),
            Invalid(label: "missing unit", json: budgetJSON(ceilings: "{\"quantity\":\"delta\",\"limit\":5,\"configuration\":\"release\"}"), error: .missingUnit(budget: "b", quantity: .delta)),
            Invalid(label: "wrong unit", json: budgetJSON(ceilings: "{\"quantity\":\"delta\",\"limit\":5,\"unit\":\"nanoseconds\",\"configuration\":\"release\"}"), error: .wrongUnit(budget: "b", quantity: .delta, expected: "bytes", found: "nanoseconds")),
            Invalid(label: "runDelta without its built mark", json: budgetJSON(ceilings: "{\"quantity\":\"runDelta\",\"limit\":5,\"unit\":\"bytes\",\"configuration\":\"release\"}"), error: .missingMark(budget: "b", quantity: .runDelta, mark: "built")),
            Invalid(label: "runDelta with the wrong mark", json: budgetJSON(marks: ",\"marks\":[\"other\"]", ceilings: "{\"quantity\":\"runDelta\",\"limit\":5,\"unit\":\"bytes\",\"configuration\":\"release\"}"), error: .missingMark(budget: "b", quantity: .runDelta, mark: "built")),
            Invalid(label: "zero limit", json: budgetJSON(ceilings: "{\"quantity\":\"delta\",\"limit\":0,\"unit\":\"bytes\",\"configuration\":\"release\"}"), error: .zeroLimit(budget: "b", quantity: .delta)),
            Invalid(label: "neither limit nor ratio", json: budgetJSON(ceilings: "{\"quantity\":\"delta\",\"unit\":\"bytes\",\"configuration\":\"release\"}"), error: .missingLimit(budget: "b", quantity: .delta)),
            Invalid(label: "both limit and ratio", json: budgetJSON(ceilings: "{\"quantity\":\"cpuTime\",\"limit\":5,\"ratio\":2,\"unit\":\"nanoseconds\",\"configuration\":\"release\"}"), error: .ambiguousCeiling(budget: "b", quantity: .cpuTime)),
            Invalid(label: "relative on bytes", json: budgetJSON(ceilings: "{\"quantity\":\"delta\",\"ratio\":2,\"unit\":\"ratio\",\"configuration\":\"release\"}"), error: .relativeNotTime(budget: "b", quantity: .delta)),
            Invalid(label: "zero ratio", json: budgetJSON(ceilings: "{\"quantity\":\"cpuTime\",\"ratio\":0,\"unit\":\"ratio\",\"configuration\":\"release\"}"), error: .invalidRatio(budget: "b", quantity: .cpuTime)),
            Invalid(label: "negative ratio", json: budgetJSON(ceilings: "{\"quantity\":\"cpuTime\",\"ratio\":-3,\"unit\":\"ratio\",\"configuration\":\"release\"}"), error: .invalidRatio(budget: "b", quantity: .cpuTime)),
            Invalid(label: "relative with a byte unit", json: budgetJSON(ceilings: "{\"quantity\":\"cpuTime\",\"ratio\":2,\"unit\":\"bytes\",\"configuration\":\"release\"}"), error: .wrongUnit(budget: "b", quantity: .cpuTime, expected: "ratio", found: "bytes")),
            Invalid(label: "empty id", json: budgetJSON(id: "", ceilings: "{\"quantity\":\"delta\",\"limit\":5,\"unit\":\"bytes\",\"configuration\":\"release\"}"), error: .emptyID),
            Invalid(label: "duplicate id", json: "{\"schemaVersion\":1,\"budgets\":[{\"id\":\"b\",\"ceilings\":[{\"quantity\":\"delta\",\"limit\":5,\"unit\":\"bytes\",\"configuration\":\"release\"}]},{\"id\":\"b\",\"ceilings\":[{\"quantity\":\"delta\",\"limit\":5,\"unit\":\"bytes\",\"configuration\":\"release\"}]}]}", error: .duplicateBudgetID("b")),
            Invalid(label: "limit beyond UInt64", json: budgetJSON(ceilings: "{\"quantity\":\"delta\",\"limit\":18446744073709551616,\"unit\":\"bytes\",\"configuration\":\"release\"}"), error: .malformed("a ceiling or budget field has the wrong type or is missing")),
            Invalid(label: "fractional limit", json: budgetJSON(ceilings: "{\"quantity\":\"delta\",\"limit\":1.5,\"unit\":\"bytes\",\"configuration\":\"release\"}"), error: .malformed("a ceiling or budget field has the wrong type or is missing")),
            Invalid(label: "unknown quantity", json: budgetJSON(ceilings: "{\"quantity\":\"entropy\",\"limit\":5,\"unit\":\"bytes\",\"configuration\":\"release\"}"), error: .malformed("a ceiling or budget field has the wrong type or is missing")),
            Invalid(label: "unknown configuration", json: budgetJSON(ceilings: "{\"quantity\":\"delta\",\"limit\":5,\"unit\":\"bytes\",\"configuration\":\"fast\"}"), error: .malformed("a ceiling or budget field has the wrong type or is missing")),
            Invalid(label: "empty input", json: "", error: .malformed("the file is not valid JSON")),
        ]

        @Test("Each invalid form is refused with its own error", arguments: invalid)
        func invalidForms(_ case: Invalid) {
            #expect(throws: `case`.error) { try Self.decode(`case`.json) }
        }

        @Test("Inventory errors name the budget and the quantity")
        func errorText() {
            let text = InventoryError.missingMark(budget: "b", quantity: .runDelta, mark: "built").description
            #expect(text.contains("b") && text.contains("runDelta") && text.contains("built"))
            #expect(InventoryError.unknownSchemaVersion(found: 2, supported: 1).description.contains("2"))
        }

        @Test("A key the reader does not know is ignored (additive within 1.x)")
        func additiveKeys() throws {
            let json = "{\"schemaVersion\":1,\"future\":true,\"budgets\":[{\"id\":\"b\",\"note\":\"x\",\"ceilings\":[{\"quantity\":\"delta\",\"limit\":5,\"unit\":\"bytes\",\"configuration\":\"release\",\"why\":\"y\"}]}]}"
            #expect(try Self.decode(json).budgets.count == 1)
        }
    }
}

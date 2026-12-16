import Foundation
import Testing
import SwiftResourceMeter
import SwiftResourceMeterRunner

extension AllTests {
    /// Public constants and small public helpers that the behavioural tests reach only through their effects. A 1.x
    /// promise is only as good as a test that names the value.
    @Suite("Public constants of the 1.0 API")
    struct PublicConstantsTests {
        @Test("The inventory reader's supported schema version is 1, and a decoded file reports it")
        func schemaVersionIsOne() throws {
            #expect(BudgetInventory.supportedSchemaVersion == 1)
            let inventory = try BudgetInventory.decode(Data(#"{"schemaVersion":1,"budgets":[]}"#.utf8))
            #expect(inventory.schemaVersion == BudgetInventory.supportedSchemaVersion)
        }

        @Test("The self-test accepts 1 to 4096 MiB")
        func selfTestRange() {
            #expect(MeterSelfTest.mebibyteRange == 1...4_096)
        }

        @Test("The result line is at most 4096 bytes")
        func lineLimit() {
            #expect(ResultLine.maximumLength == 4_096)
        }

        #if os(macOS) || os(Linux)
        @Test("The runner's limits: 1000 runs, 64 KiB of kept output, a two-minute default timeout")
        func runnerLimits() {
            #expect(ProbeRunner.maximumRuns == 1_000)
            #expect(ProbeRunner.outputLimit == 65_536)
            #expect(ProbeRunner(executable: URL(fileURLWithPath: "/bin/sh")).timeout == .seconds(120))
        }

        @Test("candidateDirectories lists each directory once, in anchor order, and is empty for no anchors")
        func candidateDirectoriesOrderAndUniqueness() {
            #expect(ProbeLocator.candidateDirectories(anchors: []).isEmpty)
            let a = URL(fileURLWithPath: "/nonexistent-root/products/a.xctest")
            let b = URL(fileURLWithPath: "/nonexistent-root/products/b.xctest")
            let directories = ProbeLocator.candidateDirectories(anchors: [a, b, a]).map(\.path)
            #expect(directories == ["/nonexistent-root/products"])
        }

        @Test("locate finds an executable beside an anchor and lists every path tried when there is none")
        func locateFindsOrListsPaths() throws {
            let anchor = URL(fileURLWithPath: "/bin/anchor.xctest")
            #expect(try ProbeLocator.locate("sh", anchors: [anchor]).path == "/bin/sh")
            do {
                _ = try ProbeLocator.locate("no-such-probe-binary", anchors: [anchor])
                Issue.record("locate must throw for a missing executable")
            } catch {
                guard case .executableNotFound(let searched) = error else {
                    Issue.record("expected executableNotFound, got \(error)")
                    return
                }
                #expect(searched.contains("/bin/no-such-probe-binary"))
            }
        }
        #endif
    }
}

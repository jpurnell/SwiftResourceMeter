# Declaring a resource budget

Take a budget from the design proposal, write it down as data, and make it a test that can fail.

## Overview

The guidelines require a package that reads, caches or accumulates data to declare a **resource budget** in its design proposal:
a number with a unit, at peak and at rest, and how it is measured. A number in prose is a hope. This package makes it a
declaration a test and a checker both read, and a test that fails when the number is exceeded.

There are three steps, and each one produces something the next one reads.

### 1. The proposal section

Write the budget in the proposal's Resource Budget section. State what is read, what is held against what is streamed, how
growth scales, the number, how it is measured, and the lifetime of the process:

```markdown
## 9. Resource Budget

**Data read:** one document, up to 8 MiB.
**Held vs streamed:** the document is held; the parse streams over it.
**Growth:** linear in the document, with a small constant.
**Budget:** under 50 MB peak growth in release for the 8 MiB reference document; 120 MB in debug as a sanity bound.
**Measured by:** `resource-budget.json`, id `my-package.parse-8mib`, asserted by `ParseBudgetTests`.
**Lifetime:** called from a test or a script; not a long-running process.
```

The id in the last-but-one line is the link: the proposal names the declaration, and the declaration names the proposal.

### 2. `resource-budget.json`

The declaration is data, not a Swift constant, so a checker can read it without compiling your package. One ceiling binds one
build configuration and one quantity. Memory is in bytes and time in nanoseconds; `runDelta` (the operation's own growth, with
its input already held) needs the `built` mark declared in `marks`:

```json
{
  "schemaVersion": 1,
  "budgets": [
    {
      "id": "my-package.parse-8mib",
      "proposal": "plans/proposals/Parse.md#9-resource-budget",
      "probe": "Probe",
      "marks": ["built"],
      "ceilings": [
        {"quantity": "runDelta", "limit": 40000000, "unit": "bytes", "configuration": "release"},
        {"quantity": "delta", "limit": 50000000, "unit": "bytes", "configuration": "release"},
        {"quantity": "delta", "limit": 120000000, "unit": "bytes", "configuration": "debug"}
      ]
    }
  ]
}
```

``BudgetInventory`` refuses an unknown `schemaVersion`, a budget with no ceilings, a missing or wrong unit, a limit of zero, and a
quantity whose mark the budget does not declare. A refusal names the budget and the quantity to fix. A debug ceiling is a sanity
bound; the budget proper is the release ceiling.

This package's own `Examples/resource-budget.json` declares the budget its dogfood probe is tested against.

### 3. The test

The test reads the declaration, runs the probe in fresh processes, and asks the budget. The budget compares the **minimum**
over the runs, because noise only ever makes a run larger, so the minimum is the least-contaminated reading. (The next block is
marked illustrative because the documentation build links only this module, not the runner product or the `swift-process-kernel`
it depends on, so the block cannot be linked here. It is the code of `declaredBudgetEndToEnd` in this package's own `Probe/`
tests, which does compile and run.)

<!-- docs:illustrative -->
```swift
import Foundation
import SwiftResourceMeter
import SwiftResourceMeterRunner

private final class Anchor {}

/// The body of a test: the probe's runs against the declared budget. In a Swift Testing test the last line is
/// `#expect(verdict.passed, "\(verdict)")`, so a failure prints every number.
func parseBudgetVerdict() throws -> Verdict {
    let inventory = try BudgetInventory.load(URL(fileURLWithPath: "resource-budget.json"))
    guard let budget = inventory.budget(id: "my-package.parse-8mib") else {
        throw InventoryError.malformed("resource-budget.json declares no budget my-package.parse-8mib")
    }
    let probe = try ProbeRunner.locate("my-probe", anchors: ProbeLocator.anchors(for: Anchor.self))
    let runs = try ProbeRunner(executable: probe).runSet([], runs: 5)
    return budget.evaluate(runs)
}
```

The verdict is `FAILED` when any ceiling is exceeded, when a quantity the budget asked for could not be measured (a `runDelta`
with no `built` mark), when a run's outcome was `failure`, and when **no ceiling applies** to the configuration the runs were
built in: a verdict that asserted nothing has not passed. Every finding carries the limit, the minimum, the headroom and each run's
value, so a failure is actionable without re-running.

The same budget evaluated on measurements already in hand needs no process at all, which is how to try a declaration:

```swift
import Foundation
import SwiftResourceMeter

let declaration = """
{ "schemaVersion": 1, "budgets": [ { "id": "my-package.parse-8mib", "ceilings": [
  {"quantity": "delta", "limit": 50000000, "unit": "bytes", "configuration": "release"} ] } ] }
"""
let inventory = try BudgetInventory.decode(Data(declaration.utf8))
let line = "meter=1 name=t config=release os=macos arch=arm64 metric=ru_maxrss unit=bytes baseline=5603328 inherited=0 "
    + "peak=49004544 delta=43401216 xcheck_metric=phys_footprint_peak xcheck_baseline=1671576 xcheck_peak=44810696 "
    + "cpu_ns=112000000 wall_ns=119000000 outcome=ok"
let measurement = try ResultLine.parse(line)
let verdict = inventory.budget(id: "my-package.parse-8mib")?.evaluate([measurement, measurement])
print(verdict?.passed ?? false)
```

## Time ceilings

An absolute time is a claim about one machine on a quiet day, so no absolute time is asserted by default. A relative ceiling
(``RelativeCeiling``, `"ratio"` in the file) compares the operation with a ``TimeReference`` measured in the same process, so load
and a slower machine move both.

Every fresh run measures its own reference, so carry it in the line (``TimeReference/extras``, written as `x_ref_before_ns` and
`x_ref_after_ns`) and call `evaluate(_:)` with no `reference:` argument. Each relative ceiling then uses each run's **own**
reference, and, consistent with "the minimum decides", the run with the smallest time relative to its own reference decides:
the finding reports that run's time as `minimum`, `ratio x` that run's reference as the limit, and every run's time in
`runValues`. If any bound run carries no usable reference (``ResourceMeasurement/timeReference`` is `nil`), the quantity is
`notMeasured` and the verdict does not pass; nothing is skipped. An explicit `reference:` argument still wins and is used for
every run, as before.

```swift
// A probe: bracket the operation, finish, then add the reference.
import SwiftResourceMeter

let run = try Run.begin()
let (_, reference) = TimeReference.bracket { /* the operation */ }
let measured = try run.finish(name: "parse-8mib", outcome: .ok)
let complete = try measured.adding(extras: reference.extras)   // a probe prints complete.line
print(complete.timeReference == reference)
```

## Topics

### The declaration
- ``BudgetInventory``
- ``InventoryError``

### The comparison
- ``Budget``
- ``Ceiling``
- ``RelativeCeiling``
- ``Verdict``

# SwiftResourceMeter

Measure one operation's peak memory and CPU or wall time, the same way on macOS and Linux, and compare the result with a
declared resource budget. **It measures and compares. It does not regulate, attribute, profile or keep history.**

**Status: 1.0.0 is prepared and not yet tagged.** Two products: the dependency-free `SwiftResourceMeter` and the runner
`SwiftResourceMeterRunner`, which launches a probe in a fresh process (macOS and Linux).

## Install

```swift
// Package.swift
dependencies: [
    .package(url: "https://github.com/jpurnell/SwiftResourceMeter.git", from: "1.0.0"),
],
// in a target of your own Probe/ package (see "Adopting it" below):
.product(name: "SwiftResourceMeter", package: "SwiftResourceMeter"),        // the meter, budgets and the result line
.product(name: "SwiftResourceMeterRunner", package: "SwiftResourceMeter"),  // launches a probe; macOS and Linux
```

## Quick start

```swift
import SwiftResourceMeter

var run = try Run.begin()                         // 1. baseline, before the input exists
let input = [UInt8](repeating: 7, count: 8_000_000)
try run.markBuilt()                               // 2. optional: the input now exists
let checksum = input.reduce(0) { $0 &+ Int($1) }  //    the operation being measured
let measured = try run.finish(name: "sum", outcome: .ok, extras: ["checksum": String(checksum)])
print(measured.line)                              // 3. exactly one `meter=1` line on standard output
```

Two articles in the DocC catalogue carry the rest: "Declaring a resource budget" (a proposal section, then
`resource-budget.json`, then a test that can fail) and "Writing a probe" (the contract a probe keeps, and the traps).
Build them with `swift package generate-documentation --target SwiftResourceMeter`.

## What it is, and what it is not

It is:
- a meter (`Run`: a baseline mark, an optional `built` mark, a finish) that reads the kernel's peak-memory high-water mark, CPU time and
  monotonic wall time;
- extras added after `finish` (`ResourceMeasurement.adding(extras:)`), and a time reference that travels in the line and is read back per run;
- a one-line result codec (`meter=1`, at most 4096 bytes) a probe prints and a test parses;
- a `Budget` of absolute and relative ceilings, evaluated on the **minimum** of several runs, with exact integer headroom;
- a `resource-budget.json` reader and validator (`BudgetInventory`, schemaVersion 1);
- a self-test (`MeterSelfTest`) that allocates a known number of mebibytes so the meter is checked against a number it did not read.

It is not: a profiler, an allocator tracker, a leak detector, a statistics or history tool, or anything that limits, throttles or
kills a process. A peak is a high-water mark, not a live size, so it cannot say whether memory is released.

A measurement is only honest in a **fresh process that does nothing else**; the in-process readings of a test runner are polluted by
everything the runner did first. `SwiftResourceMeterRunner` launches that fresh process (`ProbeRunner`, `ProbeLocator`) through
`swift-process-kernel`: every way a run can fail (no executable, a non-zero exit, no line, two lines, an over-long or malformed line,
a timeout) is a typed `ProbeError` and a failing test, never a skip.

## Platforms

| Platform | Peak memory | Cross-check | Status |
|---|---|---|---|
| macOS 14+ | `ru_maxrss` (bytes) | `phys_footprint_peak` (`task_info`) | verified: library, runner and `Probe/` |
| Linux | `VmHWM` from `/proc/self/status` (`fopen`), not `ru_maxrss`, which is inherited across `exec` | raw `ru_maxrss` (kilobytes x 1024) | verified (x86_64, Swift 6.4.3): library, runner and `Probe/` |
| iOS 17+, visionOS 1+ | in-process measuring, same calls as macOS | same | **library only**: its tests pass in the simulators; the runner is unsupported (`ProbeRunner.isSupported == false`) and its tests are disabled there with a stated reason |

`SwiftResourceMeterRunner` compiles to almost nothing off macOS and Linux (only `ProbeRunner.isSupported`, which is `false` on iOS and
visionOS, where a process cannot start a child), and `swift-process-kernel` is not linked there.

Swift 6.2 tools version, Swift 6 language mode. Dependencies: `swift-process-kernel` (from 1.1.0, the runner only) and
`swift-docc-plugin` (documentation).

**Consumer resolution.** SwiftPM resolves every dependency of a manifest for a consumer of *either* product, so depending on this
package makes your build resolve `swift-process-kernel` even if you import only the dependency-free `SwiftResourceMeter`. That is why
the intended use is from a **nested `Probe/` package of your own** (a separate `Package.swift` that no downstream consumer resolves),
with your library reached by path. This repository's `Probe/` is the pattern to copy. A package that adds this one to its root
manifest takes the cost.

## Using it

A test parses the line a probe printed and asks a budget:

```swift
let measurement = try ResultLine.parse(line)
let verdict = budget.evaluate(runs)        // the minimum of the runs decides
#expect(verdict.passed, "\(verdict)")
```

Launching a probe and asking the declared budget (macOS and Linux; see the DocC articles "Declaring a resource budget" and
"Writing a probe"):

```swift
let probe = try ProbeRunner.locate("my-probe", anchors: ProbeLocator.anchors(for: Anchor.self))
let runs = try ProbeRunner(executable: probe).runSet([], runs: 5)     // five fresh processes
let verdict = budget.evaluate(runs)
#expect(verdict.passed, "\(verdict)")
```

`ProbeRunner.run` and `runSet` block until the child exits (the process kernel's runner is synchronous), so call them from a test.

## Adopting it

The pattern both adopters (SwiftExtractionRules and SwiftMediaMerge) use:

1. A nested, standalone **`Probe/` package** of your own (its own `Package.swift`), with a path dependency on your library and a
   version dependency on this package. It holds the probe executable and the tests that launch it. Nothing in your root manifest
   changes, so your consumers never resolve this package.
2. A **`resource-budget.json`** at your repository root: the declaration, as data. Your Probe test reads it with
   `BudgetInventory.load` and asks `budget.evaluate(runs)` (see "Declaring a resource budget").
3. A **release step** that runs the Probe in release (a script such as `scripts/run-selftest.sh` here). The root `swift test` does
   not run it, so a budget regression is caught only if someone runs the step: put it in the release checklist.

## Stability

What 1.x keeps:
- **Semantic versioning of the public API** of both products. Everything public in the DocC catalogue is the contract; additions
  are minor releases, removals and signature changes are major.
- **The result line, `meter=1`.** Its grammar is additive-only within 1.x: keys may be added (extras are `x_` keys), existing keys
  keep their meaning and units, and a parser of `meter=1` keeps working. A change that breaks that is `meter=2`.
- **`resource-budget.json`, `schemaVersion` 1.** Fields may be added; none is removed or changes meaning. A file with any other
  `schemaVersion` is refused, never guessed at.

What it does **not** promise:
- **The numbers.** A reading depends on the machine, the OS, the toolchain and the build configuration. A budget is a bound you
  chose after measuring, on the minimum of several fresh runs; the same code on another machine can read differently.
- **A leak verdict.** A peak is a high-water mark (`ru_maxrss`, `VmHWM`): it only rises. It says how much memory the operation
  needed at its worst moment, not whether memory is released afterwards. A leak and a healthy cache look the same in a peak.
- **Cross-platform comparability.** Linux `VmHWM` and macOS `ru_maxrss` are the kernels' own accounting of resident memory and are not the same counter;
  do not compare a Linux number with a macOS one. Declare ceilings per platform's measurement.
- **Regulation, attribution, profiling or history.** It measures and compares one operation. It does not limit, throttle or kill a
  process, say which allocation caused a peak, sample over time, or keep results from earlier runs.
- **iOS and visionOS runners.** They cannot start a child process. The library measures in-process there; the runner is
  unsupported.

## Building and testing

```bash
swift build
swift test                      # the library, the runner (through /bin/sh), the codec and the budgets
./scripts/run-selftest.sh       # RELEASE STEP: the fresh-process dogfood probe in Probe/, in release
```

**`swift test` does not run `Probe/`.** It is a separate package (the nested-`Probe/` pattern above) with the `meter-selftest`
executable and the tests that launch it in real child processes: the 64 MiB self-test band, `cpu <= wall` for a single-thread
spin, a 200 ms sleep, a budget on five fresh runs, and the inherited-peak case. `scripts/run-selftest.sh` runs them in release and
prints the figures; run it before tagging a release and record them.

The test suite is serialized under one root suite, on purpose: the live tests read process-wide CPU and memory.
After cloning, run `./scripts/bootstrap.sh` once to enable the commit hooks.

## License

MIT, see [LICENSE](LICENSE).

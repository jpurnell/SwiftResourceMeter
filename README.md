# SwiftResourceMeter

Measure one operation's peak memory and CPU or wall time, the same way on macOS and Linux, and compare the result with a
declared resource budget. **It measures and compares. It does not regulate, attribute, profile or keep history.**

**Status: Phases A and B of the 1.0 plan are built:** the dependency-free product `SwiftResourceMeter`, and the runner product
`SwiftResourceMeterRunner`, which launches a probe in a fresh process (macOS and Linux). Nothing is tagged; Linux test runs are pending.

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
| macOS 14+ | `ru_maxrss` (bytes) | `phys_footprint_peak` (`task_info`) | tests pass, runner and `Probe/` included |
| Linux | `VmHWM` from `/proc/self/status` (`fopen`), not `ru_maxrss`, which is inherited across `exec` | raw `ru_maxrss` (kilobytes x 1024) | compiles for Linux (Debian aarch64 SDK); tests NOT YET RUN on Linux |
| iOS 17+, visionOS 1+ | in-process measuring, same calls as macOS; no runner (`ProbeRunner.isSupported == false`) | same | library tests pass in the simulators; the runner's tests are disabled there with a stated reason |

`SwiftResourceMeterRunner` compiles to almost nothing off macOS and Linux (only `ProbeRunner.isSupported`, which is `false` on iOS and
visionOS, where a process cannot start a child), and `swift-process-kernel` is not linked there.

Swift 6.2 tools version, Swift 6 language mode. Dependencies: `swift-process-kernel` (from 1.1.0, the runner only) and
`swift-docc-plugin` (documentation).

**Consumer resolution.** SwiftPM resolves every dependency of a manifest for a consumer of *either* product, so depending on this
package makes your build resolve `swift-process-kernel` even if you import only the dependency-free `SwiftResourceMeter`. That is why
the intended use is from a **nested `Probe/` package of your own** (a separate `Package.swift` that no downstream consumer resolves),
with your library reached by path. This repository's `Probe/` is the pattern to copy. A package that adds this one to its root
manifest takes the cost.

Note: Foundation declares its own generic `ResourceMeasurement`. A file that imports both Foundation and this package writes
`SwiftResourceMeter.ResourceMeasurement` (or a file-level typealias).

## Using it

```swift
var run = try Run.begin()                  // baseline, before the input exists
let input = makeInput()
try run.markBuilt()                        // optional: the input now exists
operate(on: input)
print(try run.finish(name: "my-operation", outcome: .ok).line)
```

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

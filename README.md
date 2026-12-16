# SwiftResourceMeter

Measure one operation's peak memory and CPU or wall time, the same way on macOS and Linux, and compare the result with a
declared resource budget. **It measures and compares. It does not regulate, attribute, profile or keep history.**

**Status: Phase A of the 1.0 plan is built: the dependency-free product `SwiftResourceMeter`.** The runner product
(`SwiftResourceMeterRunner`, which launches a probe in a fresh process) is Phase B and does not exist yet. Nothing is tagged.

## What it is, and what it is not

It is:
- a meter (`Run`: a baseline mark, an optional `built` mark, a finish) that reads the kernel's peak-memory high-water mark, CPU time and
  monotonic wall time;
- a one-line result codec (`meter=1`, at most 4096 bytes) a probe prints and a test parses;
- a `Budget` of absolute and relative ceilings, evaluated on the **minimum** of several runs, with exact integer headroom;
- a `resource-budget.json` reader and validator (`BudgetInventory`, schemaVersion 1);
- a self-test (`MeterSelfTest`) that allocates a known number of mebibytes so the meter is checked against a number it did not read.

It is not: a profiler, an allocator tracker, a leak detector, a statistics or history tool, or anything that limits, throttles or
kills a process. A peak is a high-water mark, not a live size, so it cannot say whether memory is released.

A measurement is only honest in a **fresh process that does nothing else**; the in-process readings of a test runner are polluted by
everything the runner did first. Phase B adds the runner that launches that fresh process.

## Platforms

| Platform | Peak memory | Cross-check | Status |
|---|---|---|---|
| macOS 14+ | `ru_maxrss` (bytes) | `phys_footprint_peak` (`task_info`) | tests pass |
| Linux | `VmHWM` from `/proc/self/status` (`fopen`), not `ru_maxrss`, which is inherited across `exec` | raw `ru_maxrss` (kilobytes x 1024) | compiles for Linux (Debian aarch64 SDK); tests NOT YET RUN on Linux |
| iOS 17+, visionOS 1+ | in-process measuring, same calls as macOS | same | see CHANGELOG for the simulator results |

Swift 6.2 tools version, Swift 6 language mode. The only dependency is `swift-docc-plugin` (documentation). Phase B will add
`swift-process-kernel` to the runner product; SwiftPM resolves every dependency of a manifest for a consumer of either product, so that
note will move here when the runner lands.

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

## Building and testing

```bash
swift build
swift test
```

The test suite is serialized under one root suite, on purpose: the live tests read process-wide CPU and memory.
After cloning, run `./scripts/bootstrap.sh` once to enable the commit hooks.

## License

MIT, see [LICENSE](LICENSE).

# Writing a probe

A probe is a small executable that measures one operation in a process that does nothing else, and prints one line.

## Overview

A budget is only as honest as the number it compares. This article is the contract a probe keeps, and the traps that each produced
a wrong number, without any error, in the package's first adopter.

A probe does four things, in this order: take a baseline, build its input, mark that the input exists, run the operation.

### The three marks

```swift
import SwiftResourceMeter

func probe() throws {
    var run = try Run.begin()                              // 1. the baseline, before the input exists
    let input = [UInt8](repeating: 7, count: 8_000_000)    //    the generator is part of the whole job
    try run.markBuilt()                                    // 2. optional: the input now exists
    let checksum = input.reduce(0) { $0 &+ Int($1) }       //    the operation being measured
    let measurement = try run.finish(name: "sum-8mb", outcome: .ok, extras: ["checksum": String(checksum)])  // 3. the peak
    print(measurement.line)                                // exactly one line on standard output
}
```

- ``Run/begin(clock:)`` is the baseline. ``Run/markBuilt()`` is optional; with it `runDelta` (peak minus the mark) is the
  operation's own growth, and without it a `runDelta` ceiling is an error, never a pass.
- ``Run/finish(name:outcome:extras:)`` takes the peak and the CPU and wall time. `delta` is peak minus baseline: the whole job,
  input included.
- `extras` are your own counters (fuel, document name), written as `x_<key>`. They are sizes and counts, never content.

**Extras values cannot contain spaces.** A key is printable ASCII without spaces or `=`; a value is 1 to 128 bytes of printable ASCII
without spaces. The rule is applied when `finish` runs, so a value such as the four-character code `"aac "` (trailing space) fails at
the end of a long run, not where it is written. Trim or encode it (`"aac"`, or hex) and, if the value is not a literal, check
at the start with ``Run/validate(extras:)``: it applies the same rule and measures nothing.

### Finish, then add what was measured after

``Run/finish(name:outcome:extras:)`` fixes the peak, the outcome and the extras together. For anything measured after it (the time
reference, a check of the output) call ``ResourceMeasurement/adding(extras:)``, which returns a validated copy and refuses a key
already present:

```swift
import SwiftResourceMeter

func probeWithReference() throws {
    let run = try Run.begin()
    let (_, bracket) = TimeReference.bracket { /* the operation */ }   // the reference before and after the operation
    let measured = try run.finish(name: "op", outcome: .ok)
    let complete = try measured.adding(extras: bracket.extras)          // x_ref_before_ns, x_ref_after_ns
    print(complete.line)
}
```

A budget evaluated with no `reference:` then reads each run's own reference back (``ResourceMeasurement/timeReference``). See
<doc:DeclaringAResourceBudget>.

**`markBuilt` marks memory only.** The CPU and wall time cover the whole run, from `begin` to `finish`, the input generator
included. A relative CPU or wall ceiling is therefore a bound on the whole job, not on the operation alone.

A probe prints exactly one `meter=1` line, exits 0 on success, and exits 2 for a usage error. The runner treats anything else as a
failure: a non-zero status, no line, two lines, or a line over 4096 bytes is a failing test, never a skip.

### The self-test

Every probe supports `--selftest-allocate <MiB>`, which calls ``MeterSelfTest/allocate(mebibytes:)`` and prints the line:

```swift
import SwiftResourceMeter

func selfTest(mebibytes: Int) throws {
    print(try MeterSelfTest.allocate(mebibytes: mebibytes).line)
}
```

It allocates and touches a number of bytes known before any reading, so the meter is checked against a number it did not read. A
test calls `ProbeRunner.verifyMeter(mebibytes: 64)`, which runs it in a fresh process and requires the delta to land in
`[64 MiB - 1 MiB, 64 MiB + 5%]` (the shortfall of up to 1 MiB, or half the allocation when that is smaller, allows for start-up memory the baseline high-water mark held and freed). If that fails, nothing the same meter says about your operation can be believed.

### Why a fresh process

A process that has already used more memory than the operation has a peak the operation cannot raise: measured inside a test
runner, a 64 MiB allocation reads near zero. A fresh process also has no earlier run's heap, no warmed caches and no other tests'
threads. So the runner starts a new process for every run (`run`, and each member of `runSet`), and a test never measures
in-process.

### The traps

- **Linux inherits `ru_maxrss` across `exec`.** The child's raw `ru_maxrss` starts at the launcher's peak, so a large test runner
  makes every child look as large as the runner. The primary metric on Linux is therefore `VmHWM` from `/proc/self/status`, which
  belongs to the new address space, with `ru_maxrss` as the cross-check. Each line carries `inherited`, how far the raw value began
  above the baseline, so the contamination is visible when it exists.
- **The input generator is part of the measurement.** A hand-run figure of 25 MB was really 34.8 MB once the generator that built
  the input was counted. Mark `built` after the input exists and budget `runDelta` for the operation; budget `delta` for the whole
  job. Say which one a number is.
- **Baseline placement.** A baseline taken after the input exists hides the operation's own growth, because the peak already
  includes it. Call `Run.begin()` first thing in the probe.
- **`/proc` is read with `fopen`.** Reading `/proc/self/status` with a size-from-`stat` read returns nothing, because `/proc` files
  report a size of zero. The meter reads it with `fopen` and `fgets`.
- **A peak is a high-water mark.** It only rises. It says how much memory the operation needed at its worst moment, and nothing about
  whether memory is released afterwards: a leak and a healthy cache look the same in a peak. Do not read a leak verdict into it.
- **Noise.** The whole-job `delta` repeated to within about one percent between fresh runs of the adopters' probes (a small `runDelta` varies more in relative terms); a budget compares the minimum of several.

### Where the probe lives

Put the probe in a nested `Probe/` package of your own: a separate `Package.swift` with a path dependency on your library
and a version dependency on this package (`from: "1.0.0"`). SwiftPM resolves every dependency of a manifest for each consumer, so depending on
this package from your root manifest makes your consumers resolve `swift-process-kernel` even if you import only the
dependency-free product. This package's own `Probe/` is the pattern to copy, and `scripts/run-selftest.sh` is how it is run: a
release step, not part of `swift test`.

## Topics

### Marks
- ``Run``
- ``ResourceMeasurement``
- ``Quantity``

### The self-test
- ``MeterSelfTest``

### The line
- ``ResultLine``

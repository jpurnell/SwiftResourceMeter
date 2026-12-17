# Changelog

All notable changes to this project are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed
- Tests draw their seeded randomness from SwiftDeterminism's `SplitMix64`, not a local copy (a test-only dependency; the
  library products and their dependencies are unchanged).

## [1.0.0] - 2026-12-16

### Fixed
- The self-test band now allows a shortfall below the allocation (1 MiB, or half the allocation when smaller). Found on Linux:
  the baseline high-water mark can hold start-up memory freed before the allocation, so a delta read up to 236 KiB under it in
  about 1 run in 4 (600 runs at 16 and 64 MiB).

### Added
- A Stability section (README and the DocC landing page): what 1.x keeps (public API, the `meter=1` line, `resource-budget.json`
  schemaVersion 1) and what it does not promise (the numbers, a leak verdict, cross-platform comparison, regulation or history).
- `ResourceMeasurement.adding(extras:)`: add extras after `Run.finish` (same validation as `finish`, one shared validator; a key
  already present throws the new `MeterError.duplicateExtraKey`; the line is re-checked against the maximum length).
- `Run.validate(extras:)`: check extras at a probe's start; and the no-spaces rule for values is now documented on `finish`.
- `TimeReference.extras`, `TimeReference.init?(from:)` and `ResourceMeasurement.timeReference`: the reference travels as
  `x_ref_before_ns` / `x_ref_after_ns`, and reads back as `nil` when absent or malformed.
- `Budget.evaluate(_:)` with no `reference:` uses each run's own embedded reference for relative ceilings: the run with the smallest
  time relative to its own reference decides; a bound run without one makes the quantity not measured. An explicit `reference:`
  behaves as before.
- The package scaffold and its plan.
- Phase A, the dependency-free product `SwiftResourceMeter`: `Meter` (Darwin `ru_maxrss` with a `phys_footprint_peak`
  cross-check; Linux `VmHWM` read with `fopen`/`fgets` with `ru_maxrss` x 1024 as the cross-check), CPU and wall time (the clock is
  an injectable parameter, default `ContinuousClock`), `Run` (`begin`, `markBuilt`, `finish`), `ResourceMeasurement`, `Quantity`, `Outcome`,
  `BuildConfiguration`, the `meter=1` `ResultLine` codec, `Ceiling`, `RelativeCeiling`, `Budget`, `Verdict`, `Finding`,
  `TimeReference`, `BudgetInventory` (`resource-budget.json`, schemaVersion 1) and `MeterSelfTest`; typed errors `MeterError`,
  `ResultLineError`, `InventoryError`.
- A verdict that asserted nothing (no ceiling binds the runs' configuration) is `FAILED` with "NOT ASSERTED", never a pass.

- Phase B, the runner product `SwiftResourceMeterRunner` (macOS and Linux; `ProbeRunner.isSupported` is `false` on iOS and
  visionOS, where the rest of the target does not exist and `swift-process-kernel` is not linked): `ProbeRunner` (`run`,
  `runSet`, `verifyMeter`), `ProbeLocator` and `ProbeRunner.locate` (the products-directory search from the proven SwiftExtractionRules
  launcher, listing every path tried), and the typed `ProbeError`. It spawns only through `swift-process-kernel` and keeps at most
  64 KiB of child output for an error message; every harness failure is a failing test, never a skip.
- The nested standalone package `Probe/` (the pattern an adopter copies): the dependency-free executable `meter-selftest`
  (`--selftest-allocate <MiB>`, `--spin <ms>`, `--sleep <ms>`; exit 2 for usage) and `ProbeTests`, which prove in real fresh child
  processes the 64 MiB self-test band, `cpu <= wall` for a spin, the 200 ms sleep, a budget on five fresh runs, the declared
  `Examples/resource-budget.json`, and that a larger runner does not shrink the child's delta.
- `scripts/run-selftest.sh`: runs `Probe/` in release. **It is a release step.** The root `swift test` does not run `Probe/`.
- `Examples/resource-budget.json`, and the DocC articles "Declaring a resource budget" and "Writing a probe".
- `MeterSelfTest.mebibyteRange` is public.

### Changed
- `Run.begin` now starts the wall clock before it reads the CPU counter (and `finish` already read the CPU counter before the wall
  clock), so the wall interval contains the CPU interval and a single-thread run can never report more CPU time than wall time.
  Found by the fresh-process spin test: with the old order `cpu_ns` exceeded `wall_ns` by a few microseconds in one of three runs.
- The measurement type is named `ResourceMeasurement` (it collided with Foundation's generic `Measurement`).

[Unreleased]: https://github.com/jpurnell/SwiftResourceMeter/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/jpurnell/SwiftResourceMeter/releases/tag/v1.0.0

# Changelog

All notable changes to this project are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- The package scaffold and its plan.
- Phase A, the dependency-free product `SwiftResourceMeter`: `Meter` (Darwin `ru_maxrss` with a `phys_footprint_peak`
  cross-check; Linux `VmHWM` read with `fopen`/`fgets` with `ru_maxrss` x 1024 as the cross-check), CPU and wall time (the clock is
  an injectable parameter, default `ContinuousClock`), `Run` (`begin`, `markBuilt`, `finish`), `ResourceMeasurement`, `Quantity`, `Outcome`,
  `BuildConfiguration`, the `meter=1` `ResultLine` codec, `Ceiling`, `RelativeCeiling`, `Budget`, `Verdict`, `Finding`,
  `TimeReference`, `BudgetInventory` (`resource-budget.json`, schemaVersion 1) and `MeterSelfTest`; typed errors `MeterError`,
  `ResultLineError`, `InventoryError`.
- A verdict that asserted nothing (no ceiling binds the runs' configuration) is `FAILED` with "NOT ASSERTED", never a pass.

### Changed
- The measurement type is named `ResourceMeasurement` (it collided with Foundation's generic `Measurement`).

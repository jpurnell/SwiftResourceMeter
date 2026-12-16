# ``SwiftResourceMeter``

Measure one operation's peak memory and time, and compare it with a declared resource budget.

## Overview

A package that reads, caches or accumulates data declares a resource budget in its design proposal: a number with a unit, peak and
at rest, and how it is measured. This package makes that declaration a test that can fail. It **measures and compares**; it does not
limit, throttle or kill a process, and it does no profiling, attribution or history.

A probe takes a baseline with ``Run/begin(clock:)``, optionally marks that its input exists with ``Run/markBuilt()``, and ends
with ``Run/finish(name:outcome:extras:)``, which returns a ``ResourceMeasurement``. Its ``ResourceMeasurement/line`` is the one `meter=1` line
the probe prints; ``ResultLine/parse(_:)`` reads it back. A ``Budget`` compares the **minimum** over several runs with its
ceilings and returns a ``Verdict`` that carries every number.

The peak is a kernel high-water mark: `ru_maxrss` on macOS, `VmHWM` on Linux (because `ru_maxrss` is inherited across `exec`). It is
only honest in a fresh process that does nothing else. ``MeterSelfTest`` allocates a known number of mebibytes so the meter can be
checked against a number it did not read.

Time ceilings are adaptive: a ``RelativeCeiling`` compares the operation with a ``TimeReference`` measured in the same process, so
load and a slower machine move both.

The second product, `SwiftResourceMeterRunner`, launches a probe in a fresh child process and reads its line; it exists only on
macOS and Linux and is documented in its own catalogue.

## Stability

What 1.x keeps: semantic versioning of the public API of both products; the `meter=1` result line, whose grammar is
additive-only (keys may be added, existing keys keep their meaning and units; a breaking change is `meter=2`); and
`resource-budget.json` `schemaVersion` 1 (fields may be added, none removed, and any other version is refused).

What it does not promise:
- **The numbers.** They depend on the machine, OS, toolchain and build configuration. A budget is a bound chosen after measuring,
  on the minimum of several fresh runs.
- **A leak verdict.** A peak is a high-water mark (`ru_maxrss`, `VmHWM`); it cannot say whether memory is released afterwards.
- **Cross-platform comparability.** Linux `VmHWM` and macOS `ru_maxrss` are not the same counter; do not compare across platforms.
- **Regulation, attribution, profiling or history.** It measures and compares one operation, nothing else.

| Platform | Status |
|---|---|
| macOS 14+ | verified: library, runner and the fresh-process `Probe/` |
| Linux | verified: library, runner and `Probe/` |
| iOS 17+, visionOS 1+ | the library only (in-process measuring); the runner is unsupported |

## Topics

### Articles
- <doc:DeclaringAResourceBudget>
- <doc:WritingAProbe>

### Measuring
- ``Run``
- ``ResourceMeasurement``
- ``Quantity``
- ``Outcome``
- ``BuildConfiguration``
- ``CrossCheck``
- ``MeterSelfTest``

### The result line
- ``ResultLine``
- ``ResultLineError``

### Budgets
- ``Budget``
- ``Ceiling``
- ``RelativeCeiling``
- ``Verdict``
- ``Finding``
- ``TimeReference``

### The declaration file
- ``BudgetInventory``
- ``InventoryError``

### Errors
- ``MeterError``

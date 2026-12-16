# ``SwiftResourceMeterRunner``

Launch a probe in a fresh child process and read the one result line it prints.

## Overview

A measurement is only honest in a process that did nothing else. ``ProbeRunner`` starts a new process for every run, through
`swift-process-kernel` (both pipes drained concurrently, a deadline, and the whole process group terminated when it expires), and
parses the `meter=1` line the probe printed with the dependency-free `SwiftResourceMeter` product.

Every way a run can fail is a ``ProbeError`` and a failing test, never a skip: the executable is missing (every path tried is
listed), it cannot launch, it times out, it exits non-zero, it prints no line, two lines, a line over the maximum length, or a
line that does not parse, or its self-test reads outside its known band.

The runner exists only on macOS and Linux. On iOS and visionOS, which cannot start a child process, ``ProbeRunner/isSupported`` is
`false` and nothing else of the target exists. The articles "Declaring a resource budget" and "Writing a probe" in the
`SwiftResourceMeter` documentation show it used end to end.

## Topics

### Running a probe
- ``ProbeRunner``
- ``ProbeLocator``

### Failures
- ``ProbeError``

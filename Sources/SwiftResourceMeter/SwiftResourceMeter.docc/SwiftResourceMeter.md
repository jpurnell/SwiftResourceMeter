# ``SwiftResourceMeter``

Measure one operation in a fresh process and compare it with a declared resource budget.

## Overview

A package that reads, caches or accumulates data declares a resource budget in its design proposal: a number with a unit,
peak and at rest, and how it is measured. This package is planned to make that declaration a test that can fail: measure one
operation's peak memory in a fresh process, the same way on macOS and Linux, and assert it against the budget.

The package is scaffolded and planned; nothing is built yet. The plan is in the project's companion repository.

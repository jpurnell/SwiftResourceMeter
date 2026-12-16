#!/bin/sh
# Run the fresh-process self-test and its tests, in release. Safe to re-run.
#
# The root package's `swift test` does NOT run Probe/: it is a separate package, so the public library publishes no extra product
# for it and a consumer of the library never resolves it. That also makes it easy to forget. It is a RELEASE STEP: run this before
# tagging a release and record the figures (the lines starting SELFTEST, SPIN, SLEEP, FIVE RUNS, CONTAMINATION, DECLARED) in the
# session summary.

set -eu
cd "$(git rev-parse --show-toplevel)"

swift test -c release --package-path Probe
swift build -c release --package-path Probe --product meter-selftest
echo "result line (64 MiB self-test, a fresh process):"
"$(swift build -c release --package-path Probe --show-bin-path)/meter-selftest" --selftest-allocate 64

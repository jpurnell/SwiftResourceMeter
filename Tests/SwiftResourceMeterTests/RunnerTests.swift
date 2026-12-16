import Foundation
import Testing
import SwiftResourceMeter
import SwiftResourceMeterRunner
#if os(macOS) || os(Linux)
import ProcessKernel
#endif

/// The runner's harness-failure tests. A child is simulated with `/bin/sh -c`, so no fixture executable is needed.
/// Every harness failure is a FAILING test of the runner's contract, never a skip.
#if os(macOS) || os(Linux)

private let shell = URL(fileURLWithPath: "/bin/sh")

/// A valid result line (the design proposal's validation trace) and the measurement it must parse to.
private let traceLine =
    "meter=1 name=t config=release os=macos arch=arm64 metric=ru_maxrss unit=bytes baseline=5603328 inherited=0 "
    + "peak=49004544 delta=43401216 xcheck_metric=phys_footprint_peak xcheck_baseline=1671576 xcheck_peak=44810696 "
    + "cpu_ns=112000000 wall_ns=119000000 outcome=ok"

private let traceMeasurement = ResourceMeasurement(
    name: "t", configuration: .release, os: "macos", architecture: "arm64", metric: "ru_maxrss",
    baselineBytes: 5_603_328, builtBytes: nil, peakBytes: 49_004_544, inheritedBytes: 0,
    crossCheck: CrossCheck(metric: "phys_footprint_peak", baselineBytes: 1_671_576, peakBytes: 44_810_696),
    cpuNanoseconds: 112_000_000, wallNanoseconds: 119_000_000, outcome: .ok, extras: [:])

/// A line whose `delta` is exactly `delta` bytes (baseline 1000), named as the self-test names its lines.
private func selfTestLine(delta: UInt64) -> String {
    "meter=1 name=allocate-64mib config=release os=macos arch=arm64 metric=ru_maxrss unit=bytes baseline=1000 inherited=0 "
        + "peak=\(1_000 + delta) delta=\(delta) cpu_ns=1 wall_ns=1 outcome=ok"
}

private func echoing(_ line: String) -> String { "printf '%s\\n' '\(line)'" }

/// The error a call throws, or nil if it returned.
private func thrown(_ body: () throws -> Void) -> ProbeError? {
    do {
        try body()
        return nil
    } catch let error as ProbeError {
        return error
    } catch {
        Issue.record("a ProbeError was expected, got \(error)")
        return nil
    }
}

/// The case name of an error, so a test can assert which failure it is without matching its payload.
private func kind(_ error: ProbeError?) -> String {
    switch error {
    case nil: return "none"
    case .executableNotFound?: return "executableNotFound"
    case .launchFailed?: return "launchFailed"
    case .timedOut?: return "timedOut"
    case .exitedNonZero?: return "exitedNonZero"
    case .noResultLine?: return "noResultLine"
    case .tooManyLines?: return "tooManyLines"
    case .outputTooLarge?: return "outputTooLarge"
    case .malformed?: return "malformed"
    case .selfTestOutOfBand?: return "selfTestOutOfBand"
    case .invalidArgument?: return "invalidArgument"
    }
}

private func kind(_ result: Result<ResourceMeasurement, ProbeError>) -> String {
    switch result {
    case .success: return "success"
    case .failure(let error): return kind(error)
    }
}

extension AllTests {
    @Suite("ProbeRunner: harness failures and the happy path, through /bin/sh")
    struct RunnerHarnessTests {
        private func run(_ script: String, timeout: Duration = .seconds(30)) -> Result<ResourceMeasurement, ProbeError> {
            do {
                return .success(try ProbeRunner(executable: shell, timeout: timeout).run(["-c", script]))
            } catch {
                return .failure(error)
            }
        }

        @Test("The runner is supported on this platform")
        func supported() {
            #expect(ProbeRunner.isSupported)
        }

        @Test("A valid line printed by the child parses and equals the expected measurement")
        func validLine() throws {
            let measurement = try ProbeRunner(executable: shell).run(["-c", echoing(traceLine)])
            #expect(measurement == traceMeasurement)
            #expect(try measurement.delta() == 43_401_216)
        }

        @Test("Diagnostics on stderr are merged and do not break a run whose line is on stdout")
        func stderrNoiseBeforeLine() throws {
            let measurement = try ProbeRunner(executable: shell).run(["-c", "echo noise >&2; \(echoing(traceLine)); echo more >&2"])
            #expect(measurement == traceMeasurement)
        }

        @Test("A child that exits non-zero fails the run even though it printed a valid line, and carries the status and output")
        func exitsNonZero() {
            let result = run("\(echoing(traceLine)); echo 'went wrong' >&2; exit 3")
            guard case .failure(.exitedNonZero(let status, let output)) = result else {
                Issue.record("expected exitedNonZero, got \(result)")
                return
            }
            #expect(status == 3)
            #expect(output.contains("went wrong"), "stderr is merged into the carried output: \(output)")
            #expect(output.contains("meter=1"))
        }

        @Test("A child that prints nothing is noResultLine with empty output")
        func printsNothing() {
            #expect(run("true") == .failure(.noResultLine(output: "")))
        }

        @Test("A child that prints garbage is noResultLine and carries the garbage")
        func printsGarbage() {
            #expect(run("echo 'hello world, no result here'") == .failure(.noResultLine(output: "hello world, no result here")))
        }

        @Test("A line that starts like a result but is malformed carries the codec's reason and the line")
        func malformedLine() {
            let result = run("echo 'meter=1 name=t this-has-no-equals'")
            guard case .failure(.malformed(let reason, let line)) = result else {
                Issue.record("expected malformed, got \(result)")
                return
            }
            #expect(reason == .malformedField("this-has-no-equals"))
            #expect(line.hasPrefix("meter=1 name=t"))
        }

        @Test("Two result lines are too many, whether or not they are equal")
        func twoLines() {
            let line = echoing(traceLine)
            #expect(run("\(line); \(line)") == .failure(.tooManyLines(count: 2)))
            #expect(run("\(line); \(echoing(selfTestLine(delta: 5)))") == .failure(.tooManyLines(count: 2)))
        }

        @Test("A result line over the codec's maximum length is outputTooLarge with its length")
        func overLongLine() {
            let result = run("printf 'meter=1 x_a=%05000d\\n' 0")
            guard case .failure(.outputTooLarge(let length, let maximum)) = result else {
                Issue.record("expected outputTooLarge, got \(result)")
                return
            }
            #expect(maximum == ResultLine.maximumLength)
            #expect(length == "meter=1 x_a=".utf8.count + 5_000)
        }

        @Test("A line exactly at the maximum length is not rejected for length; the codec judges it")
        func lineAtMaximum() {
            let prefix = "meter=1 x_a="
            let padding = ResultLine.maximumLength - prefix.utf8.count
            let result = run("printf 'meter=1 x_a=%0\(padding)d\\n' 0")
            #expect(kind(result) != "outputTooLarge", "a line of exactly the maximum was called too large")
            #expect(kind(result) == "malformed", "the codec, not the length check, judges it: \(kind(result))")
        }

        @Test("Child output kept for an error message is bounded to 64 KiB")
        func outputBounded() {
            let result = run("head -c 300000 /dev/zero | tr '\\0' 'x'; echo; exit 1")
            guard case .failure(.exitedNonZero(_, let output)) = result else {
                Issue.record("expected exitedNonZero, got \(result)")
                return
            }
            #expect(output.utf8.count <= ProbeRunner.outputLimit + 200, "kept \(output.utf8.count) bytes")
            #expect(output.utf8.count >= ProbeRunner.outputLimit)
            #expect(output.contains("truncated"))
        }

        @Test("A child that hangs past the timeout is reported as timedOut, with what it had said, and is terminated")
        func hangIsTerminated() throws {
            let result = run("echo started; sleep 7331", timeout: .milliseconds(700))
            guard case .failure(.timedOut(let output)) = result else {
                Issue.record("expected timedOut, got \(result)")
                return
            }
            #expect(output.contains("started"))
            // No process of the run may be left: the sleep is the child's child.
            let leftovers = try ProcessRunner.run("/usr/bin/pgrep", arguments: ["-f", "sleep 7331"], timeout: 10)
            #expect(leftovers.exitCode == 1, "a process from the timed-out run is still alive: \(leftovers.stdout)")
            if leftovers.exitCode == 0 {
                _ = try? ProcessRunner.run("/usr/bin/pkill", arguments: ["-f", "sleep 7331"], timeout: 10)
            }
        }

        @Test("An executable path that does not exist is executableNotFound naming the path")
        func missingExecutable() {
            let runner = ProbeRunner(executable: URL(fileURLWithPath: "/nonexistent/dir/probe"))
            #expect(thrown { _ = try runner.run([]) } == .executableNotFound(searched: ["/nonexistent/dir/probe"]))
        }

        @Test("A file that exists but cannot be executed is launchFailed or a non-zero exit, never a result")
        func unlaunchable() throws {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("srm-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("not-a-program")
            try Data("this is not a program\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            let error = thrown { _ = try ProbeRunner(executable: file).run([]) }
            #expect(["launchFailed", "exitedNonZero", "noResultLine"].contains(kind(error)), "got \(String(describing: error))")
        }

        @Test("runSet starts a fresh process for every run, in sequence")
        func runSetIsFreshAndSequential() throws {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("srm-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let log = directory.appendingPathComponent("starts").path
            let runs = try ProbeRunner(executable: shell).runSet(["-c", "echo $$ >> '\(log)'; \(echoing(traceLine))"], runs: 3)
            #expect(runs == [traceMeasurement, traceMeasurement, traceMeasurement])
            let pids = try String(contentsOfFile: log, encoding: .utf8).split(whereSeparator: \.isNewline)
            #expect(pids.count == 3)
            #expect(Set(pids).count == 3, "three runs must be three different processes: \(pids)")
        }

        @Test("runSet stops at the first failing run and reports that run's error")
        func runSetStops() throws {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("srm-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let log = directory.appendingPathComponent("starts").path
            let runner = ProbeRunner(executable: shell)
            let error = thrown { _ = try runner.runSet(["-c", "echo x >> '\(log)'; exit 4"], runs: 5) }
            #expect(error == .exitedNonZero(status: 4, output: ""))
            #expect(try String(contentsOfFile: log, encoding: .utf8).split(whereSeparator: \.isNewline).count == 1)
        }

        @Test("runSet refuses a run count below one, and runs beyond the maximum")
        func runSetCounts() {
            let runner = ProbeRunner(executable: shell)
            #expect(thrown { _ = try runner.runSet(["-c", "true"], runs: 0) } == .invalidArgument("runs must be from 1 to 1000, not 0"))
            #expect(thrown { _ = try runner.runSet(["-c", "true"], runs: -2) } == .invalidArgument("runs must be from 1 to 1000, not -2"))
            #expect(thrown { _ = try runner.runSet(["-c", "true"], runs: 1_001) } == .invalidArgument("runs must be from 1 to 1000, not 1001"))
        }

        @Test("A timeout that is not positive and finite is refused before anything runs")
        func badTimeout() {
            let runner = ProbeRunner(executable: shell, timeout: .zero)
            #expect(kind(thrown { _ = try runner.run(["-c", "true"]) }) == "invalidArgument")
        }
    }

    @Suite("ProbeRunner.verifyMeter: the self-test band, through /bin/sh")
    struct VerifyMeterTests {
        private let band64 = (minimum: UInt64(67_108_864), maximum: UInt64(70_464_307))

        private func verify(delta: UInt64, mebibytes: Int = 64, tolerance: Double = 0.05) -> ProbeError? {
            let runner = ProbeRunner(executable: shell)
            // The shell ignores the argument words it is given after the script, which are the self-test's.
            let script = echoing(selfTestLine(delta: delta))
            return thrown { try runner.verifyMeter(mebibytes: mebibytes, tolerance: tolerance, arguments: ["-c", script]) }
        }

        @Test("A delta at the allocation, and one at the top of the band, are accepted")
        func edgesAccepted() {
            #expect(verify(delta: band64.minimum) == nil)
            #expect(verify(delta: band64.maximum) == nil)
            #expect(verify(delta: 67_141_632) == nil)
        }

        @Test("A delta one byte below the allocation, or one above the band, is selfTestOutOfBand with the numbers")
        func edgesRejected() {
            #expect(verify(delta: band64.minimum - 1) == .selfTestOutOfBand(observed: band64.minimum - 1, minimum: band64.minimum, maximum: band64.maximum))
            #expect(verify(delta: band64.maximum + 1) == .selfTestOutOfBand(observed: band64.maximum + 1, minimum: band64.minimum, maximum: band64.maximum))
        }

        @Test("A delta of zero or of an absurd size is rejected, so no reading is accepted by default")
        func anyDeltaIsNotAccepted() {
            for delta: UInt64 in [0, 1, 1_000, 33_554_432, 1 << 40] {
                #expect(kind(verify(delta: delta)) == "selfTestOutOfBand", "a delta of \(delta) was accepted for a 64 MiB self-test")
            }
        }

        @Test("A wider tolerance widens the band")
        func tolerance() {
            #expect(verify(delta: 75_000_000, tolerance: 0.2) == nil)
            #expect(kind(verify(delta: 75_000_000, tolerance: 0.05)) == "selfTestOutOfBand")
        }

        @Test("Unusable arguments are invalidArgument, not a pass")
        func badArguments() {
            #expect(kind(verify(delta: band64.minimum, mebibytes: 0)) == "invalidArgument", "0 MiB")
            #expect(kind(verify(delta: band64.minimum, mebibytes: 4_097)) == "invalidArgument", "4097 MiB")
            #expect(kind(verify(delta: band64.minimum, tolerance: -0.1)) == "invalidArgument", "a negative tolerance")
            #expect(kind(verify(delta: band64.minimum, tolerance: 1.5)) == "invalidArgument", "a tolerance over 1")
            #expect(kind(verify(delta: band64.minimum, tolerance: .nan)) == "invalidArgument", "a NaN tolerance")
        }

        @Test("A child whose self-test exits non-zero fails verifyMeter with the harness error, not a band error")
        func harnessErrorPropagates() {
            let runner = ProbeRunner(executable: shell)
            #expect(thrown { try runner.verifyMeter(mebibytes: 64, arguments: ["-c", "exit 2"]) } == .exitedNonZero(status: 2, output: ""))
        }
    }

    @Suite("ProbeRunner.locate: the products-directory search")
    struct LocateTests {
        private func scratch() throws -> URL {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("srm-\(UUID().uuidString)").resolvingSymlinksInPath()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory
        }

        private func makeExecutable(_ url: URL) throws {
            try Data("#!/bin/sh\n".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }

        @Test("An executable beside an anchor is found in the anchor's parent directory")
        func foundBesideAnchor() throws {
            let directory = try scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            try makeExecutable(directory.appendingPathComponent("my-probe"))
            let anchor = directory.appendingPathComponent("Tests.xctest")
            #expect(try ProbeRunner.locate("my-probe", anchors: [anchor]) == directory.appendingPathComponent("my-probe"))
        }

        @Test("A symlinked anchor is followed: the real products directory is searched as well")
        func symlinkedAnchor() throws {
            let real = try scratch()
            let links = try scratch()
            defer {
                try? FileManager.default.removeItem(at: real)
                try? FileManager.default.removeItem(at: links)
            }
            try makeExecutable(real.appendingPathComponent("my-probe"))
            let target = real.appendingPathComponent("Tests.xctest")
            try Data().write(to: target)
            let link = links.appendingPathComponent("Tests.xctest")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
            let found = try ProbeRunner.locate("my-probe", anchors: [link])
            #expect(found.resolvingSymlinksInPath() == real.appendingPathComponent("my-probe"))
        }

        @Test("A file that is not executable is not a probe")
        func notExecutable() throws {
            let directory = try scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            try Data("x".utf8).write(to: directory.appendingPathComponent("my-probe"))
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: directory.appendingPathComponent("my-probe").path)
            #expect(kind(thrown { _ = try ProbeRunner.locate("my-probe", anchors: [directory.appendingPathComponent("a")]) }) == "executableNotFound")
        }

        @Test("A directory of the right name is not a probe")
        func directoryIsNotAProbe() throws {
            let directory = try scratch()
            defer { try? FileManager.default.removeItem(at: directory) }
            try FileManager.default.createDirectory(at: directory.appendingPathComponent("my-probe"), withIntermediateDirectories: true)
            #expect(kind(thrown { _ = try ProbeRunner.locate("my-probe", anchors: [directory.appendingPathComponent("a")]) }) == "executableNotFound")
        }

        @Test("Failure lists every path tried, each directory once, plain before symlink-resolved")
        func failureListsEveryPath() throws {
            let one = try scratch()
            let two = try scratch()
            defer {
                try? FileManager.default.removeItem(at: one)
                try? FileManager.default.removeItem(at: two)
            }
            let anchors = [one.appendingPathComponent("a"), two.appendingPathComponent("b"), one.appendingPathComponent("c")]
            let error = thrown { _ = try ProbeRunner.locate("my-probe", anchors: anchors) }
            #expect(error == .executableNotFound(searched: [one.appendingPathComponent("my-probe").path, two.appendingPathComponent("my-probe").path]))
            #expect(error.map { "\($0)" }?.contains(one.path) == true, "the description names the directories searched")
        }

        @Test("With no anchors there is nothing to search and that is an error, not a skip")
        func noAnchors() {
            #expect(thrown { _ = try ProbeRunner.locate("my-probe", anchors: []) } == .executableNotFound(searched: []))
        }

        @Test("The default anchors name the test bundle, the main bundle and the launched binary")
        func defaultAnchors() {
            let anchors = ProbeLocator.anchors(for: BundleAnchor.self)
            #expect(anchors.count >= 2)
            #expect(anchors.contains { $0.path == URL(fileURLWithPath: CommandLine.arguments[0]).path })
        }

        private final class BundleAnchor {}
    }

    @Suite("ProbeError descriptions are actionable")
    struct ErrorTests {
        @Test("Every case names what happened and carries its evidence")
        func descriptions() {
            let cases: [(ProbeError, [String])] = [
                (.executableNotFound(searched: ["/a/p", "/b/p"]), ["/a/p", "/b/p"]),
                (.launchFailed("no such thing"), ["no such thing"]),
                (.timedOut(output: "partial words"), ["partial words", "terminated"]),
                (.exitedNonZero(status: 9, output: "boom"), ["9", "boom"]),
                (.noResultLine(output: "chatter"), ["chatter", "meter="]),
                (.tooManyLines(count: 3), ["3"]),
                (.outputTooLarge(length: 5000, maximum: 4096), ["5000", "4096"]),
                (.malformed(.missingKey("peak"), line: "meter=1 broken"), ["peak", "meter=1 broken"]),
                (.selfTestOutOfBand(observed: 7, minimum: 100, maximum: 200), ["7", "100", "200"]),
                (.invalidArgument("runs must be positive"), ["runs must be positive"]),
            ]
            for (error, fragments) in cases {
                let text = "\(error)"
                for fragment in fragments { #expect(text.contains(fragment), "\(text) lacks \(fragment)") }
            }
        }
    }
}

#else

extension AllTests {
    @Suite("ProbeRunner on a platform that cannot spawn a child process")
    struct RunnerUnsupportedTests {
        @Test("isSupported is false here: iOS and visionOS cannot start a child process")
        func notSupported() {
            #expect(!ProbeRunner.isSupported)
        }

        @Test(
            "The runner's harness tests are DISABLED on this platform",
            .disabled("iOS and visionOS cannot spawn a child process, so ProbeRunner has no run() here; the harness tests run on macOS and Linux")
        )
        func harnessTestsDisabled() {
            #expect(!ProbeRunner.isSupported)
        }
    }
}

#endif

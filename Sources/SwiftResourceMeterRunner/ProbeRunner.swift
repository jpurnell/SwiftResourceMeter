import Foundation

/// Runs a probe executable in a fresh child process and reads the one result line it prints.
///
/// A measurement is only honest in a process that did nothing else, so the runner starts a new process for every run
/// (``run(_:)``) and every member of a set (``runSet(_:runs:)``). It spawns only through `swift-process-kernel`: both pipes
/// are drained concurrently, the child has a deadline, and on expiry its whole process group is terminated.
///
/// ``isSupported`` is `false` on iOS and visionOS, which cannot start a child process; nothing else of the runner exists there.
///
/// ```swift
/// final class Anchor {}
/// let anchors = ProbeLocator.anchors(for: Anchor.self)
/// let runner = ProbeRunner(executable: try ProbeRunner.locate("my-probe", anchors: anchors))
/// let runs = try runner.runSet([])
/// ```
public struct ProbeRunner: Sendable {
    /// Whether this platform can start a child process: `true` on macOS and Linux, `false` on iOS and visionOS.
    public static var isSupported: Bool {
        #if os(macOS) || os(Linux)
        return true
        #else
        return false
        #endif
    }

    #if os(macOS) || os(Linux)

    /// The most child output kept for an error message, in bytes. Longer output is cut and says so.
    public static let outputLimit = 65_536

    /// The most runs one ``runSet(_:runs:)`` accepts.
    public static let maximumRuns = 1_000

    /// The probe executable.
    public let executable: URL
    /// How long one run may take before the child is terminated.
    public let timeout: Duration

    /// Creates a runner for `executable`.
    ///
    /// - Parameters:
    ///   - executable: the probe, for example from ``locate(_:anchors:)``.
    ///   - timeout: how long one run may take (default two minutes). It must be positive.
    public init(executable: URL, timeout: Duration = .seconds(120)) {
        self.executable = executable
        self.timeout = timeout
    }

    #endif
}

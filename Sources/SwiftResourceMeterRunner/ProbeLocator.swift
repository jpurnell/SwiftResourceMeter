#if os(macOS) || os(Linux)

import Foundation

/// Finds a probe executable beside the test that launches it.
///
/// **Locating under `swift test`.** SwiftPM builds the probe into the same products directory as the test bundle (a test
/// target that depends on the probe always builds it first). The directory is found from anchors, because the test host differs:
/// on macOS the test bundle is `<products>/<Package>PackageTests.xctest`, so its parent is the products directory; on Linux the
/// test binary is `<products>/<Package>PackageTests.xctest` itself and `CommandLine.arguments[0]` is its path; `Bundle.main` is a
/// third anchor. For each anchor the search covers its parent directory and, because a products directory is often reached
/// through a symlink, the same directory with symlinks resolved. Nothing depends on the location of the source file, and the
/// search follows the configuration (debug or release) because the products directory does.
///
/// If no candidate holds a runnable file the call throws ``ProbeError/executableNotFound(searched:)`` listing every path tried.
public enum ProbeLocator {
    /// The anchors a test normally passes: the bundle that holds `bundleClass`, the main bundle, and the launched binary.
    ///
    /// - Parameter bundleClass: any class declared in the test target (`final class Anchor {}`).
    public static func anchors(for bundleClass: AnyClass) -> [URL] {
        var anchors = [Bundle(for: bundleClass).bundleURL, Bundle.main.bundleURL]
        if let first = CommandLine.arguments.first {
            anchors.append(URL(fileURLWithPath: first))
        }
        return anchors
    }

    /// The directories searched for `anchors`, each once, in order: each anchor's parent, that parent with symlinks resolved,
    /// and the parent of the anchor with symlinks resolved.
    public static func candidateDirectories(anchors: [URL]) -> [URL] {
        var seen = Set<String>()
        var directories: [URL] = []
        for anchor in anchors {
            let parent = anchor.deletingLastPathComponent()
            let candidates = [parent, parent.resolvingSymlinksInPath(), anchor.resolvingSymlinksInPath().deletingLastPathComponent()]
            for directory in candidates where seen.insert(directory.path).inserted {
                directories.append(directory)
            }
        }
        return directories
    }

    /// Finds the executable file `name` in the first candidate directory of `anchors` that holds one.
    ///
    /// - Throws: ``ProbeError/executableNotFound(searched:)`` with every path tried.
    public static func locate(_ name: String, anchors: [URL]) throws(ProbeError) -> URL {
        let candidates = candidateDirectories(anchors: anchors).map { $0.appendingPathComponent(name) }
        for candidate in candidates where isRunnableFile(candidate) {
            return candidate
        }
        throw .executableNotFound(searched: candidates.map(\.path))
    }

    /// Whether `url` is an executable regular file (a directory has the execute bit and is not a program).
    static func isRunnableFile(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else { return false }
        return FileManager.default.isExecutableFile(atPath: url.path)
    }
}

#endif

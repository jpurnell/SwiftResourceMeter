/// The build configuration a measurement was taken under.
///
/// A ceiling binds one configuration: a debug build is slower and larger than a release build, so a debug ceiling is a
/// sanity bound and a release ceiling is the budget.
public enum BuildConfiguration: String, Sendable, Codable, Equatable {
    /// A build with assertions and without optimisation (`DEBUG` defined).
    case debug
    /// An optimised build.
    case release

    /// The configuration this module was compiled in.
    public static var current: BuildConfiguration {
        #if DEBUG
        return .debug
        #else
        return .release
        #endif
    }
}

/// The operating system and architecture, as the result line labels them.
enum Platform {
    static var os: String {
        #if os(macOS)
        return "macos"
        #elseif os(Linux)
        return "linux"
        #elseif os(iOS)
        return "ios"
        #elseif os(visionOS)
        return "visionos"
        #else
        return "other"
        #endif
    }

    static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "other"
        #endif
    }
}

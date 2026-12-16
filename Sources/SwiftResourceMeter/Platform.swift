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

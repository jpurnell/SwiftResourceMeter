#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// CPU time, as `getrusage(RUSAGE_SELF)` reports it.
enum CPUTime {
    private static let nanosecondsPerSecond: UInt64 = 1_000_000_000
    private static let nanosecondsPerMicrosecond: UInt64 = 1_000

    /// User plus system time, in nanoseconds, from seconds and microseconds; `nil` for a negative component or an overflow.
    static func nanoseconds(userSeconds: Int, userMicroseconds: Int, systemSeconds: Int, systemMicroseconds: Int) -> UInt64? {
        guard let user = nanoseconds(seconds: userSeconds, microseconds: userMicroseconds),
              let system = nanoseconds(seconds: systemSeconds, microseconds: systemMicroseconds) else { return nil }
        let (total, overflow) = user.addingReportingOverflow(system)
        return overflow ? nil : total
    }

    private static func nanoseconds(seconds: Int, microseconds: Int) -> UInt64? {
        guard seconds >= 0, microseconds >= 0 else { return nil }
        let (fromSeconds, secondsOverflow) = UInt64(seconds).multipliedReportingOverflow(by: nanosecondsPerSecond)
        let (fromMicroseconds, microsecondsOverflow) = UInt64(microseconds).multipliedReportingOverflow(by: nanosecondsPerMicrosecond)
        guard !secondsOverflow, !microsecondsOverflow else { return nil }
        let (total, overflow) = fromSeconds.addingReportingOverflow(fromMicroseconds)
        return overflow ? nil : total
    }

    /// This process's CPU time so far (user plus system, all threads), in nanoseconds, or `nil` if the call fails.
    static func processNanoseconds() -> UInt64? {
        var usage = rusage()
        #if canImport(Darwin)
        let who = RUSAGE_SELF
        #else
        let who = __rusage_who_t(RUSAGE_SELF.rawValue)
        #endif
        guard getrusage(who, &usage) == 0 else { return nil }
        return nanoseconds(
            userSeconds: Int(usage.ru_utime.tv_sec), userMicroseconds: Int(usage.ru_utime.tv_usec),
            systemSeconds: Int(usage.ru_stime.tv_sec), systemMicroseconds: Int(usage.ru_stime.tv_usec))
    }
}

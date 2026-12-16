import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Reads the process's peak memory, in bytes, with the same call on every platform.
///
/// **The primary metric is `ru_maxrss` on Darwin and `VmHWM` on Linux.** `ru_maxrss` is the peak resident size from
/// `getrusage(RUSAGE_SELF)`: the kernel reports it in **bytes on macOS** and in **kilobytes on Linux**, and every number
/// this package writes is bytes. On Linux the primary is `VmHWM` (the kernel's high-water mark of the process's own address
/// space, from `/proc/self/status`) because `ru_maxrss` **is inherited across `exec`**: a probe launched by a large test
/// runner starts with the *runner's* peak in `ru_maxrss`, so a baseline read from it is too high and every delta shrinks.
/// `VmHWM` belongs to the new address space.
///
/// A peak is a high-water mark: monotone, never falling. A *delta* of two readings is the growth of the high-water mark,
/// which is exactly what a peak budget bounds. It is not the live size, so it cannot say whether memory is released.
///
/// **The cross-check** is a second reading of the same quantity through a different kernel interface, so a unit or interface
/// mistake in the primary cannot go unseen. On macOS it is `ledger_phys_footprint_peak` from `task_info(TASK_VM_INFO)` (what
/// Xcode and Instruments show); on Linux it is the raw `ru_maxrss`.
enum Meter {
    private static let bytesPerKilobyte: UInt64 = 1_024

    /// Bytes from a kilobyte count, or `nil` if the product overflows. The one place the Linux x1024 happens.
    static func bytes(kilobytes: UInt64) -> UInt64? {
        let (bytes, overflow) = kilobytes.multipliedReportingOverflow(by: bytesPerKilobyte)
        return overflow ? nil : bytes
    }

    /// The size, in bytes, of a raw `ru_maxrss`: bytes on Darwin, kilobytes on Linux. Negative is not a size.
    static func maxRSSBytes(raw: Int) -> UInt64? {
        guard raw >= 0 else { return nil }
        #if canImport(Darwin)
        return UInt64(raw)
        #else
        return bytes(kilobytes: UInt64(raw))
        #endif
    }

    /// The kilobyte count of `field` (for example `VmHWM:`) in the text of a `/proc/self/status`-shaped file, or `nil`.
    static func statusKilobytes(_ field: String, in text: String) -> UInt64? {
        for line in text.split(whereSeparator: \.isNewline) where line.hasPrefix(field) {
            guard let digits = line.dropFirst(field.count).split(whereSeparator: \.isWhitespace).first else { return nil }
            return UInt64(digits)
        }
        return nil
    }

    /// The raw `ru_maxrss` in bytes (Linux: includes the launcher's peak across `exec`), or `nil` if the call fails.
    static func rawPeakBytes() -> UInt64? {
        var usage = rusage()
        #if canImport(Darwin)
        let who = RUSAGE_SELF
        #else
        // Glibc imports the constant as an enumeration case; the function takes the underlying integer.
        let who = __rusage_who_t(RUSAGE_SELF.rawValue)
        #endif
        guard getrusage(who, &usage) == 0 else { return nil }
        return maxRSSBytes(raw: Int(usage.ru_maxrss))
    }

    /// The primary peak, in bytes: `ru_maxrss` on Darwin, `VmHWM` on Linux. `nil` if it cannot be read; there is no fallback to
    /// a different metric under the same label.
    static func primaryPeakBytes() -> UInt64? {
        #if canImport(Darwin)
        return rawPeakBytes()
        #else
        return processStatusKilobytes("VmHWM:").flatMap { bytes(kilobytes: $0) }
        #endif
    }

    /// The name of the primary metric on this platform.
    static var primaryMetric: String {
        #if canImport(Darwin)
        return "ru_maxrss"
        #else
        return "VmHWM"
        #endif
    }

    /// The name of the cross-check metric on this platform.
    static var crossCheckMetric: String {
        #if canImport(Darwin)
        return "phys_footprint_peak"
        #else
        return "ru_maxrss"
        #endif
    }

    /// The cross-check peak, in bytes, or `nil` where the read fails.
    static func crossCheckPeakBytes() -> UInt64? {
        #if canImport(Darwin)
        // The structure is packed on 4-byte boundaries, so the 64-bit field is read from the raw words at its offset rather
        // than through the imported (aligned) layout.
        guard let offset = MemoryLayout<task_vm_info_data_t>.offset(of: \.ledger_phys_footprint_peak) else { return nil }
        let wordCount = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
        var words = [integer_t](repeating: 0, count: wordCount)
        var count = mach_msg_type_number_t(wordCount)
        guard task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), &words, &count) == KERN_SUCCESS else { return nil }
        let index = offset / MemoryLayout<integer_t>.size
        guard index + 1 < words.count else { return nil }
        return UInt64(words[index + 1]) << 32 | UInt64(UInt32(bitPattern: words[index]))
        #else
        return rawPeakBytes()
        #endif
    }

    #if !canImport(Darwin)
    private static let maximumStatusLines = 512
    private static let statusLineBuffer = 512

    /// One `kB` field of `/proc/self/status`, in kilobytes, or `nil`. `/proc` files report a size of zero, and Foundation's
    /// whole-file readers trust the reported size, so the file is read with `fopen` and `fgets` until end of file or the line bound.
    static func processStatusKilobytes(_ field: String) -> UInt64? {
        guard let file = fopen("/proc/self/status", "r") else { return nil }
        defer { fclose(file) }
        var buffer = [CChar](repeating: 0, count: statusLineBuffer)
        for _ in 0..<maximumStatusLines {
            guard fgets(&buffer, Int32(statusLineBuffer), file) != nil else { return nil }
            let line = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if line.hasPrefix(field) { return statusKilobytes(field, in: line) }
        }
        return nil
    }
    #endif
}

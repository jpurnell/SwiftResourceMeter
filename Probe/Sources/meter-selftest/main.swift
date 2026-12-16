import Foundation
import SwiftResourceMeter

// meter-selftest: the dogfood probe for SwiftResourceMeter.
//
// It measures itself, in a process that does nothing else, and prints exactly ONE result line (`meter=1 ...`) on standard output.
//
// Modes (exactly one):
//   --selftest-allocate <MiB>   allocate and touch a known number of MiB (1 to 4096) with MeterSelfTest, so the meter is checked
//                               against a number it did not read
//   --spin <ms>                 burn CPU on one thread for about that many milliseconds
//   --sleep <ms>                sleep for that many milliseconds, using no CPU
//
// Exit status: 0 with the line on success; 2 for a usage error (a message on standard error and nothing on standard output);
// 1 if the meter itself fails.

private let program = "meter-selftest"
private let maximumMilliseconds = 600_000

private enum Mode {
    case allocate(mebibytes: Int)
    case spin(milliseconds: Int)
    case sleep(milliseconds: Int)
}

private func fail(_ message: String, status: Int32) -> Never {
    FileHandle.standardError.write(Data("\(program): \(message)\n".utf8))
    exit(status)
}

private func parse(_ arguments: [String]) -> Mode {
    guard arguments.count == 2 else {
        fail("usage: \(program) --selftest-allocate <MiB> | --spin <ms> | --sleep <ms>", status: 2)
    }
    let option = arguments[0]
    let text = arguments[1]
    switch option {
    case "--selftest-allocate":
        guard let value = Int(text), MeterSelfTest.mebibyteRange.contains(value) else {
            fail("--selftest-allocate needs a whole number of MiB from 1 to 4096", status: 2)
        }
        return .allocate(mebibytes: value)
    case "--spin", "--sleep":
        guard let value = Int(text), (1...maximumMilliseconds).contains(value) else {
            fail("\(option) needs a whole number of milliseconds from 1 to \(maximumMilliseconds)", status: 2)
        }
        return option == "--spin" ? .spin(milliseconds: value) : .sleep(milliseconds: value)
    default:
        fail("unknown option \(option); usage: \(program) --selftest-allocate <MiB> | --spin <ms> | --sleep <ms>", status: 2)
    }
}

/// Burns CPU on the calling thread until `milliseconds` of monotonic time have passed; returns a number that depends on all the work.
private func spin(milliseconds: Int) -> UInt64 {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .milliseconds(milliseconds))
    var state: UInt64 = 0x9E37_79B9_7F4A_7C15
    var total: UInt64 = 0
    while clock.now < deadline {
        for _ in 0..<50_000 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            total &+= state >> 33
        }
    }
    return total
}

do {
    let measurement: ResourceMeasurement
    switch parse(Array(CommandLine.arguments.dropFirst())) {
    case .allocate(let mebibytes):
        measurement = try MeterSelfTest.allocate(mebibytes: mebibytes)
    case .spin(let milliseconds):
        let run = try Run.begin()
        let work = spin(milliseconds: milliseconds)
        measurement = try run.finish(name: "spin", outcome: .ok, extras: ["work": String(work)])
    case .sleep(let milliseconds):
        let run = try Run.begin()
        Thread.sleep(forTimeInterval: Double(milliseconds) / 1_000)
        measurement = try run.finish(name: "sleep", outcome: .ok)
    }
    print(measurement.line)
} catch {
    fail("the meter failed: \(error)", status: 1)
}

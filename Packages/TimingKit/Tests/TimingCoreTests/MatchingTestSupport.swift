import XCTest
@testable import TimingCore

/// On macOS, XCTest also pulls in QuickDraw's `Pattern`; this picks ours.
typealias Pattern = TimingCore.Pattern

/// Minimal seeded generator for TimingCore tests (TimingSimulation isn't a dependency of this test target).
struct TestRNG {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) * 0x1.0p-53 }
    mutating func gaussian(sd: Double) -> Double {
        var u1 = unit()
        while u1 == 0 { u1 = unit() }
        return sd * (-2 * log(u1)).squareRoot() * cos(2 * .pi * unit())
    }
}

func makeTimeline(bpm: Double = 120, pattern: Pattern = PatternPresets.quarters, mode: SessionMode = .standard) -> ExpectedTimeline {
    ExpectedTimeline(pattern: pattern,
                     clicks: ClickSchedule(grid: TempoGrid(bpm: bpm, sampleRate: 48_000, originSample: 96_000), mode: mode))
}

/// Hits at expected time + offset(ordinal) ms; nil offset = miss.
func hits(_ tl: ExpectedTimeline, _ range: Range<Int>, offset: (Int) -> Double?) -> [DetectedHit] {
    range.compactMap { n in offset(n).map { DetectedHit(time: tl.time(ofOrdinal: n) + tl.grid.samples(ms: $0)) } }
}

import XCTest
@testable import AudioCore
import TimingCore

final class ClickTests: XCTestCase {
    let fs = 48_000.0

    func testClickShape() {
        for sound in ClickSoundID.allCases {
            let c = ClickRenderer.render(sound, sampleRate: fs)
            XCTAssertEqual(c.count, Int(ClickRenderer.lengthSeconds * fs))
            let peak = c.map(abs).max()!
            XCTAssertLessThanOrEqual(peak, 1)
            let firstHalf = c.firstIndex { abs($0) >= 0.5 * peak }!
            XCTAssertLessThan(Double(firstHalf) / fs, 0.001, "attack ≤ 1 ms")
            XCTAssertEqual(c.last!, 0, accuracy: 1e-6)
        }
        XCTAssertGreaterThan(ClickRenderer.render(.accent, sampleRate: fs).map(abs).max()!, ClickRenderer.render(.normal, sampleRate: fs).map(abs).max()!)
    }

    func testNotchesRemoveMostClickEnergy() {
        let c = ClickRenderer.render(.accent, sampleRate: fs)
        var chain = BiquadChain(ClickRenderer.notchFilters(sampleRate: fs))
        let filtered = (c + [Float](repeating: 0, count: 2400)).map { chain.process($0) }
        let eIn = c.reduce(0) { $0 + Double($1 * $1) }, eOut = filtered.reduce(0) { $0 + Double($1 * $1) }
        let reductionDb = 10 * log10(eIn / eOut)
        XCTAssertGreaterThan(reductionDb, 12, "notch reduction \(reductionDb) dB")
    }

    func everyBeat(_ grid: TempoGrid) -> ClosureClickSource {
        ClosureClickSource { from, to in
            (from..<to).map { b in ClickEvent(beat: b, sampleTime: Int64(grid.time(ofBeat: Double(b)).rounded()), accent: b % 4 == 0, stageIndex: b < 0 ? nil : 0) }
        }
    }

    func testSchedulerNoDriftNoDoubleScheduling() {
        let grid = TempoGrid(bpm: 300, sampleRate: fs, originSample: 48_000)   // count-in starts at 0.2 s
        var s = ClickScheduler(grid: grid, source: everyBeat(grid), firstBeat: -4, lookaheadSeconds: 1.5)
        var beats: [Int] = []
        var now: Int64 = 0
        var lastSample: Int64 = 0
        while beats.count < 100_004 {
            for c in s.tick(nowSample: now, minLeadSamples: 256) {
                beats.append(c.beat)
                lastSample = c.sessionSample
            }
            now += Int64(0.5 * fs)   // irregular-ish ticking is covered below
        }
        XCTAssertEqual(beats.first, -4)
        XCTAssertTrue(Array(beats.prefix(100_004)) == Array(-4..<100_000), "every beat exactly once, in order")
        XCTAssertEqual(s.lateSkipped, 0)
        let lastBeat = beats.last!
        XCTAssertEqual(lastSample, Int64((48_000 + Double(lastBeat) * fs * 60 / 300).rounded()))
    }

    func testSchedulerIrregularTicksAndLateSkipAndEnd() {
        let grid = TempoGrid(bpm: 120, sampleRate: fs)
        var s = ClickScheduler(grid: grid, source: everyBeat(grid), firstBeat: 0, endBeat: 40, lookaheadSeconds: 1.0)
        var rng = SplitMix64(seed: 4)
        var got: [Int] = []
        var now: Int64 = 0
        while !s.isFinished {
            got += s.tick(nowSample: now, minLeadSamples: 0).map(\.beat)
            now += Int64((0.02 + 0.3 * rng.nextUnit()) * fs)
        }
        XCTAssertEqual(got, Array(0..<40))
        // A scheduler started late drops clicks that are already due.
        var late = ClickScheduler(grid: grid, source: everyBeat(grid), firstBeat: 0, lookaheadSeconds: 1.0)
        let first = late.tick(nowSample: Int64(1.1 * fs), minLeadSamples: 256)
        XCTAssertEqual(late.lateSkipped, 3)   // beats 0, 1, 2 (0, 0.5, 1.0 s)
        XCTAssertEqual(first.map(\.beat), [3, 4])
    }
}

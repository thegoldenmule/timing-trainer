import XCTest
@testable import TimingCore

final class ScoringTests: XCTestCase {
    func stats(mean: Double, sd: Double, n: Int) -> OffsetStats {
        OffsetStats(count: n, meanMs: mean, sdMs: sd, medianMs: mean, robustSdMs: sd, minMs: mean, maxMs: mean)
    }

    func testOffsetStats() {
        let s = OffsetStats.compute([1, 2, 3, 4, 100])!
        XCTAssertEqual(s.meanMs, 22)
        XCTAssertEqual(s.medianMs, 3)
        XCTAssertEqual(s.robustSdMs, 1.4826, accuracy: 1e-9)
        XCTAssertEqual(s.minMs, 1)
        XCTAssertEqual(s.maxMs, 100)
        XCTAssertEqual(OffsetStats.compute([5])!.sdMs, 0)
        XCTAssertNil(OffsetStats.compute([]))
    }

    func testVerdictThresholdEdges() {
        // 120 bpm: beat 500 ms, T = max(8, 7.5) = 8.
        XCTAssertEqual(Verdict.from(stats: stats(mean: -8.1, sd: 5, n: 50), beatMs: 500), .rushing)
        XCTAssertEqual(Verdict.from(stats: stats(mean: -8.0, sd: 5, n: 50), beatMs: 500), .lockedIn)
        XCTAssertEqual(Verdict.from(stats: stats(mean: 8.1, sd: 5, n: 50), beatMs: 500), .dragging)
        // 60 bpm: T = 15.
        XCTAssertEqual(Verdict.from(stats: stats(mean: 12, sd: 5, n: 50), beatMs: 1000), .lockedIn)
        // Not significant: big spread, few hits.
        XCTAssertEqual(Verdict.from(stats: stats(mean: 12, sd: 40, n: 9), beatMs: 500), .lockedIn)
        XCTAssertEqual(Verdict.from(stats: stats(mean: -30, sd: 5, n: 7), beatMs: 500), .notEnoughData)
        XCTAssertEqual(Verdict.from(stats: nil, beatMs: 500), .notEnoughData)
    }

    func testConsistencyScoreClamps() {
        XCTAssertEqual(Scorer.consistencyScore(sdMs: 2), 100)
        XCTAssertEqual(Scorer.consistencyScore(sdMs: 5), 100)
        XCTAssertEqual(Scorer.consistencyScore(sdMs: 25), 50)
        XCTAssertEqual(Scorer.consistencyScore(sdMs: 80), 0)
        XCTAssertEqual(Scorer.consistencyScore(sdMs: nil), 0)
    }

    func summarize(_ tl: ExpectedTimeline, _ range: Range<Int>, duration: Double, offset: (Int) -> Double?) -> SessionSummary {
        let r = NearestMatcher().match(hits: hits(tl, range, offset: offset), timeline: tl, scoredRange: range)
        return Scorer.summarize(match: r, timeline: tl, meta: SessionMeta(durationSeconds: duration))
    }

    func testTightStandardSession() {
        let tl = makeTimeline()
        var rng = TestRNG(state: 3)
        let s = summarize(tl, 0..<80, duration: 40) { _ in 1 + rng.gaussian(sd: 4) }
        XCTAssertEqual(s.verdict, .lockedIn)
        XCTAssertTrue(s.isTight)
        XCTAssertEqual(s.counts, HitCounts(expected: 80, matched: 80, missed: 0, extra: 0))
        XCTAssertEqual(s.stages.count, 1)
        XCTAssertEqual(s.stages[0].kind, .continuous)
        XCTAssertEqual(s.stages[0].bars, 0...19)
        XCTAssertEqual(s.hits.count, 80)
    }

    func testNotTightWhenShortOrSloppyOrMissing() {
        let tl = makeTimeline()
        XCTAssertFalse(summarize(tl, 0..<80, duration: 20) { _ in 0 }.isTight, "too short")
        XCTAssertFalse(summarize(tl, 0..<80, duration: 40) { _ in -7 }.isTight, "mean too far")
        XCTAssertFalse(summarize(tl, 0..<80, duration: 40) { $0 % 10 == 0 ? nil : 0 }.isTight, "10% missed")
        XCTAssertFalse(summarize(tl, 0..<20, duration: 40) { _ in 0 }.isTight, "too few hits")
    }

    func testRushingSession() {
        let tl = makeTimeline()
        let s = summarize(tl, 0..<40, duration: 20) { $0 % 2 == 0 ? -20 : -14 }
        XCTAssertEqual(s.verdict, .rushing)
        XCTAssertEqual(s.overall!.meanMs, -17, accuracy: 1e-6)
        XCTAssertEqual(s.consistencyScore, 100)
    }

    func testFadingStagesAndDriftStart() {
        let tl = makeTimeline(mode: .defaultFading)
        let range = tl.scoredRange(stopTime: tl.grid.time(ofBeat: 500))
        XCTAssertEqual(range, 0..<96)
        // On time while clicked, then drifting +2 ms per beat once clicks thin out at bar 8 (wholes).
        let s = summarize(tl, range, duration: 50) { n in n < 32 ? 0 : 2.0 * Double(n - 32) }
        XCTAssertEqual(s.stages.map(\.kind), [.quarters, .halves, .wholes, .everyTwoBars, .silence])
        XCTAssertEqual(s.stages.map(\.counts.matched), [16, 16, 16, 16, 32])
        XCTAssertEqual(s.stages[2].bars, 8...11)
        XCTAssertEqual(s.stages[0].stats!.meanMs, 0, accuracy: 1e-9)
        XCTAssertEqual(s.stages[2].driftMsPerBar!, 8, accuracy: 1e-6)
        XCTAssertTrue(s.stages.allSatisfy(\.reached))
        XCTAssertEqual(s.driftStartStageIndex(), 2)
        XCTAssertFalse(s.isTight)
        XCTAssertEqual(s.hits.filter { $0.stage == 4 }.count, 32)
        XCTAssertFalse(s.hits.first { $0.stage == 4 }!.onClick)
    }

    func testFadingStoppedEarlyMarksUnreachedStages() {
        let tl = makeTimeline(mode: .defaultFading)
        let range = tl.scoredRange(stopTime: tl.grid.time(ofBeat: 20.5))
        let s = summarize(tl, range, duration: 12) { _ in 0 }
        XCTAssertEqual(s.stages.map(\.reached), [true, true, false, false, false])
        XCTAssertNil(s.stages[4].stats)
    }

    func testLostPulseWhenOffsetsNearHalfABeat() {
        let tl = makeTimeline(mode: .fading(stages: [Stage(kind: .quarters, bars: 2), Stage(kind: .silence, bars: 4)]))
        let s = summarize(tl, 0..<24, duration: 12) { n in n < 8 ? 0 : 15.0 * Double(n - 8) }
        XCTAssertFalse(s.stages[0].lostPulse)
        XCTAssertTrue(s.stages[1].lostPulse)
    }

    func testPositionSummary() {
        let tl = makeTimeline(pattern: PatternPresets.swungEighths(ratio: 2))
        let s = summarize(tl, 0..<64, duration: 16) { $0 % 2 == 1 ? 12 : ($0 == 10 ? nil : 0) }
        XCTAssertEqual(s.positions.map(\.label), ["1", "&"])
        XCTAssertEqual(s.positions[1].stats!.meanMs, 12, accuracy: 1e-9)
        XCTAssertEqual(s.positions[0].missed, 1)
        XCTAssertEqual(s.patternID, "swing-2.00")
    }
}

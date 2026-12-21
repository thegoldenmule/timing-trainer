import XCTest
@testable import TimingCore

final class NearestMatcherTests: XCTestCase {
    let matcher = NearestMatcher()

    func testPerfect() {
        let tl = makeTimeline()
        let r = matcher.match(hits: hits(tl, 0..<64) { _ in 0 }, timeline: tl, scoredRange: 0..<64)
        XCTAssertEqual(r.offsetsByOrdinal.count, 64)
        XCTAssertTrue(r.offsetsByOrdinal.values.allSatisfy { abs($0) < 1e-9 })
        XCTAssertTrue(r.missedOrdinals.isEmpty)
        XCTAssertEqual(r.extraCount, 0)
    }

    func testConstantEarly() {
        let tl = makeTimeline()
        let r = matcher.match(hits: hits(tl, 0..<64) { _ in -15 }, timeline: tl, scoredRange: 0..<64)
        let s = OffsetStats.compute(Array(r.offsetsByOrdinal.values))!
        XCTAssertEqual(s.meanMs, -15, accuracy: 1e-6)
        XCTAssertEqual(s.sdMs, 0, accuracy: 1e-6)
    }

    func testJitter() {
        let tl = makeTimeline()
        var rng = TestRNG(state: 11)
        let r = matcher.match(hits: hits(tl, 0..<400) { _ in rng.gaussian(sd: 10) }, timeline: tl, scoredRange: 0..<400)
        let s = OffsetStats.compute(Array(r.offsetsByOrdinal.values))!
        XCTAssertEqual(s.count, 400)
        XCTAssertEqual(s.sdMs, 10, accuracy: 1.5)
        XCTAssertEqual(s.meanMs, 0, accuracy: 2)
    }

    func testMissesAreCountedExactly() {
        let tl = makeTimeline()
        let r = matcher.match(hits: hits(tl, 0..<100) { $0 % 10 == 5 ? nil : -4 }, timeline: tl, scoredRange: 0..<100)
        XCTAssertEqual(r.missedOrdinals, [5, 15, 25, 35, 45, 55, 65, 75, 85, 95])
        XCTAssertEqual(OffsetStats.compute(Array(r.offsetsByOrdinal.values))!.meanMs, -4, accuracy: 1e-6)
    }

    func testExtrasAndDoubleTriggers() {
        let tl = makeTimeline()
        var hs = hits(tl, 0..<40) { _ in 6 }
        // Double triggers 15 ms after every 4th hit, and strays mid-gap.
        hs += hits(tl, 0..<40) { $0 % 4 == 0 ? 21 : nil }
        hs += hits(tl, 0..<40) { $0 % 8 == 3 ? 260 : nil }
        let r = matcher.match(hits: hs, timeline: tl, scoredRange: 0..<40)
        XCTAssertEqual(r.extraCount, 10 + 5)
        XCTAssertEqual(r.offsetsByOrdinal.count, 40)
        XCTAssertEqual(OffsetStats.compute(Array(r.offsetsByOrdinal.values))!.meanMs, 6, accuracy: 1e-6)
    }

    func testMergesNearDuplicatesAndDropsNonFinite() {
        let tl = makeTimeline()
        var hs = hits(tl, 0..<4) { _ in 0 }
        hs.append(DetectedHit(time: tl.time(ofOrdinal: 2) + tl.grid.samples(ms: 0.5)))
        hs.append(DetectedHit(time: .nan))
        let r = matcher.match(hits: hs.shuffled(), timeline: tl, scoredRange: 0..<4)
        XCTAssertEqual(r.hits.count, 4)
        XCTAssertEqual(r.extraCount, 0)
    }

    func testLateEntryTrimsLeadingMissesAndIgnoresCountIn() {
        let tl = makeTimeline()
        var hs = hits(tl, 8..<32) { _ in 0 }
        hs += hits(tl, -4..<0) { _ in 0 }   // played along with the count-in
        let r = matcher.match(hits: hs, timeline: tl, scoredRange: 0..<32)
        XCTAssertTrue(r.missedOrdinals.isEmpty)
        XCTAssertEqual(r.offsetsByOrdinal.count, 24)
        XCTAssertEqual(r.hitOutcomes.filter { $0 == .ignored }.count, 4)
        let untrimmed = NearestMatcher(trimLeadingMisses: false).match(hits: hs, timeline: tl, scoredRange: 0..<32)
        XCTAssertEqual(untrimmed.missedOrdinals, Array(0..<8))
    }

    func testOneSkippedBeat() {
        let tl = makeTimeline()
        let r = matcher.match(hits: hits(tl, 0..<32) { $0 == 17 ? nil : 3 }, timeline: tl, scoredRange: 0..<32)
        XCTAssertEqual(r.missedOrdinals, [17])
        XCTAssertTrue(r.offsetsByOrdinal.values.allSatisfy { abs($0 - 3) < 1e-6 })
    }

    func testSwingPositionOffsets() {
        // Swing written at 2:1 (& at 2/3), played at 1.6:1 (& at 0.615): & is early.
        let tl = makeTimeline(pattern: PatternPresets.swungEighths(ratio: 2))
        let spbMs = 500.0
        let earlyMs = (1.6 / 2.6 - 2.0 / 3) * spbMs
        let r = matcher.match(hits: hits(tl, 0..<64) { $0 % 2 == 1 ? earlyMs : 0 }, timeline: tl, scoredRange: 0..<64)
        let ands = r.offsetsByOrdinal.filter { $0.key % 2 == 1 }.map(\.value)
        XCTAssertEqual(OffsetStats.compute(ands)!.meanMs, earlyMs, accuracy: 1e-6)
        XCTAssertEqual(earlyMs, -25.6, accuracy: 0.1)
    }

    /// Documents the greedy failure the AlignmentMatcher must fix: drifting +5 ms per beat
    /// through 16 silent bars passes half a beat (250 ms at 120 bpm) and the offsets flip sign.
    func testGreedyFailsOnDriftInSilence() {
        let tl = makeTimeline(mode: .dropout(stages: [Stage(kind: .quarters, bars: 2), Stage(kind: .silence, bars: 16)]))
        let range = 0..<72
        let r = matcher.match(hits: hits(tl, range) { n in n < 8 ? 0 : 5.0 * Double(n - 8) }, timeline: tl, scoredRange: range)
        let late = r.offsetsByOrdinal.filter { $0.key >= 8 }.sorted { $0.key < $1.key }.map(\.value)
        XCTAssertTrue(late.contains { $0 < -100 }, "greedy matching should wrap past half a beat")
        XCTAssertFalse(zip(late, late.dropFirst()).allSatisfy { $0 <= $1 }, "offsets are no longer monotonic")
    }

    func testEmptyAndSingle() {
        let tl = makeTimeline()
        XCTAssertEqual(matcher.match(hits: [], timeline: tl, scoredRange: 0..<8).missedOrdinals.count, 8)
        XCTAssertTrue(matcher.match(hits: [], timeline: tl, scoredRange: 0..<0).hits.isEmpty)
        let one = matcher.match(hits: hits(tl, 3..<4) { _ in 2 }, timeline: tl, scoredRange: 0..<8)
        XCTAssertEqual(one.offsetsByOrdinal[3]!, 2, accuracy: 1e-6)
        XCTAssertEqual(one.missedOrdinals, [4, 5, 6, 7])
    }
}

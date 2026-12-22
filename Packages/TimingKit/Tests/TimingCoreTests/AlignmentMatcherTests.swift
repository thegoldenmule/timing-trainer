import XCTest
@testable import TimingCore

final class AlignmentMatcherTests: XCTestCase {
    let matcher = AlignmentMatcher()

    private func mean(_ r: MatchResult) -> Double { OffsetStats.compute(Array(r.offsetsByOrdinal.values))!.meanMs }
    private func sorted(_ r: MatchResult, from: Int = 0) -> [Double] {
        r.offsetsByOrdinal.filter { $0.key >= from }.sorted { $0.key < $1.key }.map(\.value)
    }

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
        XCTAssertEqual(s.count, 64)
        XCTAssertEqual(s.meanMs, -15, accuracy: 1e-6)
        XCTAssertEqual(s.sdMs, 0, accuracy: 1e-6)
    }

    func testJitterMatchesEveryNote() {
        let tl = makeTimeline()
        var rng = TestRNG(state: 11)
        let r = matcher.match(hits: hits(tl, 0..<400) { _ in rng.gaussian(sd: 10) }, timeline: tl, scoredRange: 0..<400)
        let s = OffsetStats.compute(Array(r.offsetsByOrdinal.values))!
        XCTAssertEqual(s.count, 400)
        XCTAssertEqual(s.sdMs, 10, accuracy: 1.5)
        XCTAssertEqual(s.meanMs, 0, accuracy: 2)
        XCTAssertTrue(r.missedOrdinals.isEmpty)
    }

    func testMissesAreCountedExactly() {
        let tl = makeTimeline()
        let r = matcher.match(hits: hits(tl, 0..<100) { $0 % 10 == 5 ? nil : -4 }, timeline: tl, scoredRange: 0..<100)
        XCTAssertEqual(r.missedOrdinals, [5, 15, 25, 35, 45, 55, 65, 75, 85, 95])
        XCTAssertEqual(mean(r), -4, accuracy: 1e-6)
    }

    func testExtrasAndDoubleTriggers() {
        let tl = makeTimeline()
        var hs = hits(tl, 0..<40) { _ in 6 }
        hs += hits(tl, 0..<40) { $0 % 4 == 0 ? 21 : nil }   // double triggers
        hs += hits(tl, 0..<40) { $0 % 8 == 3 ? 260 : nil }  // strays mid-gap
        let r = matcher.match(hits: hs, timeline: tl, scoredRange: 0..<40)
        XCTAssertEqual(r.extraCount, 10 + 5)
        XCTAssertEqual(r.offsetsByOrdinal.count, 40)
        XCTAssertEqual(mean(r), 6, accuracy: 1e-6)
    }

    /// +5 ms per beat through 8 silent bars at 120 bpm: no misses, offsets rise smoothly to ~+160 ms.
    func testFollowsDriftThroughEightSilentBars() {
        let tl = makeTimeline(mode: .dropout(stages: [Stage(kind: .quarters, bars: 2), Stage(kind: .silence, bars: 8)]))
        let range = 0..<40
        let r = matcher.match(hits: hits(tl, range) { n in n < 8 ? 0 : 5.0 * Double(n - 8) }, timeline: tl, scoredRange: range)
        XCTAssertTrue(r.missedOrdinals.isEmpty)
        XCTAssertEqual(r.extraCount, 0)
        let late = sorted(r, from: 8)
        XCTAssertEqual(late.count, 32)
        XCTAssertTrue(zip(late, late.dropFirst()).allSatisfy { $0 < $1 })
        XCTAssertEqual(late.last!, 155, accuracy: 1e-6)
    }

    /// 16 silent bars take the drift past half a beat (~+320 ms): alignment keeps following
    /// (greedy would wrap, see NearestMatcherTests) and the scorer marks the stage lostPulse.
    func testFollowsDriftPastHalfABeatAndMarksLostPulse() {
        let tl = makeTimeline(mode: .dropout(stages: [Stage(kind: .quarters, bars: 2), Stage(kind: .silence, bars: 16)]))
        let range = 0..<72
        let r = matcher.match(hits: hits(tl, range) { n in n < 8 ? 0 : 5.0 * Double(n - 8) }, timeline: tl, scoredRange: range)
        XCTAssertTrue(r.missedOrdinals.isEmpty)
        let late = sorted(r, from: 8)
        XCTAssertEqual(late.count, 64)
        XCTAssertTrue(zip(late, late.dropFirst()).allSatisfy { $0 < $1 })
        XCTAssertEqual(late.last!, 315, accuracy: 1e-6)
        let s = Scorer.summarize(match: r, timeline: tl, meta: SessionMeta(durationSeconds: 36))
        XCTAssertFalse(s.stages[0].lostPulse)
        XCTAssertTrue(s.stages[1].lostPulse)
        XCTAssertEqual(s.stages[1].driftMsPerBar!, 20, accuracy: 1e-6)
    }

    /// Drummer settles at 122 bpm while the grid is 120 in silence: ≈ −8.2 ms per beat.
    func testTempoDriftInSilenceRecoversSlope() {
        let tl = makeTimeline(mode: .dropout(stages: [Stage(kind: .quarters, bars: 2), Stage(kind: .silence, bars: 8)]))
        let range = 0..<40
        let perBeat = 60_000 / 122.0 - 500
        let r = matcher.match(hits: hits(tl, range) { n in n < 8 ? 0 : perBeat * Double(n - 7) }, timeline: tl, scoredRange: range)
        XCTAssertTrue(r.missedOrdinals.isEmpty)
        let s = Scorer.summarize(match: r, timeline: tl, meta: SessionMeta(durationSeconds: 20))
        XCTAssertEqual(s.stages[1].driftMsPerBar!, perBeat * 4, accuracy: 1e-6)
        XCTAssertEqual(perBeat, -8.2, accuracy: 0.01)
    }

    func testOneSkippedBeatIsOneMissNoShift() {
        let tl = makeTimeline()
        let r = matcher.match(hits: hits(tl, 0..<32) { $0 == 17 ? nil : 3 }, timeline: tl, scoredRange: 0..<32)
        XCTAssertEqual(r.missedOrdinals, [17])
        XCTAssertTrue(r.offsetsByOrdinal.values.allSatisfy { abs($0 - 3) < 1e-6 })
    }

    func testSkippedBeatInSilenceIsOneMiss() {
        let tl = makeTimeline(mode: .dropout(stages: [Stage(kind: .quarters, bars: 2), Stage(kind: .silence, bars: 4)]))
        let r = matcher.match(hits: hits(tl, 0..<24) { $0 == 15 ? nil : 10 }, timeline: tl, scoredRange: 0..<24)
        XCTAssertEqual(r.missedOrdinals, [15])
        XCTAssertTrue(r.offsetsByOrdinal.values.allSatisfy { abs($0 - 10) < 1e-6 })
    }

    func testLateEntryTrimsLeadingMissesAndIgnoresCountIn() {
        let tl = makeTimeline()
        var hs = hits(tl, 8..<32) { _ in 0 }
        hs += hits(tl, -4..<0) { _ in 0 }
        let r = matcher.match(hits: hs, timeline: tl, scoredRange: 0..<32)
        XCTAssertTrue(r.missedOrdinals.isEmpty)
        XCTAssertEqual(r.offsetsByOrdinal.count, 24)
        XCTAssertEqual(r.hitOutcomes.filter { $0 == .ignored }.count, 4)
        let untrimmed = AlignmentMatcher(trimLeadingMisses: false).match(hits: hs, timeline: tl, scoredRange: 0..<32)
        XCTAssertEqual(untrimmed.missedOrdinals, Array(0..<8))
        XCTAssertEqual(untrimmed.offsetsByOrdinal.count, 24)
    }

    func testStopMidBeatIsNotAMiss() {
        let tl = makeTimeline()
        let stop = tl.grid.time(ofBeat: 15.3)
        let range = tl.scoredRange(stopTime: stop)
        let hs = hits(tl, 0..<16) { _ in 2 }.filter { $0.time < stop }
        let r = matcher.match(hits: hs, timeline: tl, scoredRange: range)
        XCTAssertTrue(r.missedOrdinals.isEmpty)
        XCTAssertEqual(r.offsetsByOrdinal.count, range.count)
    }

    func testSwingPositionOffsets() {
        // Written 2:1 (& at 2/3), played 1.6:1 (& at 0.615): the & is ~26 ms early at 120 bpm.
        let tl = makeTimeline(pattern: PatternPresets.swungEighths(ratio: 2))
        let earlyMs = (1.6 / 2.6 - 2.0 / 3) * 500
        let r = matcher.match(hits: hits(tl, 0..<64) { $0 % 2 == 1 ? earlyMs : 0 }, timeline: tl, scoredRange: 0..<64)
        XCTAssertEqual(r.offsetsByOrdinal.count, 64)
        let ands = r.offsetsByOrdinal.filter { $0.key % 2 == 1 }.map(\.value)
        let downs = r.offsetsByOrdinal.filter { $0.key % 2 == 0 }.map(\.value)
        XCTAssertEqual(OffsetStats.compute(ands)!.meanMs, earlyMs, accuracy: 1e-6)
        XCTAssertEqual(OffsetStats.compute(downs)!.meanMs, 0, accuracy: 1e-6)
    }

    /// Sixteenths at 180 bpm (83 ms apart) played uniformly ~40 ms late with jitter:
    /// many hits sit nearer the next note, but the smooth path keeps every one on its own note.
    func testDenseSixteenthsUniformlyLate() {
        let tl = makeTimeline(bpm: 180, pattern: PatternPresets.sixteenths)
        var rng = TestRNG(state: 5)
        let range = 0..<128
        let offs = range.map { _ in 40 + rng.gaussian(sd: 4) }
        let r = matcher.match(hits: hits(tl, range) { offs[$0] }, timeline: tl, scoredRange: range)
        XCTAssertEqual(r.offsetsByOrdinal.count, 128)
        XCTAssertTrue(r.missedOrdinals.isEmpty)
        XCTAssertEqual(r.extraCount, 0)
        for (n, ms) in r.offsetsByOrdinal { XCTAssertEqual(ms, offs[n], accuracy: 1e-6) }
        // Greedy gets the ones past half a gap wrong.
        let greedy = NearestMatcher().match(hits: hits(tl, range) { offs[$0] }, timeline: tl, scoredRange: range)
        XCTAssertLessThan(greedy.offsetsByOrdinal.count, 128)
    }

    // MARK: taps far from the player's other taps

    private func assertAllScored(_ tl: ExpectedTimeline, _ offs: [Double?], _ message: String,
                                 file: StaticString = #filePath, line: UInt = #line) {
        let hs = hits(tl, 0..<offs.count) { offs[$0] }
        let r = matcher.match(hits: hs, timeline: tl, scoredRange: 0..<offs.count)
        for (n, ms) in offs.enumerated() {
            if let ms { XCTAssertEqual(r.offsetsByOrdinal[n] ?? .infinity, ms, accuracy: 1e-6, "\(message) note \(n)", file: file, line: line) }
            else { XCTAssertNil(r.offsetsByOrdinal[n], "\(message) note \(n)", file: file, line: line) }
        }
        XCTAssertEqual(r.extraCount, 0, message, file: file, line: line)
    }

    /// These used to become a miss plus an extra from about 60 ms, hiding sloppy taps from the average.
    func testOneFarTapIsScoredWhereverItFalls() {
        for (bpm, limit) in [(60.0, 240.0), (120, 200), (200, 120)] {
            let tl = makeTimeline(bpm: bpm)
            for ms in stride(from: 40.0, through: limit, by: 20) {
                for signed in [-ms, ms] {
                    for pos in [0, 15, 31] {
                        assertAllScored(tl, (0..<32).map { $0 == pos ? signed : 7 }, "\(signed) ms at \(bpm) bpm")
                    }
                }
            }
        }
    }

    func testEveryFourthTapLateReachesTheAverage() {
        let tl = makeTimeline()
        for ms in [60.0, 70, 90, 120, 200, -120] {
            let offs = (0..<64).map { $0 % 4 == 3 ? ms : 7 }
            assertAllScored(tl, offs, "every 4th at \(ms)")
        }
    }

    func testSloppyPlayingKeepsItsTrueSpread() {
        let tl = makeTimeline()
        for sd in [20.0, 40] {
            var rng = TestRNG(state: 17)
            assertAllScored(tl, (0..<200).map { _ in 7 + rng.gaussian(sd: sd) }, "sd \(sd)")
        }
    }

    /// Far taps must not break the drift tracking: a cheap jump would let the path slip a beat.
    func testFarTapsAndSkipsWhileDriftingInSilence() {
        let tl = makeTimeline(mode: .dropout(stages: [Stage(kind: .quarters, bars: 2), Stage(kind: .silence, bars: 16)]))
        let offs: [Double?] = (0..<72).map { n in
            if [20, 41, 55].contains(n) { return nil }
            return (n < 8 ? 0 : 5.0 * Double(n - 8)) + (n % 7 == 3 ? 100 : 0)
        }
        assertAllScored(tl, offs, "drift")
    }

    /// Where the line is drawn: a lone sound on an unplayed beat is a tap within 0.4 of a beat
    /// (at most 250 ms), and past that a miss plus an extra.
    func testLoneSoundPastTheLimitIsAMissAndAnExtra() {
        for (bpm, inside, outside) in [(60.0, 245.0, 265.0), (120, 195, 215), (200, 115, 135)] {
            let tl = makeTimeline(bpm: bpm)
            for sign in [-1.0, 1] {
                let near = matcher.match(hits: hits(tl, 0..<32) { $0 == 15 ? sign * inside : 0 }, timeline: tl, scoredRange: 0..<32)
                XCTAssertEqual(near.extraCount, 0)
                XCTAssertTrue(near.missedOrdinals.isEmpty)
                let far = matcher.match(hits: hits(tl, 0..<32) { $0 == 15 ? sign * outside : 0 }, timeline: tl, scoredRange: 0..<32)
                XCTAssertEqual(far.extraCount, 1)
                XCTAssertEqual(far.missedOrdinals, [15])
            }
        }
    }

    func testEmptyAndSingle() {
        let tl = makeTimeline()
        XCTAssertEqual(matcher.match(hits: [], timeline: tl, scoredRange: 0..<8).missedOrdinals.count, 8)
        XCTAssertTrue(matcher.match(hits: [], timeline: tl, scoredRange: 0..<0).hits.isEmpty)
        let one = matcher.match(hits: hits(tl, 3..<4) { _ in 2 }, timeline: tl, scoredRange: 0..<8)
        XCTAssertEqual(one.offsetsByOrdinal[3]!, 2, accuracy: 1e-6)
        XCTAssertEqual(one.missedOrdinals, [4, 5, 6, 7])
    }

    /// The default Dropout session end to end: small bias and jitter, slow drift once the click
    /// thins out, a few misses and double triggers.
    func testDefaultDropoutSessionEndToEnd() {
        let tl = makeTimeline(mode: .dropout24)
        let range = 0..<tl.endOrdinal!
        XCTAssertEqual(range.count, 96)
        var rng = TestRNG(state: 21)
        let offs: [Double?] = range.map { n in
            if [10, 50, 77].contains(n) { return nil }
            let drift = n >= 32 ? 1.5 * Double(n - 32) : 0
            return -4 + drift + rng.gaussian(sd: 6)
        }
        var hs = hits(tl, range) { offs[$0] }
        hs += hits(tl, range) { n in n % 23 == 0 ? (offs[n] ?? 0) + 18 : nil }
        let r = matcher.match(hits: hs, timeline: tl, scoredRange: range)
        XCTAssertEqual(r.missedOrdinals, [10, 50, 77])
        XCTAssertEqual(r.extraCount, 5)
        for (n, ms) in r.offsetsByOrdinal { XCTAssertEqual(ms, offs[n]!, accuracy: 1e-6) }
        let s = Scorer.summarize(match: r, timeline: tl, meta: SessionMeta(durationSeconds: 48))
        XCTAssertEqual(s.stages.count, 5)
        XCTAssertTrue(s.stages.allSatisfy(\.reached))
        XCTAssertEqual(s.counts.matched, 93)
        XCTAssertFalse(s.stages[0].lostPulse)
        XCTAssertGreaterThan(s.stages[4].stats!.meanMs, s.stages[0].stats!.meanMs + 50)
    }
}

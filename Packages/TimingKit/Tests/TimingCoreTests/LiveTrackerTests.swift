import XCTest
@testable import TimingCore

final class LiveTrackerTests: XCTestCase {
    private func run(_ tl: ExpectedTimeline, _ hs: [DetectedHit]) -> (LiveTracker, [LiveMatch?]) {
        var t = LiveTracker(timeline: tl)
        let out = hs.sorted { $0.time < $1.time }.map { t.ingest($0) }
        return (t, out)
    }

    func testPerfectAndConstant() {
        let tl = makeTimeline()
        let (t, out) = run(tl, hits(tl, 0..<32) { _ in -12 })
        XCTAssertEqual(out.compactMap { $0?.ordinal }, Array(0..<32))
        XCTAssertEqual(t.meanMs!, -12, accuracy: 1e-6)
        XCTAssertEqual(t.count, 32)
    }

    func testRecentMeanFollowsThePlayer() {
        let tl = makeTimeline()
        let (t, _) = run(tl, hits(tl, 0..<48) { $0 < 40 ? 40 : 2 })
        XCTAssertEqual(t.recentMeanMs!, 2, accuracy: 1e-6)
        XCTAssertEqual(t.meanMs!, (40 * 40 + 8 * 2) / 48, accuracy: 1e-6)
    }

    func testCountInIgnoredAndDoubleTriggersRejected() {
        let tl = makeTimeline()
        var hs = hits(tl, -4..<16) { _ in 3 }
        hs += hits(tl, 0..<16) { $0 % 4 == 0 ? 18 : nil }
        let (t, out) = run(tl, hs)
        XCTAssertEqual(t.count, 16)
        XCTAssertEqual(out.compactMap { $0 }.map(\.ordinal), Array(0..<16))
        XCTAssertEqual(t.meanMs!, 3, accuracy: 1e-6)
    }

    func testSkipsMissedNote() {
        let tl = makeTimeline()
        let (_, out) = run(tl, hits(tl, 0..<12) { $0 == 5 ? nil : 0 })
        XCTAssertEqual(out.compactMap { $0?.ordinal }, [0, 1, 2, 3, 4, 6, 7, 8, 9, 10, 11])
    }

    func testFollowsDriftPastHalfABeatInSilence() {
        let tl = makeTimeline(mode: .dropout(stages: [Stage(kind: .quarters, bars: 2), Stage(kind: .silence, bars: 16)]))
        let (_, out) = run(tl, hits(tl, 0..<72) { n in n < 8 ? 0 : 5.0 * Double(n - 8) })
        XCTAssertEqual(out.compactMap { $0?.ordinal }, Array(0..<72))
        XCTAssertEqual(out.last!!.offsetMs, 315, accuracy: 1e-6)
    }

    func testStopsAtDropoutEnd() {
        let tl = makeTimeline(mode: .dropout24)
        let (t, _) = run(tl, hits(tl, 0..<110) { _ in 0 })
        XCTAssertEqual(t.count, tl.endOrdinal!)
    }

    /// Live mean and the final AlignmentMatcher mean agree within 1 ms on clean data.
    func testLiveMeanMatchesFinal() {
        let tl = makeTimeline(mode: .dropout24)
        let range = 0..<tl.endOrdinal!
        var rng = TestRNG(state: 8)
        let hs = hits(tl, range) { n in 5 + (n >= 32 ? 0.8 * Double(n - 32) : 0) + rng.gaussian(sd: 7) }
        let (t, _) = run(tl, hs)
        let r = AlignmentMatcher().match(hits: hs, timeline: tl, scoredRange: range)
        let final = OffsetStats.compute(Array(r.offsetsByOrdinal.values))!.meanMs
        XCTAssertEqual(t.count, r.offsetsByOrdinal.count)
        XCTAssertEqual(t.meanMs!, final, accuracy: 1)
    }

    private func assertMatchesFinal(_ tl: ExpectedTimeline, _ hs: [DetectedHit], notes: Int, mean: Double,
                                    file: StaticString = #filePath, line: UInt = #line) {
        let (t, _) = run(tl, hs)
        let r = AlignmentMatcher().match(hits: hs, timeline: tl, scoredRange: 0..<notes)
        let final = OffsetStats.compute(Array(r.offsetsByOrdinal.values))!
        XCTAssertEqual(t.count, final.count, file: file, line: line)
        XCTAssertEqual(t.meanMs!, final.meanMs, accuracy: 1e-6, file: file, line: line)
        XCTAssertEqual(t.meanMs!, mean, accuracy: 1e-6, file: file, line: line)
    }

    /// A stray sound shortly before a beat must not take the beat from the real hit.
    func testStraysBeforeTheBeatDoNotStealIt() {
        let tl = makeTimeline()
        let real = hits(tl, 0..<64) { _ in 7 }
        for ms in [-240.0, -150, -100, 100, 150, 240] {
            assertMatchesFinal(tl, real + hits(tl, 0..<64) { _ in ms }, notes: 64, mean: 7)
            assertMatchesFinal(tl, real + hits(tl, 0..<64) { $0 % 4 == 0 ? ms : nil }, notes: 64, mean: 7)
            assertMatchesFinal(tl, real + hits(tl, 0..<1) { _ in ms }, notes: 64, mean: 7)
        }
    }

    /// A far-off tap shows on its own beat straight away, and live and final agree.
    func testFarTapsShowLiveAtOnce() {
        let tl = makeTimeline()
        for ms in [-200.0, -120, 70, 120, 200] {
            let hs = hits(tl, 0..<64) { $0 % 4 == 3 ? ms : 7 }
            let (_, out) = run(tl, hs)
            XCTAssertEqual(out.compactMap { $0?.ordinal }, Array(0..<64), "\(ms) ms")
            assertMatchesFinal(tl, hs, notes: 64, mean: (3 * 7 + ms) / 4)
        }
    }

    /// Several extra onsets per beat (as seen on a device) used to pull the live
    /// mean past -100 ms while the summary stayed near zero.
    func testNoisyInputTracksTheSummaryThroughout() {
        let tl = makeTimeline()
        var rng = TestRNG(state: 3)
        var hs = hits(tl, 0..<64) { _ in rng.gaussian(sd: 8) }
        for _ in 0..<2 { hs += hits(tl, 0..<64) { _ in 60 + 380 * rng.unit() } }
        hs.sort { $0.time < $1.time }
        var t = LiveTracker(timeline: tl)
        for (i, h) in hs.enumerated() {
            _ = t.ingest(h)
            if i >= 30 { XCTAssertLessThan(abs(t.meanMs!), 15, "after hit \(i)") }
        }
        // The last strays run up to beat 64, which live has already reached, so compare over the same notes.
        let r = AlignmentMatcher().match(hits: hs, timeline: tl, scoredRange: 0..<65)
        XCTAssertEqual(t.meanMs!, OffsetStats.compute(Array(r.offsetsByOrdinal.values))!.meanMs, accuracy: 1e-6)
    }
}

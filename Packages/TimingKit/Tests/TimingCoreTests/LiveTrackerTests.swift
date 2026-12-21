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
        let tl = makeTimeline(mode: .fading(stages: [Stage(kind: .quarters, bars: 2), Stage(kind: .silence, bars: 16)]))
        let (_, out) = run(tl, hits(tl, 0..<72) { n in n < 8 ? 0 : 5.0 * Double(n - 8) })
        XCTAssertEqual(out.compactMap { $0?.ordinal }, Array(0..<72))
        XCTAssertEqual(out.last!!.offsetMs, 315, accuracy: 1e-6)
    }

    func testStopsAtFadingEnd() {
        let tl = makeTimeline(mode: .defaultFading)
        let (t, _) = run(tl, hits(tl, 0..<110) { _ in 0 })
        XCTAssertEqual(t.count, tl.endOrdinal!)
    }

    /// Live mean and the final AlignmentMatcher mean agree within 1 ms on clean data.
    func testLiveMeanMatchesFinal() {
        let tl = makeTimeline(mode: .defaultFading)
        let range = 0..<tl.endOrdinal!
        var rng = TestRNG(state: 8)
        let hs = hits(tl, range) { n in 5 + (n >= 32 ? 0.8 * Double(n - 32) : 0) + rng.gaussian(sd: 7) }
        let (t, _) = run(tl, hs)
        let r = AlignmentMatcher().match(hits: hs, timeline: tl, scoredRange: range)
        let final = OffsetStats.compute(Array(r.offsetsByOrdinal.values))!.meanMs
        XCTAssertEqual(t.count, r.offsetsByOrdinal.count)
        XCTAssertEqual(t.meanMs!, final, accuracy: 1)
    }
}

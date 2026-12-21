import XCTest
import TimingCore
@testable import TimingSimulation

final class SyntheticPerformerTests: XCTestCase {
    let timeline = ExpectedTimeline(pattern: PatternPresets.quarters,
                                    clicks: ClickSchedule(grid: TempoGrid(bpm: 120, sampleRate: 48_000, originSample: 96_000),
                                                          mode: .standard))

    func testSameSeedSameHits() {
        let p = PerformerProfile(biasMs: -5, jitterSdMs: 10, missProbability: 0.1, extraProbability: 0.05)
        let a = SyntheticPerformer.perform(timeline: timeline, ordinals: 0..<200, profile: p, seed: 42)
        let b = SyntheticPerformer.perform(timeline: timeline, ordinals: 0..<200, profile: p, seed: 42)
        let c = SyntheticPerformer.perform(timeline: timeline, ordinals: 0..<200, profile: p, seed: 43)
        XCTAssertEqual(a.hits, b.hits)
        XCTAssertNotEqual(a.hits, c.hits)
    }

    func testGaussianMoments() {
        var rng = SeededRNG(seed: 7)
        let xs = (0..<20_000).map { _ in rng.nextGaussian(mean: 3, sd: 2) }
        let mean = xs.reduce(0, +) / Double(xs.count)
        let sd = (xs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(xs.count - 1)).squareRoot()
        XCTAssertEqual(mean, 3, accuracy: 0.05)
        XCTAssertEqual(sd, 2, accuracy: 0.05)
    }

    func testPerfectHitsLandOnTheGrid() {
        let perf = SyntheticPerformer.perform(timeline: timeline, ordinals: 0..<8, profile: .perfect, seed: 1)
        XCTAssertEqual(perf.hits.map(\.time), (0..<8).map { timeline.time(ofOrdinal: $0) })
    }
}

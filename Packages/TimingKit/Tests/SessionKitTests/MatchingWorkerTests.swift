import XCTest
import TimingCore
import TimingSimulation
@testable import SessionKit

final class MatchingWorkerTests: XCTestCase {
    private func makeTimeline(bpm: Double = 120, mode: SessionMode = .standard) -> ExpectedTimeline {
        var grid = TempoGrid(bpm: bpm, sampleRate: 48_000)
        grid.originSample = Int64(4 * grid.samplesPerBeat)
        let clicks = ClickSchedule(grid: grid, mode: mode, countInBars: 1)
        return ExpectedTimeline(pattern: PatternPresets.quarters, clicks: clicks)
    }

    private func worker(_ t: ExpectedTimeline) -> MatchingWorker {
        let mapping = SessionTimeMapping(startHostTime: 1_000, ticksPerSecond: 1e9, sampleRate: t.grid.sampleRate)
        return MatchingWorker(timeline: t, hostTime: { mapping.hostTime(forSample: $0) })
    }

    func testEndToEndSummary() {
        let t = makeTimeline()
        let w = worker(t)
        let perf = SyntheticPerformer.perform(timeline: t, ordinals: 0..<64,
                                              profile: PerformerProfile(biasMs: -12, jitterSdMs: 4), seed: 7)
        // Feed in small chunks, as the audio side would.
        var live: [LiveHit] = []
        for chunk in stride(from: 0, to: perf.hits.count, by: 5) {
            live += w.ingest(Array(perf.hits[chunk..<min(chunk + 5, perf.hits.count)]))
        }
        XCTAssertEqual(live.count, 64)
        XCTAssertEqual(live.first?.beatIndex, 0)
        XCTAssertEqual(live.last?.beatIndex, 63)
        XCTAssertEqual(Double(w.feed.runningMeanMs!), -12, accuracy: 2)
        XCTAssertEqual(w.feed.drain().count, 64)

        let stop = t.time(ofOrdinal: 64)
        guard case .completed(let s) = w.finish(stopSample: stop, latencyMs: 20, audioRoute: "Speaker") else {
            return XCTFail("expected a summary")
        }
        XCTAssertEqual(s.counts.matched, 64)
        XCTAssertEqual(s.counts.missed, 0)
        XCTAssertEqual(s.overall!.meanMs, -12, accuracy: 2)
        XCTAssertEqual(s.verdict, .rushing)
        XCTAssertEqual(s.durationSeconds, 32, accuracy: 0.01)
        XCTAssertEqual(s.latencyMs, 20)
        XCTAssertEqual(s.audioRoute, "Speaker")
        // Live and final agree on clean data.
        // The live number is the last eight notes; the summary covers the session.
        let recent = s.hits.filter { $0.kind == .matched }.suffix(8).compactMap { $0.offsetMs.map { Double($0) } }
        XCTAssertEqual(w.feed.runningMeanMs!, recent.reduce(0, +) / Double(recent.count), accuracy: 0.5)
    }

    func testCountInHitsAndExtrasAreNotLiveScored() {
        let t = makeTimeline()
        let w = worker(t)
        let countIn = DetectedHit(time: t.grid.time(ofBeat: -2))
        let onBeat = DetectedHit(time: t.time(ofOrdinal: 0) + t.grid.samples(ms: 5))
        let double = DetectedHit(time: t.time(ofOrdinal: 0) + t.grid.samples(ms: 20))
        let live = w.ingest([countIn, onBeat, double])
        XCTAssertEqual(live.count, 1)
        XCTAssertEqual(Double(live[0].offsetMs), 5, accuracy: 1e-3)
        XCTAssertEqual(live[0].band, .onBeat)
        XCTAssertEqual(w.recordedHitCount, 3)
    }

    func testTooShort() {
        let t = makeTimeline()
        let w = worker(t)
        w.ingest((0..<7).map { DetectedHit(time: t.time(ofOrdinal: $0)) })
        guard case .tooShort = w.finish(stopSample: t.time(ofOrdinal: 7)) else { return XCTFail() }
    }

    /// A few stray sounds over a long session aren't a performance.
    func testStraySoundsAreNotScoredOrShown() {
        let t = makeTimeline()
        let w = worker(t)
        w.ingest(stride(from: 0, to: 120, by: 10).map { DetectedHit(time: t.time(ofOrdinal: $0) + 900) })
        let beat = 0.5e9
        XCTAssertFalse(w.feed.isPlaying(now: UInt64(120 * beat), beatTicks: beat))
        guard case .tooShort = w.finish(stopSample: t.time(ofOrdinal: 120)) else { return XCTFail() }

        let p = worker(t)
        p.ingest((0..<16).map { DetectedHit(time: t.time(ofOrdinal: $0)) })
        let last = p.feed.recentHitTimes.last!
        XCTAssertTrue(p.feed.isPlaying(now: last, beatTicks: beat))
        XCTAssertFalse(p.feed.isPlaying(now: last + UInt64(9 * beat), beatTicks: beat), "stopped playing")
    }

    /// Room noise at random times, about one sound per beat, isn't a performance;
    /// very sloppy playing is.
    func testRandomNoiseIsNotScoredButSloppyPlayingIs() {
        let t = makeTimeline()
        for seed in 0..<20 {
            var rng = SeededRNG(seed: UInt64(seed))
            let noise = (0..<64).map { _ in t.time(ofOrdinal: 0) + rng.nextUnit() * 64 * t.grid.samplesPerBeat }.sorted()
            let w = worker(t)
            w.ingest(noise.map { DetectedHit(time: $0) })
            if case .completed = w.finish(stopSample: t.time(ofOrdinal: 64)) { XCTFail("noise scored, seed \(seed)") }

            let p = worker(t)
            p.ingest(SyntheticPerformer.perform(timeline: t, ordinals: 0..<64, profile: PerformerProfile(jitterSdMs: 60),
                                                seed: UInt64(seed)).hits)
            guard case .completed = p.finish(stopSample: t.time(ofOrdinal: 64)) else { XCTFail("playing refused, seed \(seed)"); continue }
        }
    }

    func testStopDuringCountInIsTooShort() {
        let t = makeTimeline()
        let w = worker(t)
        guard case .tooShort = w.finish(stopSample: t.grid.time(ofBeat: -1)) else { return XCTFail() }
    }

    func testIngestAfterFinishIsIgnored() {
        let t = makeTimeline()
        let w = worker(t)
        _ = w.finish(stopSample: 0)
        XCTAssertEqual(w.ingest([DetectedHit(time: t.time(ofOrdinal: 0))]).count, 0)
    }

    func testTestModeMapping() {
        XCTAssertEqual(TestMode.standard.sessionMode, .standard)
        XCTAssertEqual(TestMode.dropout.sessionMode, .defaultDropout)
    }

    func testLiveSessionFromSchedule() {
        let t = makeTimeline(mode: .defaultDropout)
        let live = LiveSession(schedule: t.clicks, startHostTime: 0, hostTicksPerSecond: 1e9,
                               outputLatencySamples: 0, feed: HitRingBuffer())
        XCTAssertEqual(live.countInBeats, 4)
        XCTAssertTrue(live.isAudible(-3))
        XCTAssertTrue(live.isAudible(1))     // quarters stage
        XCTAssertFalse(live.isAudible(17))   // halves stage, beat 2 of the bar
        XCTAssertFalse(live.isAudible(70))   // silence
        XCTAssertNil(live.stageLabel(-1))
        XCTAssertEqual(live.stageLabel(0), "STAGE 1 · QUARTER NOTES")
    }

    func testTimeMappingRoundTrip() {
        let m = SessionTimeMapping(startHostTime: 5_000_000_000, ticksPerSecond: 1e9, sampleRate: 48_000)
        XCTAssertEqual(m.hostTime(forSample: 48_000), 6_000_000_000)
        XCTAssertEqual(m.sample(forHostTime: 6_000_000_000), 48_000, accuracy: 1e-6)
        XCTAssertEqual(m.sample(forHostTime: 4_000_000_000), -48_000, accuracy: 1e-6)
    }
}

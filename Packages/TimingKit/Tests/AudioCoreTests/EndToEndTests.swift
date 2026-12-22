import XCTest
@testable import AudioCore
import TimingCore

/// Calibrate → session → offsets, entirely through the simulated route.
final class EndToEndTests: XCTestCase {
    func runSession(roundTrip r: Double, clickGain: Float, seed: UInt64, offsetsMs: [Double], skipEvery: Int? = nil,
                    sessionClickGain: Float? = nil, clockErrorPPM: Double = 0, sessionNoise: Float? = nil)
        throws -> (recovered: [(truth: Double, measured: Double)], clickOnlyDetections: Int, falsePositives: Int)
    {
        let fs = Sim.fs
        var scene = SimulatedAudioIO.Scene()
        scene.roundTripSeconds = r
        scene.clickGainAtMic = clickGain
        scene.clockErrorPPM = clockErrorPPM
        scene.seed = seed
        let cal = try Sim.calibrate(scene)
        let R = cal.estimate.residualSeconds * fs

        scene.seed = seed &+ 1000
        if let g = sessionClickGain { scene.clickGainAtMic = g }
        if let n = sessionNoise { scene.noiseRMS = n }
        let io = try Sim.makeIO(scene)
        let grid = TempoGrid(bpm: 120, sampleRate: fs, originSample: Int64(2.5 * fs))   // beat 0 at 2.5 s, after a 4-beat count-in
        let source = ClosureClickSource { from, to in
            (from..<to).map { ClickEvent(beat: $0, sampleTime: Int64(grid.time(ofBeat: Double($0)).rounded()), accent: $0 % 4 == 0, stageIndex: $0 < 0 ? nil : 0) }
        }
        let beats = offsetsMs.count
        var sched = ClickScheduler(grid: grid, source: source, firstBeat: -4, endBeat: beats, lookaheadSeconds: 1.5)
        let detector = EnergyOnsetDetector(config: .hitPath(withClickNotches: clickGain > 0), sampleRate: fs)
        let p = Sim.pipeline(io, detector: detector)
        p.latencySamples = R
        if clickGain > 0, let t = cal.template { p.tracker = ClickTracker(calibrated: t) }

        var expected: [Int: Double] = [:]
        for (b, off) in offsetsMs.enumerated() {
            if let k = skipEvery, b % k == k - 1 { continue }   // drummer rests on these beats
            let t = grid.time(ofBeat: Double(b)) + off / 1000 * fs
            expected[b] = off
            io.addHit(atSessionSample: t, amplitude: Float(0.15 + 0.15 * Double((b * 7919) % 100) / 100))
        }
        var onsets: [SessionOnset] = []
        let end = Int64(grid.time(ofBeat: Double(beats) + 1))
        while io.renderedSamples < end {
            let clicks = sched.tick(nowSample: io.renderedSamples, minLeadSamples: 256)
            io.schedule(clicks)
            p.expectClicks(clicks)
            onsets += Sim.run(io, p, until: min(end, io.renderedSamples + Int64(0.1 * fs)))
        }
        var recovered: [(Double, Double)] = []
        var fp = 0, clickOnly = 0
        var matched = Set<Int>()
        for o in onsets {
            let beat = Int(grid.beat(atTime: o.correctedSessionSample).rounded())
            let measured = (o.correctedSessionSample - grid.time(ofBeat: Double(beat))) / fs * 1000
            if let truth = expected[beat], abs(measured - truth) < 5, !matched.contains(beat) {
                matched.insert(beat)
                recovered.append((truth, measured))
            } else {
                fp += 1
                if expected[beat] == nil && beat >= 0 && beat < beats && abs(measured) < 5 { clickOnly += 1 }
            }
        }
        let missed = expected.filter { !matched.contains($0.key) }.sorted { $0.key < $1.key }
        if !missed.isEmpty { print("missed beats/offsets:", missed.map { "\($0.key):\(Int($0.value))" }.joined(separator: " ")) }
        return (recovered, clickOnly, fp)
    }

    func testSpeakerRouteRecoversScriptedOffsets() throws {
        var rng = SplitMix64(seed: 21)
        let offsets = (0..<64).map { _ in (rng.nextUnit() - 0.5) * 60 }   // ±30 ms
        let res = try runSession(roundTrip: 0.035, clickGain: 0.5, seed: 3, offsetsMs: offsets, skipEvery: 4)
        let errs = res.recovered.map { abs($0.measured - $0.truth) }
        let hits = offsets.count - offsets.count / 4
        print(String(format: "speaker e2e: %d/%d hits, max |err| %.3f ms, median %.3f ms, false %d, click-only %d",
                     res.recovered.count, hits, errs.max() ?? -1, RobustStats.median(errs) ?? -1, res.falsePositives, res.clickOnlyDetections))
        XCTAssertGreaterThanOrEqual(Double(res.recovered.count), 0.97 * Double(hits))
        XCTAssertEqual(res.clickOnlyDetections, 0, "click bleed detected as a hit")
        XCTAssertEqual(res.falsePositives, 0)
        XCTAssertLessThanOrEqual(RobustStats.quantile(errs, 0.95)!, 0.5)
    }

    /// The speaker got 6 % louder and the room noise 10 dB higher since calibration.
    func testRobustToGainChangeAndNoise() throws {
        var rng = SplitMix64(seed: 5)
        let offsets = (0..<48).map { _ in (rng.nextUnit() - 0.5) * 40 }
        let res = try runSession(roundTrip: 0.035, clickGain: 0.5, seed: 4, offsetsMs: offsets, skipEvery: 3,
                                 sessionClickGain: 0.53, sessionNoise: 0.003)
        let hits = offsets.count - offsets.count / 3
        XCTAssertGreaterThanOrEqual(Double(res.recovered.count), 0.97 * Double(hits))
        XCTAssertEqual(res.clickOnlyDetections, 0)
        XCTAssertLessThanOrEqual(RobustStats.quantile(res.recovered.map { abs($0.measured - $0.truth) }, 0.95)!, 0.5)
    }

    /// A 50 ppm audio-vs-host clock mismatch: with output timestamps fed to the
    /// mapper, nothing drifts (at nominal rate it would drift ~1.6 ms over this run).
    func testClockRateMismatchDoesNotDrift() throws {
        let offsets = (0..<64).map { Double($0 % 5) * 4 - 7 }
        let res = try runSession(roundTrip: 0.035, clickGain: 0.5, seed: 6, offsetsMs: offsets, clockErrorPPM: 50)
        XCTAssertGreaterThanOrEqual(Double(res.recovered.count), 0.96 * Double(offsets.count))
        let late = res.recovered.suffix(10).map { abs($0.measured - $0.truth) }
        XCTAssertLessThanOrEqual(late.max()!, 0.5, "no drift by the end")
    }

    func testOnBeatHitsSurviveTheBleedGate() throws {
        // Tight, but human: repeated exact 0.0 ms is how the app knows its own click.
        var rng = SplitMix64(seed: 12)
        let offsets = (0..<32).map { _ in 4 * rng.nextGaussian() }
        let res = try runSession(roundTrip: 0.012, clickGain: 0.5, seed: 8, offsetsMs: offsets)
        XCTAssertGreaterThanOrEqual(Double(res.recovered.count), 0.97 * Double(offsets.count))
        XCTAssertLessThanOrEqual(res.recovered.map { abs($0.measured - $0.truth) }.max()!, 1.0)
    }
}

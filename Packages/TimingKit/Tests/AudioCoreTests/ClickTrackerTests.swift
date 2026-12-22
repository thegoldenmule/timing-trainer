import XCTest
@testable import AudioCore
import TimingCore

/// The app must never score its own click, whatever happened since calibration.
final class ClickTrackerTests: XCTestCase {
    struct Outcome { var onsets: [(beat: Int, ms: Double)]; var checks: [ClickCheck]; var tracker: ClickTracker }

    /// Calibrates quietly (as on a real phone), then plays a 4-beat count-in and `beats` beats at 120 bpm.
    private func session(beats: Int = 40, gainDb: Double = 0, shiftMs: Double = 0, laterGainDb: Double? = nil,
                         roomSeed: UInt64 = 99, hits: [Int: Double] = [:], amplitude: Float = 0.1) throws -> Outcome {
        var scene = SimulatedAudioIO.Scene()
        scene.seed = 31
        scene.clickGainAtMic = 0.007
        scene.noiseRMS = 0.0002
        let cal = try Sim.calibrate(scene)
        scene.seed = 77
        scene.roomSeed = roomSeed
        scene.roundTripSeconds += shiftMs / 1000
        scene.clickGainAtMic *= Float(pow(10, gainDb / 20))
        let io = SimulatedAudioIO(scene: scene)
        // The volume can change again halfway: that click is a scaled copy of the sound.
        let later = Float(pow(10, (laterGainDb ?? gainDb) / 20 - gainDb / 20))
        let normal = ClickRenderer.render(.normal, sampleRate: Sim.fs)
        try io.start(clickSounds: [.normal: normal, .accent: normal.map { $0 * later }])
        try io.startTransport(atHostTime: Sim.t0)
        let p = Sim.pipeline(io, detector: EnergyOnsetDetector(config: .hitPath(withClickNotches: true), sampleRate: Sim.fs))
        p.latencySamples = cal.estimate.residualSeconds * Sim.fs
        let tracker = ClickTracker(calibrated: try XCTUnwrap(cal.template))
        var checks: [ClickCheck] = []
        tracker.onCheck = { checks.append($0) }
        p.tracker = tracker
        let zero = 24_000.0 * 6
        for b in -4..<beats {
            let at = Int64(zero + 24_000 * Double(b))
            io.schedule([ScheduledClick(sessionSample: at, sound: b >= beats / 2 ? .accent : .normal, beat: b)])
            p.expectClicks([ScheduledClick(sessionSample: at, sound: .normal, beat: b)])
        }
        // The drummer plays to the click as heard, so hits move with `shiftMs` too (same round trip).
        for (b, ms) in hits { io.addHit(atSessionSample: zero + 24_000 * Double(b) + ms * 48, amplitude: amplitude) }
        let onsets = Sim.run(io, p, until: Int64(zero) + 24_000 * Int64(beats + 1)).map { o -> (beat: Int, ms: Double) in
            let b = ((o.correctedSessionSample - zero) / 24_000).rounded()
            return (Int(b), (o.correctedSessionSample - zero - b * 24_000) / 48)
        }
        return Outcome(onsets: onsets, checks: checks, tracker: tracker)
    }

    /// The failure seen on a phone: calibrated quietly, then volume up 21 dB, nobody playing.
    func testSilentDrummerScoresNothingAtAnyVolume() throws {
        for db in [-6.0, 0, 6, 12, 21, 30] {
            let r = try session(gainDb: db)
            XCTAssertEqual(r.onsets.count, 0, "\(db) dB: \(r.onsets)")
            XCTAssertEqual(ClickStatus.from(r.checks), .synced, "\(db) dB")
        }
    }

    func testVolumeAndSpeakerSoundChange() throws {
        let louder = try session(gainDb: 6, laterGainDb: 24)
        XCTAssertEqual(louder.onsets.count, 0, "turned up mid-session: \(louder.onsets)")
        let quieter = try session(gainDb: 21, laterGainDb: 9)
        XCTAssertEqual(quieter.onsets.count, 0, "turned down mid-session: \(quieter.onsets)")
        // The phone moved: the click sounds different from calibration.
        let moved = try session(gainDb: 21, roomSeed: 5)
        XCTAssertEqual(moved.onsets.count, 0, "moved: \(moved.onsets)")
    }

    /// Taps on and around a loud click are all found, at their true offsets.
    func testTapsOverALoudClick() throws {
        let taps = Dictionary(uniqueKeysWithValues: (0..<40).map { ($0, Double(($0 * 7) % 41) - 20) })
        let r = try session(gainDb: 21, hits: taps)
        XCTAssertEqual(r.onsets.map(\.beat), Array(0..<40))
        for o in r.onsets { XCTAssertEqual(o.ms, taps[o.beat]!, accuracy: 1.0) }
        let onTop = try session(gainDb: 21, hits: Dictionary(uniqueKeysWithValues: (0..<40).map { ($0, 0.0) }))
        XCTAssertGreaterThanOrEqual(onTop.onsets.count, 39)
        for o in onTop.onsets { XCTAssertEqual(o.ms, 0, accuracy: 1.0) }
    }

    /// The click arrives at a different time than calibrated: the app zeroes on
    /// it, and taps shift by the same amount.
    func testZeroFollowsTheClickAndTapsMoveWithIt() throws {
        for shift in [-5.0, 4, 8] {
            let r = try session(gainDb: 21, shiftMs: shift, hits: Dictionary(uniqueKeysWithValues: (0..<40).map { ($0, 12.0) }))
            XCTAssertEqual(r.tracker.offsetSamples / 48, shift, accuracy: 0.3)
            XCTAssertGreaterThanOrEqual(r.onsets.count, 39)
            for o in r.onsets { XCTAssertEqual(o.ms, 12, accuracy: 1.0) }
        }
    }

    func testSilentSpeakerIsNotHeard() throws {
        let r = try session(gainDb: -60)
        XCTAssertEqual(ClickStatus.from(r.checks), .notHeard)
        XCTAssertEqual(r.onsets.count, 0)
    }
}

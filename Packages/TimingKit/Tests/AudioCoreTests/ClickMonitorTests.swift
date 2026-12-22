import XCTest
@testable import AudioCore
import TimingCore

final class ClickMonitorTests: XCTestCase {
    /// Calibrates on one scene, then plays 16 clicks on another and returns the checks.
    private func checks(shiftMs: Double = 0, gain: Float = 1, noise: Float = 0.001, hitAmplitude: Float? = nil,
                        quietClick: Bool = false) throws -> [ClickCheck] {
        var scene = SimulatedAudioIO.Scene()
        scene.seed = 31
        // About the level of a real phone speaker at its own mic (template peak ~0.004).
        if quietClick { scene.clickGainAtMic = 0.007; scene.noiseRMS = 0.0001 }
        let template = try XCTUnwrap(try Sim.calibrate(scene).template)
        scene.seed = 77
        scene.roundTripSeconds += shiftMs / 1000
        scene.clickGainAtMic *= gain
        scene.noiseRMS = noise
        let io = try Sim.makeIO(scene)
        let p = Sim.pipeline(io, detector: EnergyOnsetDetector(config: .hitPath(withClickNotches: true), sampleRate: Sim.fs))
        let monitor = ClickMonitor(template: template)
        var out: [ClickCheck] = []
        monitor.onCheck = { out.append($0) }
        p.monitor = monitor
        let clicks = (0..<16).map { ScheduledClick(sessionSample: Int64(24_000 * ($0 + 1)), sound: $0 % 4 == 0 ? .accent : .normal, beat: $0) }
        io.schedule(clicks)
        p.expectClicks(clicks)
        if let a = hitAmplitude { for c in clicks { io.addHit(atSessionSample: Double(c.sessionSample), amplitude: a) } }
        _ = Sim.run(io, p, until: 24_000 * 18)
        XCTAssertEqual(out.map(\.beat), Array(0..<16))
        return out
    }

    func testUnchangedRouteReadsZero() throws {
        for c in try checks() {
            XCTAssertEqual(c.result, .heard)
            XCTAssertEqual(c.offsetMs ?? 99, 0, accuracy: 0.05)
            XCTAssertEqual(c.gainDb ?? 99, 0, accuracy: 0.5)
        }
    }

    func testMeasuresShift() throws {
        for ms in [-6.0, 3.3, 7] {
            for c in try checks(shiftMs: ms) {
                XCTAssertEqual(c.result, .heard)
                XCTAssertEqual(Double(c.offsetMs ?? 99), ms, accuracy: 0.05)
            }
        }
    }

    func testMeasuresVolumeChange() throws {
        for c in try checks(gain: 2) { XCTAssertEqual(c.gainDb ?? 99, 6, accuracy: 0.5) }
        for c in try checks(gain: 0.25) { XCTAssertEqual(c.gainDb ?? 99, -12, accuracy: 0.5) }
    }

    func testQuietPhoneClickIsHeard() throws {
        for c in try checks(noise: 0.0001, quietClick: true) {
            XCTAssertEqual(c.result, .heard)
            XCTAssertEqual(c.offsetMs ?? 99, 0, accuracy: 0.1)
        }
    }

    func testSilentClickIsMissing() throws {
        XCTAssertTrue(try checks(gain: 0).allSatisfy { $0.result == .missing })
    }

    /// Loud noise or hits over a click that can't be heard say nothing about calibration.
    func testCoveredClickIsMaskedNotMissing() throws {
        XCTAssertTrue(try checks(gain: 0, noise: 0.05, quietClick: true).allSatisfy { $0.result == .masked })
        let hits = try checks(hitAmplitude: 0.3, quietClick: true)
        XCTAssertFalse(hits.contains { $0.result == .heard && abs($0.offsetMs!) > 1 }, "\(hits)")
        XCTAssertGreaterThan(hits.filter { $0.result == .masked }.count, 12)
    }
}

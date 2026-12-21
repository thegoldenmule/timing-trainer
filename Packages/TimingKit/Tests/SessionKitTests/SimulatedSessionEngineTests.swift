import XCTest
import TimingCore
import TimingSimulation
@testable import SessionKit

final class SimulatedSessionEngineTests: XCTestCase {
    /// A sleeper that advances the manual clock instead of waiting.
    private func fastEngine(profile: PerformerProfile, calibrated: Bool = true) -> (SimulatedSessionEngine, ManualSessionClock) {
        let clock = ManualSessionClock()
        let engine = SimulatedSessionEngine(profile: profile, clock: clock, sleep: { seconds in
            clock.advance(seconds: seconds)
            await Task.yield()
        }, calibrated: calibrated)
        return (engine, clock)
    }

    func testCalibrationReportsProgress() async throws {
        let (engine, _) = fastEngine(profile: .perfect, calibrated: false)
        XCTAssertFalse(engine.isCalibrated)
        let steps = Steps()
        let result = try await engine.calibrate { steps.add($0) }
        XCTAssertEqual(steps.values.count, 12)
        XCTAssertEqual(steps.values.last, 1)
        XCTAssertEqual(result.latencyMs, 24)
        XCTAssertTrue(engine.isCalibrated)
    }

    func testDropoutSessionRunsUntilStoppedAndScores() async throws {
        let profile = PerformerProfile(biasMs: 4, jitterSdMs: 3)
        let (engine, _) = fastEngine(profile: profile)
        let live = try await engine.start(SessionConfig(bpm: 120, mode: .dropout))
        XCTAssertEqual(live.countInBeats, 4)
        XCTAssertEqual(live.stageLabel(70), "STAGE 5 · SILENCE")
        XCTAssertEqual(live.stageLabel(400), "STAGE 5 · SILENCE")   // silence never ends on its own

        // Play well into the silence (30 bars = 120 beats), then stop.
        while live.feed.hitCount < 120 { try await Task.sleep(nanoseconds: 200_000) }
        guard case .completed(let s) = await engine.stop() else { return XCTFail("expected summary") }
        XCTAssertGreaterThanOrEqual(s.counts.matched, 118)
        XCTAssertLessThanOrEqual(s.counts.expected - s.counts.matched, 2)
        XCTAssertEqual(s.overall!.meanMs, 4, accuracy: 1.5)
        XCTAssertEqual(s.stages.count, 5)
        XCTAssertTrue(s.stages.allSatisfy(\.reached))
        XCTAssertEqual(s.mode, .defaultDropout)
    }

    func testStandardSessionStopMidway() async throws {
        let profile = PerformerProfile(biasMs: -10, jitterSdMs: 5, missProbability: 0.05)
        let (engine, _) = fastEngine(profile: profile)
        let live = try await engine.start(SessionConfig(bpm: 100, mode: .standard))
        // Let it play until about 40 hits have been scored.
        while live.feed.hitCount < 40 { try await Task.sleep(nanoseconds: 200_000) }
        guard case .completed(let s) = await engine.stop() else { return XCTFail("expected summary") }
        XCTAssertGreaterThanOrEqual(s.counts.matched, 38)
        XCTAssertEqual(s.overall!.meanMs, -10, accuracy: 3)
        XCTAssertEqual(s.verdict, .rushing)
        XCTAssertEqual(s.bpm, 100)
        // Stopped: a second stop has nothing to score.
        guard case .tooShort = await engine.stop() else { return XCTFail() }
    }

    func testStopRightAwayIsTooShort() async throws {
        let (engine, _) = fastEngine(profile: .perfect)
        _ = try await engine.start(SessionConfig(bpm: 120, mode: .standard))
        guard case .tooShort = await engine.stop() else { return XCTFail() }
    }

    func testPatternFromConfig() async throws {
        let (engine, _) = fastEngine(profile: .perfect)
        let live = try await engine.start(SessionConfig(bpm: 90, mode: .standard, patternID: "eighths"))
        while live.feed.hitCount < 20 { try await Task.sleep(nanoseconds: 200_000) }
        guard case .completed(let s) = await engine.stop() else { return XCTFail() }
        XCTAssertEqual(s.patternID, "eighths")
        XCTAssertEqual(s.overall!.meanMs, 0, accuracy: 0.1)
    }
}

private final class Steps: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [Double] = []
    func add(_ v: Double) { lock.withLock { _values.append(v) } }
    var values: [Double] { lock.withLock { _values } }
}

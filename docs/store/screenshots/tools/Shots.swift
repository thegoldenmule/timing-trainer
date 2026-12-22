// Added to a throwaway copy of the app by make.sh. Never part of the real app.
// Drives the app's real RootView / SessionController to one screen per launch
// (env SHOT=1...5), then writes a marker file (env SHOT_READY).
import Foundation
import SessionKit
import SwiftUI
import TimingCore
import TimingSimulation
import UIKit

/// The host clock, except that it can be told to stop at a given tick. The live
/// screen then holds one true frame of the session for as long as we need.
enum Shots {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stopTick = UInt64.max
    static var clockNow: UInt64 { lock.withLock { min(mach_absolute_time(), stopTick) } }
    static func stop(at tick: UInt64) { lock.withLock { stopTick = tick } }

    static let shot = Int(ProcessInfo.processInfo.environment["SHOT"] ?? "") ?? 1

    @MainActor static func model() -> AppModel {
        let engine = ShotEngine()
        let model = AppModel(engine: engine, history: .preview(shot == 5 ? history() : []))
        Task { @MainActor in
            switch shot {
            case 1:   // on a downbeat, 14 ms in: circle at its brightest
                await live(model, engine, bpm: 100, mode: .standard, beat: 12, afterMs: 14)
            case 2:   // whole-note stage: a beat with no click
                await live(model, engine, bpm: 120, mode: .dropout, beat: 39, afterMs: 110)
            case 3, 4:
                await model.session.start(SessionConfig(bpm: shot == 3 ? 110 : 100, mode: shot == 3 ? .dropout : .standard))
                await model.session.stop()
                try? await Task.sleep(for: .seconds(3.5))   // count-up and confetti finished
            default:
                model.showingHistory = true
                try? await Task.sleep(for: .seconds(2))
            }
            ready()
        }
        return model
    }

    @MainActor private static func live(_ model: AppModel, _ engine: ShotEngine, bpm: Double, mode: TestMode,
                                        beat: Int, afterMs: Double) async {
        await model.session.start(SessionConfig(bpm: bpm, mode: mode))
        guard let live = model.session.liveSession else { fatalError("no live session") }
        let seconds = live.grid.time(ofBeat: Double(beat)) / live.grid.sampleRate + afterMs / 1000
        let tick = live.startHostTime + UInt64(seconds * live.hostTicksPerSecond)
        stop(at: tick)
        while clockNow < tick { try? await Task.sleep(for: .milliseconds(50)) }
        try? await Task.sleep(for: .seconds(1))   // let the number settle
    }

    private static func ready() {
        guard let path = ProcessInfo.processInfo.environment["SHOT_READY"] else { return }
        FileManager.default.createFile(atPath: path, contents: Data(log.utf8))
    }

    // MARK: Sample data

    /// What was scored, written to the marker file for checking.
    nonisolated(unsafe) private static var log = ""

    /// A seeded drummer's hit times, scored by the same MatchingWorker, matcher
    /// and scorer that score a real session when Stop is tapped.
    static func play(bpm: Double, mode: TestMode, bars: Double, _ p: PerformerProfile, seed: UInt64,
                     hoursAgo: Double = 0) -> SessionSummary {
        var grid = TempoGrid(bpm: bpm, sampleRate: 48_000)
        grid.originSample = Int64((4 * grid.samplesPerBeat).rounded())
        let timeline = ExpectedTimeline(pattern: PatternPresets.quarters,
                                        clicks: ClickSchedule(grid: grid, mode: mode.sessionMode, countInBars: 1))
        let stop = grid.time(ofBeat: bars * 4)
        let range = timeline.scoredRange(stopTime: stop)
        let worker = MatchingWorker(timeline: timeline, hostTime: { UInt64(max(0, $0)) })
        worker.ingest(SyntheticPerformer.perform(timeline: timeline, ordinals: range, profile: p, seed: seed).hits)
        guard case .completed(let s) = worker.finish(stopSample: stop, date: Date(timeIntervalSinceNow: -3600 * hoursAgo),
                                                     latencyMs: 24, audioRoute: "Speaker") else { fatalError("too short") }
        print(mode, bpm, s.verdict, s.overall!.meanMs, s.overall!.sdMs, s.consistencyScore, s.isTight, s.counts,
              s.stages.map { $0.stats?.meanMs ?? .nan }, to: &log)
        return s
    }

    /// Solid with the click, then later and later once it thins out.
    static func dropoutRun(hoursAgo: Double = 0) -> SessionSummary {
        play(bpm: 110, mode: .dropout, bars: 24,
             PerformerProfile(biasMs: -3, jitterSdMs: 7, driftMsPerBeat: 0.8, driftStartBeat: 28, missProbability: 0.02),
             seed: 5, hoursAgo: hoursAgo)
    }

    static func tightRun(hoursAgo: Double = 0) -> SessionSummary {
        play(bpm: 100, mode: .standard, bars: 26, PerformerProfile(biasMs: -3, jitterSdMs: 6, missProbability: 0.01),
             seed: 11, hoursAgo: hoursAgo)
    }

    /// Several days of practice. The taller phone has room for one more card.
    @MainActor static func history() -> [SessionSummary] {
        let all = [
            tightRun(hoursAgo: 0.2),
            dropoutRun(hoursAgo: 0.5),
            play(bpm: 140, mode: .standard, bars: 32, PerformerProfile(biasMs: -17, jitterSdMs: 10, missProbability: 0.02), seed: 2, hoursAgo: 26),
            play(bpm: 80, mode: .standard, bars: 16, PerformerProfile(biasMs: 14, jitterSdMs: 11, missProbability: 0.02), seed: 3, hoursAgo: 27),
            play(bpm: 120, mode: .dropout, bars: 20, PerformerProfile(biasMs: 1, jitterSdMs: 8, driftMsPerBeat: 0.05, driftStartBeat: 30), seed: 8, hoursAgo: 75),
            play(bpm: 90, mode: .dropout, bars: 22, PerformerProfile(biasMs: -4, jitterSdMs: 12, driftMsPerBeat: -1.0, driftStartBeat: 22, missProbability: 0.03), seed: 9, hoursAgo: 124),
            play(bpm: 100, mode: .standard, bars: 20, PerformerProfile(biasMs: -11, jitterSdMs: 13, missProbability: 0.03), seed: 6, hoursAgo: 170),
        ]
        return UIScreen.main.bounds.height > 900 ? all : Array(all.dropLast())
    }
}

struct ShotClock: SessionClock {
    var now: UInt64 { Shots.clockNow }
    var ticksPerSecond: Double { SystemSessionClock().ticksPerSecond }
}

/// The app's own simulated engine on the stoppable clock. For the two summary
/// shots, Stop returns the full scored run instead of a second of playing.
final class ShotEngine: SessionEngine, @unchecked Sendable {
    private let inner = SimulatedSessionEngine(
        profile: Shots.shot == 2
            ? PerformerProfile(biasMs: 0, jitterSdMs: 6, driftMsPerBeat: 1.0, driftStartBeat: 22)
            : PerformerProfile(biasMs: -9, jitterSdMs: 9),
        clock: ShotClock(), calibrated: true, seed: Shots.shot == 2 ? 21 : 4)

    func requestMicPermission() async -> Bool { true }
    var currentRoute: AudioRouteDescription { inner.currentRoute }
    var isCalibrated: Bool { inner.isCalibrated }
    func calibrate(progress: @escaping @Sendable (Double) -> Void) async throws -> CalibrationResult {
        try await inner.calibrate(progress: progress)
    }
    func start(_ config: SessionConfig) async throws -> LiveSession { try await inner.start(config) }
    func stop() async -> SessionOutcome {
        let outcome = await inner.stop()
        switch Shots.shot {
        case 3: return .completed(Shots.dropoutRun())
        case 4: return .completed(Shots.tightRun())
        default: return outcome
        }
    }
    var events: AsyncStream<EngineEvent> { inner.events }
}

import Foundation
import TimingCore
import TimingSimulation

/// A `SessionEngine` with no audio: a synthetic drummer plays the session in
/// real time (or as fast as the injected clock and sleeper allow). Used by the
/// simulator, previews and tests. Scoring goes through the same
/// `MatchingWorker` as the real engine.
public final class SimulatedSessionEngine: SessionEngine, @unchecked Sendable {
    public typealias Sleeper = @Sendable (_ seconds: Double) async -> Void

    public static let defaultProfile = PerformerProfile(biasMs: -6, jitterSdMs: 9, driftMsPerBeat: 0,
                                                        missProbability: 0.03, extraProbability: 0.01)

    public var profile: PerformerProfile {
        get { lock.withLock { _profile } }
        set { lock.withLock { _profile = newValue } }
    }

    public let events: AsyncStream<EngineEvent>

    private let clock: any SessionClock
    private let sleep: Sleeper
    private let sampleRate: Double
    private let startDelaySeconds: Double
    private let calibrationLatencyMs: Double
    private let calibrationStepSeconds: Double
    private let seed: UInt64
    private let continuation: AsyncStream<EngineEvent>.Continuation

    private let lock = NSLock()
    private var _profile: PerformerProfile
    private var calibrated: Bool
    private var running: Running?

    private struct Running {
        let worker: MatchingWorker
        let mapping: SessionTimeMapping
        let task: Task<Void, Never>
    }

    /// - Parameters:
    ///   - clock: host clock; inject `ManualSessionClock` plus a sleeper that advances it to run faster than real time.
    ///   - sleep: how the performer waits; the default uses `Task.sleep`.
    public init(profile: PerformerProfile = SimulatedSessionEngine.defaultProfile,
                clock: any SessionClock = SystemSessionClock(),
                sleep: Sleeper? = nil,
                sampleRate: Double = 48_000,
                calibrated: Bool = false,
                calibrationLatencyMs: Double = 24,
                calibrationStepSeconds: Double = 0.45,
                startDelaySeconds: Double = 0.3,
                seed: UInt64 = 0x5EED) {
        _profile = profile
        self.clock = clock
        self.sleep = sleep ?? { seconds in
            guard seconds > 0 else { await Task.yield(); return }
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
        }
        self.sampleRate = sampleRate
        self.calibrated = calibrated
        self.calibrationLatencyMs = calibrationLatencyMs
        self.calibrationStepSeconds = calibrationStepSeconds
        self.startDelaySeconds = startDelaySeconds
        self.seed = seed
        let pair = AsyncStream.makeStream(of: EngineEvent.self)
        events = pair.stream
        continuation = pair.continuation
    }

    deinit {
        running?.task.cancel()
        continuation.finish()
    }

    public func requestMicPermission() async -> Bool { true }

    public var currentRoute: AudioRouteDescription {
        AudioRouteDescription(id: "simulated-speaker", displayName: "Simulated speaker", isBluetooth: false)
    }

    public var isCalibrated: Bool { lock.withLock { calibrated } }

    public func calibrate(progress: @escaping @Sendable (Double) -> Void) async throws -> CalibrationResult {
        let clicks = 12
        for i in 1...clicks {
            await sleep(calibrationStepSeconds)
            try Task.checkCancellation()
            progress(Double(i) / Double(clicks))
        }
        lock.withLock { calibrated = true }
        return CalibrationResult(latencyMs: calibrationLatencyMs, confidence: .high)
    }

    public func start(_ config: SessionConfig) async throws -> LiveSession {
        _ = await stop()   // never run two sessions at once

        let pattern = PatternPresets.pattern(id: config.patternID) ?? PatternPresets.quarters
        var grid = TempoGrid(bpm: config.bpm, sampleRate: sampleRate)
        let countInBeats = max(0, config.countInBars) * grid.timeSignature.beatsPerBar
        grid.originSample = Int64((Double(countInBeats) * grid.samplesPerBeat).rounded())
        let schedule = ClickSchedule(grid: grid, mode: config.mode.sessionMode, countInBars: config.countInBars)
        let timeline = ExpectedTimeline(pattern: pattern, clicks: schedule)

        let start = clock.now &+ UInt64(startDelaySeconds * clock.ticksPerSecond)
        let mapping = SessionTimeMapping(startHostTime: start, ticksPerSecond: clock.ticksPerSecond, sampleRate: sampleRate)
        let feed = HitRingBuffer()
        let worker = MatchingWorker(timeline: timeline, feed: feed,
                                    hostTime: { mapping.hostTime(forSample: $0) })

        let task = Task.detached(priority: .userInitiated) { [clock, sleep, profile, seed, continuation] in
            await Self.perform(timeline: timeline, worker: worker, mapping: mapping, clock: clock,
                               sleep: sleep, profile: profile, seed: seed)
            if !Task.isCancelled { continuation.yield(.finished) }
        }
        lock.withLock { running = Running(worker: worker, mapping: mapping, task: task) }

        return LiveSession(schedule: schedule, startHostTime: start, hostTicksPerSecond: clock.ticksPerSecond,
                           outputLatencySamples: 0, feed: feed)
    }

    public func stop() async -> SessionOutcome {
        guard let run = lock.withLock({ () -> Running? in
            defer { running = nil }
            return running
        }) else { return .tooShort }
        run.task.cancel()
        let stopSample = run.mapping.sample(forHostTime: clock.now)
        return run.worker.finish(stopSample: stopSample, latencyMs: calibrationLatencyMs,
                                 audioRoute: currentRoute.displayName)
    }

    /// Plays one cycle of the pattern at a time, waiting until each hit's host time.
    private static func perform(timeline: ExpectedTimeline, worker: MatchingWorker, mapping: SessionTimeMapping,
                                clock: any SessionClock, sleep: Sleeper, profile: PerformerProfile, seed: UInt64) async {
        let perCycle = max(1, timeline.notesPerCycle)
        let end = timeline.endOrdinal
        var first = 0
        var cycle: UInt64 = 0
        while !Task.isCancelled {
            var last = first + perCycle
            if let end { last = min(last, end) }
            guard first < last else { break }
            let performance = SyntheticPerformer.perform(timeline: timeline, ordinals: first..<last,
                                                         profile: profile, seed: seed &+ cycle)
            for hit in performance.hits {
                await waitUntil(mapping.hostTime(forSample: hit.time), clock: clock, sleep: sleep)
                if Task.isCancelled { return }
                worker.ingest([hit])
            }
            first = last
            cycle += 1
        }
        // Fading: let the last note's window close before reporting the end.
        if let end, !Task.isCancelled {
            let tail = timeline.time(ofOrdinal: end - 1) + 0.5 * timeline.gap(around: end - 1).next
            await waitUntil(mapping.hostTime(forSample: tail), clock: clock, sleep: sleep)
        }
    }

    private static func waitUntil(_ host: UInt64, clock: any SessionClock, sleep: Sleeper) async {
        while !Task.isCancelled {
            let now = clock.now
            if now >= host { return }
            await sleep(Double(host - now) / clock.ticksPerSecond)
        }
    }
}

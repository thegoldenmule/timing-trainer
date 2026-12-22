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
    private let usesRealTime: Bool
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
        var micTask: Task<Void, Never>? = nil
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
        usesRealTime = sleep == nil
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

        let hitLog = SimulatedHitLog()
        let task = Task.detached(priority: .userInitiated) { [clock, sleep, profile, seed, continuation] in
            await Self.perform(timeline: timeline, worker: worker, mapping: mapping, clock: clock,
                               sleep: sleep, profile: profile, seed: seed, hitLog: hitLog)
            if !Task.isCancelled { continuation.yield(.finished) }
        }
        // A synthetic mic signal for the waveform, only in real time (tests
        // drive a manual clock through `sleep`, which this would disturb).
        let meter = MicLevelMeter(sampleRate: sampleRate)
        let clickChecks = ClickCheckFeed()
        var micTask: Task<Void, Never>?
        if usesRealTime {
            micTask = Task.detached(priority: .utility) { [clock, seed] in
                await Self.renderMic(meter: meter, hitLog: hitLog, schedule: schedule, clickChecks: clickChecks,
                                     mapping: mapping, clock: clock, seed: seed)
            }
        }
        lock.withLock { running = Running(worker: worker, mapping: mapping, task: task, micTask: micTask) }

        var live = LiveSession(schedule: schedule, startHostTime: start, hostTicksPerSecond: clock.ticksPerSecond,
                               outputLatencySamples: 0, feed: feed)
        live.mic = meter
        if usesRealTime { live.clickChecks = clickChecks }
        return live
    }

    public func stop() async -> SessionOutcome {
        guard let run = lock.withLock({ () -> Running? in
            defer { running = nil }
            return running
        }) else { return .tooShort }
        run.task.cancel()
        run.micTask?.cancel()
        let stopSample = run.mapping.sample(forHostTime: clock.now)
        return run.worker.finish(stopSample: stopSample, latencyMs: calibrationLatencyMs,
                                 audioRoute: currentRoute.displayName)
    }

    /// Plays one cycle of the pattern at a time, waiting until each hit's host time.
    private static func perform(timeline: ExpectedTimeline, worker: MatchingWorker, mapping: SessionTimeMapping,
                                clock: any SessionClock, sleep: Sleeper, profile: PerformerProfile, seed: UInt64,
                                hitLog: SimulatedHitLog) async {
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
                hitLog.add(hit.time)
                worker.ingest([hit])
            }
            first = last
            cycle += 1
        }
        // Dropout: let the last note's window close before reporting the end.
        if let end, !Task.isCancelled {
            let tail = timeline.time(ofOrdinal: end - 1) + 0.5 * timeline.gap(around: end - 1).next
            await waitUntil(mapping.hostTime(forSample: tail), clock: clock, sleep: sleep)
        }
    }

    /// Fills the meter in real time: a low noise floor plus a sharp, decaying
    /// burst at each simulated hit.
    private static func renderMic(meter: MicLevelMeter, hitLog: SimulatedHitLog, schedule: ClickSchedule,
                                  clickChecks: ClickCheckFeed, mapping: SessionTimeMapping,
                                  clock: any SessionClock, seed: UInt64) async {
        var rng = SeededRNG(seed: seed &+ 0x5EED)
        let dt = meter.bucketSeconds
        var beat = -schedule.countInBeats
        var clicks: [Double] = []
        var t = mapping.sample(forHostTime: clock.now) / mapping.sampleRate
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 16_000_000)
            let now = mapping.sample(forHostTime: clock.now) / mapping.sampleRate
            while schedule.grid.time(ofBeat: Double(beat)) / mapping.sampleRate <= now {
                if schedule.isAudible(beat: beat) {
                    clickChecks.push(ClickCheck(beat: beat, result: .heard, offsetMs: 0, gainDb: 0, correlation: 0.98,
                                                correctionMs: 0), hostTime: clock.now)
                    clicks.append(schedule.grid.time(ofBeat: Double(beat)) / mapping.sampleRate)
                    if clicks.count > 8 { clicks.removeFirst() }
                }
                beat += 1
            }
            let hits = hitLog.recent().map { $0 / mapping.sampleRate }
            while t + dt <= now {
                var peak = Float(0.015 + 0.01 * abs(rng.nextGaussian()))
                var source = MicLevelMeter.Source.room
                for c in clicks where c <= t + dt && t - c < 0.03 {
                    peak = max(peak, Float(0.35 * exp(-max(0, t - c) / 0.01)))
                    source = .click
                }
                for h in hits where h <= t + dt && t - h < 0.3 {
                    let age = max(0, t - h)
                    if age < 0.12 { source = .hit }
                    peak = max(peak, Float(0.85 * exp(-age / 0.035)))
                }
                meter.appendBucket(peak, source: source, clickStart: clicks.contains { $0 > t && $0 <= t + dt })
                t += dt
            }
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

/// Times (session samples) of simulated hits, for the synthetic mic signal.
final class SimulatedHitLog: @unchecked Sendable {
    private let lock = NSLock()
    private var times: [Double] = []

    func add(_ t: Double) { lock.withLock { times.append(t); if times.count > 64 { times.removeFirst(times.count - 64) } } }

    /// The last 64 hit times, in session samples.
    func recent() -> [Double] { lock.withLock { times } }
}

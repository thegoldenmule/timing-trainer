import Foundation
import SessionKit
import TimingCore

/// A fake engine for previews and the simulator: pretends to calibrate, then
/// "plays" a drummer with a slight rush and some jitter in real time.
/// Replace via `EngineFactory` with SessionKit's `SimulatedSessionEngine`
/// (Stream F) or the real AudioIO engine (Wave 3).
final class PreviewSessionEngine: SessionEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var calibrated = false
    private var performer: Task<Void, Never>?
    private var feed: PreviewHitFeed?
    private var config: SessionConfig?
    private let continuation: AsyncStream<EngineEvent>.Continuation
    let events: AsyncStream<EngineEvent>

    var biasMs: Double
    var jitterMs: Double

    init(calibrated: Bool = false, biasMs: Double = -6, jitterMs: Double = 9) {
        self.calibrated = calibrated
        self.biasMs = biasMs
        self.jitterMs = jitterMs
        let pair = AsyncStream.makeStream(of: EngineEvent.self)
        events = pair.stream
        continuation = pair.continuation
    }

    func requestMicPermission() async -> Bool { true }

    var currentRoute: AudioRouteDescription {
        AudioRouteDescription(id: "preview-speaker", displayName: "Speaker", isBluetooth: false)
    }

    var isCalibrated: Bool {
        lock.lock(); defer { lock.unlock() }
        return calibrated
    }

    func calibrate(progress: @escaping @Sendable (Double) -> Void) async throws -> CalibrationResult {
        let clicks = 12
        for i in 1...clicks {
            try await Task.sleep(for: .milliseconds(450))
            progress(Double(i) / Double(clicks))
        }
        lock.withLock { calibrated = true }
        return CalibrationResult(latencyMs: 24, confidence: .high)
    }

    func start(_ config: SessionConfig) async throws -> LiveSession {
        let feed = PreviewHitFeed()
        let live = Self.makeLiveSession(config: config, feed: feed)
        let task = Self.perform(live: live, mode: config.mode, feed: feed,
                                biasMs: biasMs, jitterMs: jitterMs) { [continuation] in
            continuation.yield(.finished)
        }
        lock.withLock {
            self.feed = feed
            self.config = config
            performer = task
        }
        return live
    }

    func stop() async -> SessionOutcome {
        let (hits, config): (Int, SessionConfig?) = lock.withLock {
            performer?.cancel()
            performer = nil
            let count = feed?.hitCount ?? 0
            feed = nil
            return (count, self.config)
        }
        guard hits >= 8, let config else { return .tooShort }
        // A scored summary resembling what was "played" (same tempo, mode, bias and jitter).
        let summary = PreviewFixtures.forPreviewEngine(bpm: config.bpm, fading: config.mode == .fading,
                                                       beatsPlayed: hits, biasMs: biasMs, jitterMs: jitterMs)
        return .completed(summary)
    }

    // MARK: Helpers shared with #Previews

    /// Builds a LiveSession starting shortly from now, with a one-bar count-in.
    static func makeLiveSession(config: SessionConfig, feed: PreviewHitFeed = PreviewHitFeed()) -> LiveSession {
        let sampleRate = 48_000.0
        let countInBeats = 4 * config.countInBars
        var grid = TempoGrid(bpm: config.bpm, sampleRate: sampleRate)
        grid.originSample = Int64((Double(countInBeats) * grid.samplesPerBeat).rounded())
        let fading = config.mode == .fading
        return LiveSession(
            grid: grid,
            startHostTime: HostClock.now + UInt64(0.3 * HostClock.ticksPerSecond),
            hostTicksPerSecond: HostClock.ticksPerSecond,
            outputLatencySamples: 0,
            countInBeats: countInBeats,
            isAudible: { beat in fading ? PreviewFading.isAudible(beat: beat) : true },
            stageLabel: { beat in fading ? PreviewFading.label(beat: beat) : nil },
            feed: feed
        )
    }

    /// Pushes a fake hit near every beat, in real time. Calls `onFinished`
    /// after the last Fading stage.
    @discardableResult
    static func perform(live: LiveSession, mode: TestMode, feed: PreviewHitFeed,
                        biasMs: Double = -6, jitterMs: Double = 9,
                        onFinished: @escaping @Sendable () -> Void = {}) -> Task<Void, Never> {
        Task.detached(priority: .userInitiated) {
            let ticks = live.hostTicksPerSecond
            let secondsPerBeat = 60 / live.grid.bpm
            let originSeconds = Double(live.grid.originSample) / live.grid.sampleRate
            let lastBeat = mode == .fading ? PreviewFading.totalBars * 4 : Int.max
            var drift = 0.0
            var beat = 0
            while !Task.isCancelled && beat < lastBeat {
                // Drift a little during silent beats, like a real drummer.
                if !live.isAudible(beat) { drift += Double.random(in: -1...2.5) }
                let offset = biasMs + drift + gaussian() * jitterMs
                let hitSeconds = originSeconds + Double(beat) * secondsPerBeat + offset / 1000
                let hitHost = live.startHostTime &+ UInt64(max(0, hitSeconds) * ticks)
                let wait = HostClock.seconds(from: HostClock.now, to: hitHost, ticksPerSecond: ticks)
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                if Task.isCancelled { break }
                if Double.random(in: 0..<1) > 0.03 {   // occasional miss
                    feed.push(LiveHit(hostTime: hitHost, offsetMs: Float(offset), beatIndex: beat,
                                      band: AccuracyBand(offsetMs: offset)))
                }
                beat += 1
            }
            if !Task.isCancelled { onFinished() }
        }
    }

    private static func gaussian() -> Double {
        let u1 = Double.random(in: Double.ulpOfOne..<1)
        let u2 = Double.random(in: 0..<1)
        return (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }
}

#if canImport(AVFoundation) && os(iOS)
import AVFoundation
import AudioCore
import SessionKit
import TimingCore

/// The real `SessionEngine`: AVFoundation I/O (`AVEngineIO`), AudioCore's
/// detection and calibration, and SessionKit's `MatchingWorker` for scoring.
///
/// Threading: all audio-side state (engine, pipeline, scheduler, worker) lives
/// on `queue`, a serial queue. A `DispatchSourceTimer` on that queue polls the
/// input every ~5 ms and tops up click scheduling every ~100 ms. Public async
/// methods hop onto the queue; nothing here runs on the real-time thread.
public final class LiveAudioEngine: SessionEngine, @unchecked Sendable {
    public let events: AsyncStream<EngineEvent>
    private let continuation: AsyncStream<EngineEvent>.Continuation

    private let sessionController: AVAudioSessionController
    private let store: CalibrationStore
    private let policy = CalibrationPolicy()
    private let queue = DispatchQueue(label: "TimingTrainer.LiveAudioEngine", qos: .userInteractive)
    private let clock = MachHostClock()
    private var eventTask: Task<Void, Never>?

    // Guarded by `lock` (read from the main actor).
    private let lock = NSLock()
    private var bluetoothConnectedSince: Date?
    // Confined to `queue`.
    private var run: SessionRun?

    /// Polling and scheduling periods.
    public var pollInterval: DispatchTimeInterval = .milliseconds(5)
    public var scheduleEveryNPolls = 20
    /// Delay between `start` and session sample 0.
    public var startLeadSeconds = 0.15

    public init(sessionController: AVAudioSessionController = AVAudioSessionController(),
                store: CalibrationStore = JSONCalibrationStore(fileURL: LiveAudioEngine.defaultCalibrationURL())) {
        self.sessionController = sessionController
        self.store = store
        let pair = AsyncStream.makeStream(of: EngineEvent.self)
        events = pair.stream
        continuation = pair.continuation
        eventTask = Task { [weak self, stream = sessionController.events] in
            for await event in stream { self?.handle(event) }
        }
    }

    deinit {
        eventTask?.cancel()
        continuation.finish()
    }

    public static func defaultCalibrationURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Calibration", isDirectory: true).appendingPathComponent("calibrations.json")
    }

    // MARK: - SessionEngine

    public func requestMicPermission() async -> Bool {
        await sessionController.requestRecordPermission()
    }

    public var currentRoute: AudioRouteDescription {
        let r = route()
        return AudioRouteDescription(id: r.key.description, displayName: r.outputPort.name, isBluetooth: r.isBluetoothOutput)
    }

    /// A valid stored record for the route. Routes the mic can't hear
    /// (wired headphones, unknown) don't need a user step once the speaker has
    /// been calibrated, but still go through `calibrate()` once to store it.
    public var isCalibrated: Bool { validRecord(for: route()) != nil }

    public func calibrate(progress: @escaping @Sendable (Double) -> Void) async throws -> CalibrationResult {
        _ = await stop()
        let r = try configuredRoute()
        let record: CalibrationRecord
        switch LatencyEstimator.preferredMethod(for: r) {
        case .loopback:
            record = try await runLoopback(route: r, calibrator: LoopbackCalibrator(), method: .loopback,
                                           confidence: .high, keepTemplate: true, progress: progress)
            store.deviceDelta = LatencyEstimator.deviceDelta(loopbackResidual: record.residualSeconds, speakerRoute: r)
        case .earbudLoopback:
            // Bluetooth: the user holds an earbud to the phone's mic. If that
            // fails, fall back to reported latencies (low confidence).
            do {
                record = try await runLoopback(route: r, calibrator: .earbud, method: .earbudLoopback,
                                               confidence: .medium, keepTemplate: false, progress: progress)
            } catch {
                record = estimatedRecord(for: r)
                progress(1)
            }
        default:
            record = estimatedRecord(for: r)
            progress(1)
        }
        try store.save(record)
        return CalibrationResult(latencyMs: record.residualSeconds * 1000, confidence: Self.confidence(record.confidence))
    }

    /// Tap-along calibration for routes where the mic can't hear the output.
    /// Not used by the UI yet: it needs a "tap along" screen, and it absorbs
    /// the drummer's own bias (records are low confidence).
    public func calibrateTapAlong(progress: @escaping @Sendable (Double) -> Void) async throws -> CalibrationResult {
        _ = await stop()
        let r = try configuredRoute()
        let cal = TapAlongCalibrator()
        let io = AVEngineIO()
        try io.start(clickSounds: Self.clickSounds(sampleRate: r.sampleRate))
        defer { io.stop() }
        let sr = io.sampleRate
        let t0 = clock.now &+ MachHostClock.ticks(seconds: startLeadSeconds)
        let pipeline = makePipeline(io: io, t0: t0, route: r, detector: EnergyOnsetDetector(config: .init(), sampleRate: sr))
        let plan = cal.clickPlan(sampleRate: sr, startSample: Int64(0.5 * sr))
        io.schedule(plan.all.enumerated().map { ScheduledClick(sessionSample: $0.element, sound: .normal, beat: $0.offset) })
        try io.startTransport(atHostTime: t0)
        let onsets = try await pump(io: io, pipeline: pipeline, until: plan.all.last! + Int64(0.8 * sr), clicks: plan.scored,
                                    progress: progress)
        let est = try cal.estimate(scoredClicks: plan.scored, onsets: onsets.map(\.rawSessionSample), sampleRate: sr)
        let record = CalibrationRecord(key: r.key, residualSeconds: est.residualSeconds, method: .tapAlong, confidence: .low,
                                       spreadMs: est.spreadMs, clicksUsed: est.inliers, route: r,
                                       deviceModel: Self.deviceModel, osVersion: Self.osVersion, date: Date())
        try store.save(record)
        return CalibrationResult(latencyMs: est.residualSeconds * 1000, confidence: .low)
    }

    public func start(_ config: SessionConfig) async throws -> LiveSession {
        _ = await stop()
        let r = try configuredRoute()
        let record = validRecord(for: r) ?? estimatedRecord(for: r)
        let io = AVEngineIO()
        try io.start(clickSounds: Self.clickSounds(sampleRate: r.sampleRate))
        io.onConfigurationChange = { [weak self] in self?.sessionController.post(.engineConfigurationChanged) }
        let sr = io.sampleRate

        let pattern = PatternPresets.pattern(id: config.patternID) ?? PatternPresets.quarters
        var grid = TempoGrid(bpm: config.bpm, sampleRate: sr)
        let countInBeats = max(0, config.countInBars) * grid.timeSignature.beatsPerBar
        grid.originSample = Int64((Double(countInBeats) * grid.samplesPerBeat).rounded())
        let schedule = ClickSchedule(grid: grid, mode: config.mode.sessionMode, countInBars: config.countInBars)
        let timeline = ExpectedTimeline(pattern: pattern, clicks: schedule)

        let t0 = clock.now &+ MachHostClock.ticks(seconds: startLeadSeconds)
        let mapping = SessionTimeMapping(startHostTime: t0, ticksPerSecond: clock.ticksPerSecond, sampleRate: sr)
        let feed = HitRingBuffer()
        let worker = MatchingWorker(timeline: timeline, feed: feed, hostTime: { mapping.hostTime(forSample: $0) })

        let speaker = r.supportsLoopback
        let detector = EnergyOnsetDetector(config: .hitPath(withClickNotches: speaker), sampleRate: sr)
        let pipeline = makePipeline(io: io, t0: t0, route: r, detector: detector)
        pipeline.latencySamples = record.residualSeconds * sr
        if speaker {
            if let t = record.template { pipeline.canceller = ClickCanceller(template: t) }
            pipeline.bleedModel = record.bleed
        }

        var scheduler = ClickScheduler(grid: grid, source: ClosureClickSource { schedule.clicks(fromBeat: $0, toBeat: $1) },
                                       firstBeat: schedule.firstBeat, endBeat: schedule.endBeat, lookaheadSeconds: 1.5)
        // Everything up to the lookahead is scheduled before the player starts.
        let first = scheduler.tick(nowSample: 0, minLeadSamples: 0)
        io.schedule(first)
        pipeline.expectClicks(first)
        try io.startTransport(atHostTime: t0)

        // Fading ends once the last note's window has closed.
        var endSample: Double?
        if let end = timeline.endOrdinal, end > 0 {
            endSample = timeline.time(ofOrdinal: end - 1) + 0.5 * timeline.gap(around: end - 1).next + 0.1 * sr
        }
        let newRun = SessionRun(io: io, pipeline: pipeline, scheduler: scheduler, worker: worker, mapping: mapping,
                                route: r, latencySeconds: record.residualSeconds, endSample: endSample)
        await onQueue { self.run = newRun; self.startTimer(for: newRun) }

        // The pulse should line up with what is heard: approximate the output
        // part of the round trip as R minus the (reliable) reported input latency.
        let outputLatency = max(0, record.residualSeconds - r.reportedInputLatency) * sr
        return LiveSession(schedule: schedule, startHostTime: t0, hostTicksPerSecond: clock.ticksPerSecond,
                           outputLatencySamples: outputLatency, feed: feed)
    }

    public func stop() async -> SessionOutcome {
        await onQueue { () -> SessionOutcome in
            guard let run = self.run else { return .tooShort }
            self.run = nil
            run.timer?.cancel()
            run.timer = nil
            self.drain(run)
            run.io.stop()
            let stopSample = run.mapping.sample(forHostTime: self.clock.now)
            return run.worker.finish(stopSample: stopSample, latencyMs: run.latencySeconds * 1000,
                                     audioRoute: run.route.outputPort.name)
        }
    }

    // MARK: - Session loop (on `queue`)

    private final class SessionRun {
        let io: AVEngineIO
        let pipeline: OnsetPipeline
        var scheduler: ClickScheduler
        let worker: MatchingWorker
        let mapping: SessionTimeMapping
        let route: AudioRouteInfo
        let latencySeconds: Double
        let endSample: Double?
        var timer: DispatchSourceTimer?
        var polls = 0
        var finishedSent = false

        init(io: AVEngineIO, pipeline: OnsetPipeline, scheduler: ClickScheduler, worker: MatchingWorker,
             mapping: SessionTimeMapping, route: AudioRouteInfo, latencySeconds: Double, endSample: Double?) {
            self.io = io
            self.pipeline = pipeline
            self.scheduler = scheduler
            self.worker = worker
            self.mapping = mapping
            self.route = route
            self.latencySeconds = latencySeconds
            self.endSample = endSample
        }
    }

    private func startTimer(for run: SessionRun) {
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now() + pollInterval, repeating: pollInterval, leeway: .milliseconds(1))
        timer.setEventHandler { [weak self, weak run] in
            guard let self, let run, self.run === run else { return }
            self.tick(run)
        }
        run.timer = timer
        timer.resume()
    }

    private func tick(_ run: SessionRun) {
        run.polls += 1
        if run.polls % scheduleEveryNPolls == 0 {
            let now = run.io.currentSessionSample
            let clicks = run.scheduler.tick(nowSample: now, minLeadSamples: Int64(0.02 * run.io.sampleRate))
            if !clicks.isEmpty {
                run.io.schedule(clicks)
                run.pipeline.expectClicks(clicks)
            }
        }
        drain(run)
        if let end = run.endSample, !run.finishedSent, Double(run.io.currentSessionSample) > end {
            run.finishedSent = true
            continuation.yield(.finished)
        }
    }

    private func drain(_ run: SessionRun) {
        if let ts = run.io.outputTimestamp {
            run.pipeline.ingestOutputTimestamp(sessionSample: ts.sessionSample, hostTime: ts.hostTime)
        }
        let onsets = run.pipeline.poll()
        if !onsets.isEmpty { run.worker.ingest(onsets.map(\.detectedHit)) }
    }

    // MARK: - Calibration helpers

    private func runLoopback(route r: AudioRouteInfo, calibrator: LoopbackCalibrator, method: CalibrationMethod,
                             confidence: CalibrationConfidence, keepTemplate: Bool,
                             progress: @escaping @Sendable (Double) -> Void) async throws -> CalibrationRecord {
        let io = AVEngineIO()
        try io.start(clickSounds: Self.clickSounds(sampleRate: r.sampleRate))
        defer { io.stop() }
        let sr = io.sampleRate
        let t0 = clock.now &+ MachHostClock.ticks(seconds: startLeadSeconds)
        // Plain (un-notched) detector: calibration has to hear the click.
        let pipeline = makePipeline(io: io, t0: t0, route: r, detector: EnergyOnsetDetector(config: .init(), sampleRate: sr))
        let raw = RawRecorder(capacity: Int(12 * sr))
        pipeline.rawObserver = { block, frame in raw.append(block, frame: frame) }
        let plan = calibrator.clickPlan(sampleRate: sr, seed: UInt64.random(in: 1...UInt64.max))
        io.schedule(plan.enumerated().map { ScheduledClick(sessionSample: $0.element, sound: .normal, beat: $0.offset) })
        try io.startTransport(atHostTime: t0)
        let onsets = try await pump(io: io, pipeline: pipeline, until: plan.last! + Int64(0.6 * sr), clicks: plan,
                                    progress: progress)
        let result = try LoopbackAnalysis.analyze(raw: raw.samples, rawStartFrame: raw.startFrame ?? 0, clicks: plan,
                                                  onsets: onsets.map(\.rawSessionSample), mapper: pipeline.mapper,
                                                  calibrator: calibrator)
        return CalibrationRecord(key: r.key, residualSeconds: result.estimate.residualSeconds, method: method,
                                 confidence: confidence, spreadMs: result.estimate.spreadMs,
                                 clicksUsed: result.estimate.inliers, route: r, deviceModel: Self.deviceModel,
                                 osVersion: Self.osVersion, date: Date(),
                                 bleed: keepTemplate ? result.bleed : nil, template: keepTemplate ? result.template : nil)
    }

    /// Polls the pipeline every 20 ms until the player passes `end`, reporting
    /// progress as each click in `clicks` is played.
    private func pump(io: AVEngineIO, pipeline: OnsetPipeline, until end: Int64, clicks: [Int64],
                      progress: @escaping @Sendable (Double) -> Void) async throws -> [SessionOnset] {
        var onsets: [SessionOnset] = []
        var reported = 0
        let deadline = clock.now &+ MachHostClock.ticks(seconds: Double(end) / io.sampleRate + 3)
        while true {
            try await Task.sleep(nanoseconds: 20_000_000)
            try Task.checkCancellation()
            if let ts = io.outputTimestamp {
                pipeline.ingestOutputTimestamp(sessionSample: ts.sessionSample, hostTime: ts.hostTime)
            }
            onsets += pipeline.poll()
            let now = io.currentSessionSample
            let played = clicks.filter { $0 <= now }.count
            if played > reported {
                reported = played
                progress(Double(played) / Double(max(1, clicks.count)))
            }
            if now >= end { break }
            if clock.now > deadline { throw LiveAudioEngineError.audioStalled }
        }
        return onsets + pipeline.poll()
    }

    private func makePipeline(io: AVEngineIO, t0: UInt64, route r: AudioRouteInfo, detector: OnsetDetecting) -> OnsetPipeline {
        let shared = !r.isBluetoothOutput && abs(io.inputSampleRate - io.sampleRate) < 0.5
        let mapper = TimelineMapper(startHostTime: t0, ticksPerSecond: clock.ticksPerSecond, sampleRate: io.sampleRate,
                                    clockModel: shared ? .shared : .independent)
        return OnsetPipeline(ring: io.inputRing, mapper: mapper, detector: detector)
    }

    /// Reported latencies plus the device constant: `.transfer` (wired, once
    /// the speaker has been calibrated) or `.reportedOnly`.
    private func estimatedRecord(for r: AudioRouteInfo) -> CalibrationRecord {
        let delta = store.deviceDelta
        let method: CalibrationMethod = (delta != nil && r.outputPort.type == .headphones) ? .transfer : .reportedOnly
        return CalibrationRecord(key: r.key, residualSeconds: LatencyEstimator.reported(r, deviceDelta: delta),
                                 method: method, confidence: delta == nil || r.isBluetoothOutput ? .low : .medium,
                                 spreadMs: 0, clicksUsed: 0, route: r, deviceModel: Self.deviceModel,
                                 osVersion: Self.osVersion, date: Date())
    }

    private func validRecord(for r: AudioRouteInfo) -> CalibrationRecord? {
        guard let rec = store.load(r.key) else { return nil }
        let since = lock.withLock { bluetoothConnectedSince }
        return policy.validity(of: rec, for: r, osVersion: Self.osVersion, now: Date(),
                               bluetoothConnectedSince: since).isValid ? rec : nil
    }

    // MARK: - Route and events

    private func configuredRoute() throws -> AudioRouteInfo {
        if !sessionController.isConfigured { return try sessionController.configure(AudioSessionConfig()) }
        return sessionController.currentRoute
    }

    /// The route as the app would use it (configures the session on first use).
    private func route() -> AudioRouteInfo {
        (try? configuredRoute()) ?? sessionController.currentRoute
    }

    private func handle(_ event: AudioSessionEvent) {
        switch event {
        case .interruptionBegan:
            continuation.yield(.interrupted)
        case .interruptionEnded:
            break
        case let .routeChanged(reason, info):
            if info.isBluetoothOutput, reason == .newDeviceAvailable { lock.withLock { bluetoothConnectedSince = Date() } }
            guard reason == .newDeviceAvailable || reason == .oldDeviceUnavailable || reason == .override else { return }
            continuation.yield(.routeChanged(AudioRouteDescription(id: info.key.description, displayName: info.outputPort.name,
                                                                   isBluetooth: info.isBluetoothOutput)))
        case .mediaServicesReset:
            continuation.yield(.mediaServicesReset)
        case .engineConfigurationChanged:
            continuation.yield(.failed("The audio setup changed."))
        }
    }

    private func onQueue<T>(_ body: @escaping () -> T) async -> T {
        await withCheckedContinuation { cont in queue.async { cont.resume(returning: body()) } }
    }

    // MARK: - Static helpers

    static func clickSounds(sampleRate: Double) -> [ClickSoundID: [Float]] {
        let sr = sampleRate > 0 ? sampleRate : 48_000
        return [.normal: ClickRenderer.render(.normal, sampleRate: sr), .accent: ClickRenderer.render(.accent, sampleRate: sr)]
    }

    static func confidence(_ c: CalibrationConfidence) -> CalibrationResult.Confidence {
        switch c {
        case .high: return .high
        case .medium: return .medium
        case .low: return .low
        }
    }

    static let osVersion = ProcessInfo.processInfo.operatingSystemVersionString

    static let deviceModel: String = {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { buf in
            String(decoding: buf.prefix { $0 != 0 }, as: UTF8.self)
        }
    }()
}

public enum LiveAudioEngineError: Error {
    case audioStalled
}

/// Collects raw input during calibration (on the polling task only).
private final class RawRecorder: @unchecked Sendable {
    private(set) var samples: [Float] = []
    private(set) var startFrame: Double?
    init(capacity: Int) { samples.reserveCapacity(capacity) }
    func append(_ block: UnsafeBufferPointer<Float>, frame: Double) {
        if startFrame == nil { startFrame = frame }
        samples.append(contentsOf: block)
    }
}

/// Picks the engine for a device.
public enum LiveAudioEngineFactory {
    @MainActor
    public static func make() -> any SessionEngine { LiveAudioEngine() }
}
#endif

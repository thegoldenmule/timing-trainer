import TimingCore

/// What the app needs from an audio + timing engine. Implemented by the real
/// AVFoundation engine (AudioIO) and by `SimulatedSessionEngine`.
public protocol SessionEngine: AnyObject, Sendable {
    func requestMicPermission() async -> Bool
    var currentRoute: AudioRouteDescription { get }
    /// True when a valid calibration exists for the current route.
    var isCalibrated: Bool { get }
    /// `progress` is 0...1, called once per calibration click heard.
    func calibrate(progress: @escaping @Sendable (Double) -> Void) async throws -> CalibrationResult
    func start(_ config: SessionConfig) async throws -> LiveSession
    /// Stops audio and returns the scored session, or nil if too little was played.
    func stop() async -> SessionOutcome
    var events: AsyncStream<EngineEvent> { get }
}

public struct AudioRouteDescription: Hashable, Sendable {
    public var id: String
    public var displayName: String
    public var isBluetooth: Bool
    public init(id: String, displayName: String, isBluetooth: Bool) {
        self.id = id
        self.displayName = displayName
        self.isBluetooth = isBluetooth
    }
}

public struct CalibrationResult: Hashable, Sendable {
    public var latencyMs: Double
    public var confidence: Confidence
    public enum Confidence: String, Hashable, Sendable { case high, medium, low }
    public init(latencyMs: Double, confidence: Confidence) {
        self.latencyMs = latencyMs
        self.confidence = confidence
    }
}

public enum TestMode: String, Codable, Hashable, Sendable, CaseIterable {
    case standard, dropout

    /// The TimingCore mode this maps to (Dropout uses the default stages).
    public var sessionMode: SessionMode {
        switch self {
        case .standard: return .standard
        case .dropout: return .defaultDropout
        }
    }
}

public struct SessionConfig: Hashable, Sendable {
    public var bpm: Double
    public var mode: TestMode
    public var patternID: String
    public var countInBars: Int
    public init(bpm: Double, mode: TestMode, patternID: String = "quarters", countInBars: Int = 1) {
        self.bpm = bpm
        self.mode = mode
        self.patternID = patternID
        self.countInBars = countInBars
    }
}

/// Handed to the Live screen when a session starts.
public struct LiveSession: Sendable {
    public let grid: TempoGrid
    /// Host-clock ticks at session sample 0, and ticks per second, so the UI
    /// can compute the beat phase for the pulse each frame.
    public let startHostTime: UInt64
    public let hostTicksPerSecond: Double
    /// Output latency in session samples (pulse should line up with what is heard).
    public let outputLatencySamples: Double
    public let countInBeats: Int
    /// Which beats get an audible click (Dropout mode silences some).
    public let isAudible: @Sendable (Int) -> Bool
    /// Stage label per beat for the eyebrow, e.g. "STAGE 3 · WHOLE NOTES"; nil in Standard.
    public let stageLabel: @Sendable (Int) -> String?
    /// Single-consumer feed of scored hits for the live screen.
    public let feed: LiveHitFeed
    /// Rolling mic levels for the live waveform (nil if the engine has none).
    public var mic: MicLevelMeter?
    /// How the mic hears the app's clicks (nil if the engine can't tell).
    public var clickChecks: ClickCheckFeed?

    public init(grid: TempoGrid, startHostTime: UInt64, hostTicksPerSecond: Double, outputLatencySamples: Double,
                countInBeats: Int, isAudible: @escaping @Sendable (Int) -> Bool,
                stageLabel: @escaping @Sendable (Int) -> String?, feed: LiveHitFeed) {
        self.grid = grid
        self.startHostTime = startHostTime
        self.hostTicksPerSecond = hostTicksPerSecond
        self.outputLatencySamples = outputLatencySamples
        self.countInBeats = countInBeats
        self.isAudible = isAudible
        self.stageLabel = stageLabel
        self.feed = feed
    }

    /// Builds a live session whose audibility and stage labels come from a
    /// TimingCore `ClickSchedule` (its grid's origin is beat 0, after the count-in).
    public init(schedule: ClickSchedule, startHostTime: UInt64, hostTicksPerSecond: Double,
                outputLatencySamples: Double, feed: LiveHitFeed) {
        self.init(grid: schedule.grid, startHostTime: startHostTime, hostTicksPerSecond: hostTicksPerSecond,
                  outputLatencySamples: outputLatencySamples, countInBeats: schedule.countInBeats,
                  isAudible: { schedule.isAudible(beat: $0) },
                  stageLabel: { schedule.stageLabel(forBeat: $0) },
                  feed: feed)
    }
}

/// One scored hit for the live screen.
public struct LiveHit: Hashable, Sendable {
    public let hostTime: UInt64
    public let offsetMs: Float
    public let beatIndex: Int
    public let band: AccuracyBand
    public init(hostTime: UInt64, offsetMs: Float, beatIndex: Int, band: AccuracyBand) {
        self.hostTime = hostTime
        self.offsetMs = offsetMs
        self.beatIndex = beatIndex
        self.band = band
    }
}

/// The UI drains this once per frame. Implemented by `HitRingBuffer` (stream F).
public protocol LiveHitFeed: AnyObject, Sendable {
    /// Returns hits written since the last call (oldest first).
    func drain() -> [LiveHit]
    /// Running mean offset of matched hits so far, and count.
    var runningMeanMs: Double? { get }
    var hitCount: Int { get }
    /// Host times of the last few matched hits (up to 4), oldest first.
    var recentHitTimes: [UInt64] { get }
}

extension LiveHitFeed {
    /// True while the drummer is actually playing: four matched hits within
    /// `beats` beats. A few stray sounds don't count as playing.
    public func isPlaying(now: UInt64, beatTicks: Double, beats: Double = 8) -> Bool {
        let t = recentHitTimes
        guard t.count >= 4, let first = t.first else { return false }
        return now <= first || Double(now - first) <= beats * beatTicks
    }
}

public enum EngineEvent: Hashable, Sendable {
    case interrupted
    case routeChanged(AudioRouteDescription)
    case mediaServicesReset
    /// Dropout mode reached its end.
    case finished
    case failed(String)
}

public enum SessionOutcome: Sendable {
    case completed(SessionSummary)
    /// Fewer than the minimum matched hits (8); nothing is saved.
    case tooShort
}

/// An onset found in the input stream, positioned in input-node frames.
public struct Onset: Hashable, Sendable {
    /// Fractional input frame of the attack start.
    public var frame: Double
    /// Detection-function value (dB above the slow envelope) at the trigger.
    public var strengthDb: Double
    /// Absolute level (dBFS of the fast envelope peak) at the trigger.
    public var levelDb: Double
    public init(frame: Double, strengthDb: Double, levelDb: Double) {
        self.frame = frame
        self.strengthDb = strengthDb
        self.levelDb = levelDb
    }
}

/// Raised thresholds inside a window where the app's own click is expected.
public struct BleedGate: Hashable, Sendable {
    public var minLevelDb: Double
    public var minStrengthDb: Double
    public init(minLevelDb: Double, minStrengthDb: Double) {
        self.minLevelDb = minLevelDb
        self.minStrengthDb = minStrengthDb
    }
}

/// Finds drum-hit onsets in a mono input stream. Not real-time-thread code,
/// but written without steady-state allocation.
public protocol OnsetDetecting: AnyObject {
    /// Feeds frames starting at input frame `startFrame`. A gap in frames
    /// resets the detector's filters automatically.
    func process(_ samples: UnsafeBufferPointer<Float>, startFrame: Double, emit: (Onset) -> Void)
    /// Clears filter state and pending triggers; keeps the noise floor.
    func reset()
    /// The onset just emitted wasn't a hit: don't wait before the next one.
    func forgetLastOnset()
    /// dBFS of the fast-envelope peak in quiet hops; nil until learned.
    var noiseFloorDb: Double? { get set }
    /// Optional per-hop gate (keyed by the hop's first input frame).
    var gate: ((Double) -> BleedGate?)? { get set }
    /// Optional observer of every hop: (first input frame, strength dB, level dB).
    var hopObserver: ((Double, Double, Double) -> Void)? { get set }
}

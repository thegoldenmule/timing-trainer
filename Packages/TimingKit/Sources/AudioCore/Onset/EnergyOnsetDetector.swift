import Foundation

/// Energy onset detector (v1).
///
/// Per sample: high-pass (and optional click notches) and a 0.5 ms moving RMS
/// kept in a history ring. Per hop (64 samples at 48 kHz), with `E` the hop's
/// mean energy:
/// - strength `D = 10·log10(E / ref)`, where `ref` is the mean energy of the
///   two hops before the previous one. Comparing against the recent past means
///   D measures a sudden rise: a loud hit's decaying tail has D < 0 and can't
///   retrigger, while an attack straddling a hop boundary still sees a quiet
///   reference.
/// - level `L = 10·log10(E)` (dBFS of the hop RMS).
///
/// A hop triggers when D clears an adaptive threshold (rolling median + k·MAD
/// of D over quiet hops, clamped to [minStrengthDb, maxStrengthThresholdDb]),
/// L clears the noise floor by `levelMarginDb`, and the refractory period has
/// passed. The onset time is then refined by `SubSampleLocator` a few ms later.
public final class EnergyOnsetDetector: OnsetDetecting {
    public struct Config: Hashable, Sendable {
        public var highPassHz = 120.0
        /// Notch these frequencies out of the detection path (click partials).
        public var notchFrequencies: [Double] = []
        public var notchQ = 3.0
        public var hopSeconds = 64.0 / 48_000
        public var minStrengthDb = 5.0
        /// The adaptive strength threshold never exceeds this.
        public var maxStrengthThresholdDb = 15.0
        public var madMultiplier = 4.0
        public var thresholdWindowSeconds = 0.75
        public var levelMarginDb = 3.0
        public var refractorySeconds = 0.050
        /// The floor and the strength statistics only adapt once no onset has
        /// fired for this long, so they describe the background, not hit tails.
        public var floorGuardSeconds = 0.150
        public var locator = SubSampleLocator.Config()
        public init() {}

        /// The session (hit) path on the speaker route: notch the click.
        public static func hitPath(withClickNotches notch: Bool) -> Config {
            var c = Config()
            // Hits near the phone are 30 dB or more above the room; talking,
            // handling and other room sounds mostly stay under this.
            c.levelMarginDb = 20
            c.minStrengthDb = 10
            if notch { c.notchFrequencies = ClickRenderer.partials.map(\.frequency) }
            return c
        }
    }

    public let config: Config
    public let sampleRate: Double
    public var noiseFloorDb: Double?
    public var gate: ((Double) -> BleedGate?)?
    public var hopObserver: ((Double, Double, Double) -> Void)?

    private let hop: Int
    private let refractoryN: Int
    private let floorGuardN: Int
    private let resolveDelayN: Int
    private var chain: BiquadChain
    private var rms: MovingRMS
    private var history: SampleHistory
    private var strengthStats: RollingQuantile
    private var floorSeed: [Double] = []

    private var n = 0                 // samples processed since reset
    private var origin: Double = 0    // input frame of n == 0
    private var expectedFrame: Double?
    private var hopCount = 0
    private var hopEnergy: Double = 0
    private var pastEnergy: (Double, Double, Double) = (0, 0, 0)   // hops k-1, k-2, k-3
    private var hopsSinceReset = 0
    private var lastOnsetN = Int.min / 2
    private var pending: (hopStart: Int, strength: Double, level: Double)?

    public init(config: Config = Config(), sampleRate: Double) {
        self.config = config
        self.sampleRate = sampleRate
        hop = max(16, Int((config.hopSeconds * sampleRate).rounded()))
        refractoryN = Int(config.refractorySeconds * sampleRate)
        floorGuardN = Int(config.floorGuardSeconds * sampleRate)
        resolveDelayN = hop + Int(config.locator.peakSearchSeconds * sampleRate) + 1
        var sections = [Biquad.highPass(frequency: config.highPassHz, sampleRate: sampleRate)]
        sections += config.notchFrequencies.filter { $0 < sampleRate / 2 }
            .map { Biquad.notch(frequency: $0, q: config.notchQ, sampleRate: sampleRate) }
        chain = BiquadChain(sections)
        rms = MovingRMS(length: max(1, Int(config.locator.rmsWindowSeconds * sampleRate)))
        history = SampleHistory(capacity: 4096)
        strengthStats = RollingQuantile(capacity: max(8, Int(config.thresholdWindowSeconds * sampleRate) / hop))
        floorSeed.reserveCapacity(64)
    }

    public func reset() {
        chain.reset(); rms.reset()
        strengthStats.reset()
        n = 0; hopCount = 0; hopEnergy = 0; pastEnergy = (0, 0, 0); hopsSinceReset = 0
        lastOnsetN = Int.min / 2
        pending = nil
        expectedFrame = nil
    }

    public func forgetLastOnset() { lastOnsetN = Int.min / 2 }

    public func process(_ samples: UnsafeBufferPointer<Float>, startFrame: Double, emit: (Onset) -> Void) {
        if let e = expectedFrame, abs(e - startFrame) > 0.5 { reset() }
        if expectedFrame == nil { origin = startFrame - Double(n) }
        for x in samples {
            let y = chain.process(x)
            hopEnergy += Double(y) * Double(y)
            history.append(rms.process(y))
            n += 1
            hopCount += 1
            if hopCount == hop { endHop() }
            if let p = pending, n >= p.hopStart + resolveDelayN {
                pending = nil
                let noise = noiseFloorDb.map { pow(10, $0 / 20) } ?? 0
                let located = SubSampleLocator.locate(history: history, endIndex: n - 1, hopStart: p.hopStart, hop: hop,
                                                      noiseRMS: noise, config: config.locator, sampleRate: sampleRate)
                emit(Onset(frame: origin + located, strengthDb: p.strength, levelDb: p.level))
            }
        }
        expectedFrame = startFrame + Double(samples.count)
    }

    private func endHop() {
        let eps = 1e-12
        let hopStart = n - hop
        let e = hopEnergy / Double(hop)
        let ref = (pastEnergy.1 + pastEnergy.2) / 2
        let d = 10 * log10((e + eps) / (ref + eps))
        let l = 10 * log10(e + eps)
        let hopFrame = origin + Double(hopStart)
        hopsSinceReset += 1
        hopObserver?(hopFrame, d, l)

        if noiseFloorDb == nil {
            floorSeed.append(l)
            if floorSeed.count >= 64 {
                noiseFloorDb = RobustStats.median(floorSeed)
                floorSeed.removeAll(keepingCapacity: true)
            }
        }

        // Need three past hops for a meaningful reference.
        if let floor = noiseFloorDb, hopsSinceReset > 3, pending == nil, hopStart - lastOnsetN >= refractoryN {
            let adaptive = (strengthStats.median ?? 0) + config.madMultiplier * (strengthStats.approxMAD ?? 0)
            var dThr = max(config.minStrengthDb, min(adaptive, config.maxStrengthThresholdDb))
            var lThr = floor + config.levelMarginDb
            if let g = gate?(hopFrame) {
                dThr = max(dThr, g.minStrengthDb)
                lThr = max(lThr, g.minLevelDb)
            }
            if d > dThr && l > lThr {
                pending = (hopStart, d, l)
                lastOnsetN = hopStart
            }
        }

        let quiet = hopStart - lastOnsetN > floorGuardN
        if quiet && hopsSinceReset > 3 { strengthStats.push(d) }
        if let floor = noiseFloorDb, quiet {
            let a = l < floor ? 0.05 : 0.002
            noiseFloorDb = floor + a * (l - floor)
        }

        pastEnergy = (e, pastEnergy.0, pastEnergy.1)
        hopEnergy = 0
        hopCount = 0
    }
}

/// Fixed-size ring of recent moving-RMS values, indexed by absolute sample count.
public struct SampleHistory: Sendable {
    private var buffer: [Float]
    private let mask: Int
    public private(set) var count = 0
    public init(capacity: Int) {
        var c = 1
        while c < capacity { c <<= 1 }
        buffer = Array(repeating: 0, count: c)
        mask = c - 1
    }
    @inline(__always) mutating func append(_ v: Float) { buffer[count & mask] = v; count += 1 }
    /// Value at absolute index i (must be within the last `capacity` samples).
    @inline(__always) public subscript(i: Int) -> Float { buffer[i & mask] }
    public var capacity: Int { buffer.count }
}

/// Refines a trigger to a fractional attack-start sample.
///
/// Finds the moving-RMS peak `P` near the trigger, sets
/// `thr = min(max(fraction·P, noiseMultiplier·noiseRMS), maxFraction·P)`,
/// walks back from the peak until the envelope has stayed below `thr` for
/// `quietSeconds` (so short dips inside a noisy burst don't stop it early),
/// and linearly interpolates the first crossing after that quiet stretch. The fixed delay of this definition
/// cancels through calibration, which uses the same detector.
public enum SubSampleLocator {
    public struct Config: Hashable, Sendable {
        public var rmsWindowSeconds = 0.0005
        public var thresholdFraction = 0.25
        public var maxThresholdFraction = 0.5
        public var noiseMultiplier = 3.0
        public var peakSearchSeconds = 0.003
        public var maxWalkBackSeconds = 0.004
        public var quietSeconds = 0.0003
        public init() {}
    }

    /// Returns the onset as a fractional sample index (same index space as `history`).
    public static func locate(history: SampleHistory, endIndex: Int, hopStart: Int, hop: Int, noiseRMS: Double,
                              config: Config, sampleRate: Double) -> Double {
        let lo = max(hopStart - hop, endIndex - history.capacity + 1, 0)
        let hi = min(hopStart + hop + Int(config.peakSearchSeconds * sampleRate), endIndex)
        guard hi > lo else { return Double(hopStart) }
        var ip = lo
        var peak: Float = history[lo]
        for i in lo...hi where history[i] > peak { peak = history[i]; ip = i }
        let p = Double(peak)
        let thr = Float(min(max(config.thresholdFraction * p, config.noiseMultiplier * noiseRMS), config.maxThresholdFraction * p))
        // The attack can't start more than a hop before the hop that triggered;
        // never walk back past that into an earlier sound's tail.
        let limit = max(ip - Int(config.maxWalkBackSeconds * sampleRate), hopStart - hop, endIndex - history.capacity + 1, 1)
        let quietN = max(1, Int(config.quietSeconds * sampleRate))
        var j = ip        // earliest above-threshold index seen so far
        var k = ip, run = 0
        while k > limit {
            k -= 1
            if history[k] < thr {
                run += 1
                if run >= quietN { break }
            } else {
                run = 0
                j = k
            }
        }
        let below = history[j - 1], above = history[j]
        guard above > below, below < thr else { return Double(j) }
        let frac = Double((thr - below) / (above - below))
        return Double(j - 1) + min(max(frac, 0), 1)
    }
}

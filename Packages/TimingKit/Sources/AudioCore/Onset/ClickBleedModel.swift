import Foundation

/// Raises detection thresholds where the app's own click arrives at the mic
/// (speaker route), so bleed through the notches isn't scored as a hit while
/// louder real hits in the same window still are.
public struct ClickBleedModel: Hashable, Sendable, Codable {
    /// Peak level / strength the click is assumed to leave in a session
    /// (from calibration; see `LoopbackAnalysis` for how it's made conservative).
    public var bleedLevelDb: Double
    public var bleedStrengthDb: Double
    public var levelMarginDb = 6.0
    public var strengthMarginDb = 3.0
    public var windowPreSeconds = 0.002
    public var windowPostSeconds = 0.040

    public init(bleedLevelDb: Double, bleedStrengthDb: Double) {
        self.bleedLevelDb = bleedLevelDb
        self.bleedStrengthDb = bleedStrengthDb
    }

    public var gate: BleedGate {
        BleedGate(minLevelDb: bleedLevelDb + levelMarginDb, minStrengthDb: bleedStrengthDb + strengthMarginDb)
    }

    /// Collects hop statistics during calibration and summarises the bleed.
    public struct Measurer: Sendable {
        public let arrivals: [Double]   // session samples where clicks reach the mic
        public let sampleRate: Double
        public var windowPreSeconds = 0.002
        public var windowPostSeconds = 0.040
        private var maxLevel: [Double]
        private var maxStrength: [Double]

        public init(arrivals: [Double], sampleRate: Double) {
            self.arrivals = arrivals.sorted()
            self.sampleRate = sampleRate
            maxLevel = Array(repeating: -.infinity, count: arrivals.count)
            maxStrength = Array(repeating: -.infinity, count: arrivals.count)
        }

        /// Feed every hop (session sample of the hop start, strength, level).
        public mutating func observe(sessionSample s: Double, strengthDb: Double, levelDb: Double) {
            guard let k = ClickWindows.index(containing: s, in: arrivals, pre: windowPreSeconds * sampleRate, post: windowPostSeconds * sampleRate) else { return }
            maxLevel[k] = max(maxLevel[k], levelDb)
            maxStrength[k] = max(maxStrength[k], strengthDb)
        }

        /// The loudest bleed seen in any window (conservative).
        public func model() -> ClickBleedModel? {
            let l = maxLevel.filter(\.isFinite), d = maxStrength.filter(\.isFinite)
            guard let ml = l.max(), let md = d.max() else { return nil }
            return ClickBleedModel(bleedLevelDb: ml, bleedStrengthDb: md)
        }
    }
}

/// Sorted list of click arrival times with window lookup.
public enum ClickWindows {
    public static func index(containing s: Double, in sortedArrivals: [Double], pre: Double, post: Double) -> Int? {
        // first arrival with arrival + post >= s
        var lo = 0, hi = sortedArrivals.count
        while lo < hi { let m = (lo + hi) / 2; if sortedArrivals[m] + post < s { lo = m + 1 } else { hi = m } }
        guard lo < sortedArrivals.count, s >= sortedArrivals[lo] - pre else { return nil }
        return lo
    }
}

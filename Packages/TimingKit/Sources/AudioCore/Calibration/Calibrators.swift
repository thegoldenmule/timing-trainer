import Foundation

public enum CalibrationError: Error, Hashable, Sendable {
    /// Fewer than the required clicks were heard.
    case tooFewClicks(heard: Int, needed: Int)
    /// Clicks were heard but their timing spread was too large.
    case tooNoisy(spreadMs: Double)
}

public struct CalibrationEstimate: Hashable, Sendable {
    public var residualSeconds: Double
    public var spreadMs: Double
    public var inliers: Int
    public var rejected: Int
}

/// Measures round-trip latency by playing clicks and finding them in the mic
/// input. Pure: give it the scheduled click times and the detected onsets
/// (both session samples, no latency correction).
public struct LoopbackCalibrator: Sendable {
    public var clickCount = 12
    public var minGapSeconds = 0.35
    public var maxGapSeconds = 0.65
    public var leadInSeconds = 0.5
    public var maxLagSeconds = 0.4
    public var coarseStepSeconds = 0.0005
    public var coarseToleranceSeconds = 0.002
    public var fineWindowBeforeSeconds = 0.005
    public var fineWindowAfterSeconds = 0.015
    public var minInliers = 8
    public var maxSpreadMs = 1.0
    public init() {}

    /// Settings for a Bluetooth route (earbud held to the mic).
    public static var earbud: LoopbackCalibrator {
        var c = LoopbackCalibrator()
        c.maxLagSeconds = 0.6
        c.maxSpreadMs = 3.0
        return c
    }

    /// Irregularly spaced click times (session samples), after a quiet lead-in.
    public func clickPlan(sampleRate: Double, seed: UInt64) -> [Int64] {
        var rng = SplitMix64(seed: seed)
        var t = leadInSeconds
        var out: [Int64] = []
        for _ in 0..<clickCount {
            out.append(Int64((t * sampleRate).rounded()))
            t += minGapSeconds + (maxGapSeconds - minGapSeconds) * rng.nextUnit()
        }
        return out
    }

    public func estimate(clicks: [Int64], onsets: [Double], sampleRate: Double) throws -> CalibrationEstimate {
        let sortedOnsets = onsets.sorted()
        // Coarse lag: the lag at which most clicks have an onset nearby.
        // (Equivalent to cross-correlating the click impulse train with the
        // onset train; irregular spacing makes the peak unique.)
        let tol = coarseToleranceSeconds * sampleRate
        var bestLag = 0.0, bestCount = -1, bestErr = Double.infinity
        var lag = 0.0
        while lag <= maxLagSeconds * sampleRate {
            var count = 0, err = 0.0
            for c in clicks {
                if let d = Self.nearestDistance(to: Double(c) + lag, in: sortedOnsets), d <= tol { count += 1; err += d }
            }
            if count > bestCount || (count == bestCount && err < bestErr) { bestCount = count; bestErr = err; bestLag = lag }
            lag += coarseStepSeconds * sampleRate
        }
        // Fine: first onset in a window around each expected arrival.
        var residuals: [Double] = []
        for c in clicks {
            let lo = Double(c) + bestLag - fineWindowBeforeSeconds * sampleRate
            let hi = Double(c) + bestLag + fineWindowAfterSeconds * sampleRate
            if let o = sortedOnsets.first(where: { $0 >= lo && $0 <= hi }) { residuals.append(o - Double(c)) }
        }
        guard residuals.count >= minInliers else { throw CalibrationError.tooFewClicks(heard: residuals.count, needed: minInliers) }
        let m = RobustStats.median(residuals)!
        let sigma = RobustStats.robustSigma(residuals)!
        let limit = max(3 * sigma, 0.0005 * sampleRate)
        let inliers = residuals.filter { abs($0 - m) <= limit }
        guard inliers.count >= minInliers else { throw CalibrationError.tooFewClicks(heard: inliers.count, needed: minInliers) }
        let spreadMs = (RobustStats.robustSigma(inliers) ?? 0) / sampleRate * 1000
        guard spreadMs <= maxSpreadMs else { throw CalibrationError.tooNoisy(spreadMs: spreadMs) }
        let r = RobustStats.mean(inliers)! / sampleRate
        return CalibrationEstimate(residualSeconds: r, spreadMs: spreadMs, inliers: inliers.count, rejected: residuals.count - inliers.count)
    }

    static func nearestDistance(to x: Double, in sorted: [Double]) -> Double? {
        guard !sorted.isEmpty else { return nil }
        var lo = 0, hi = sorted.count
        while lo < hi { let m = (lo + hi) / 2; if sorted[m] < x { lo = m + 1 } else { hi = m } }
        var best = Double.infinity
        if lo < sorted.count { best = abs(sorted[lo] - x) }
        if lo > 0 { best = min(best, abs(sorted[lo - 1] - x)) }
        return best
    }
}

/// Fallback when the mic can't hear the output: the user taps along.
/// Caveat: this absorbs the drummer's own mean asynchrony (people tap early),
/// so records from it are low confidence.
public struct TapAlongCalibrator: Sendable {
    public var bpm = 90.0
    public var countInBeats = 4
    public var taps = 16
    public var minInliers = 10
    public var maxSpreadMs = 15.0
    public var maxLagSeconds = 0.4
    public init() {}

    /// Click times (session samples) for count-in + taps, starting at `startSample`.
    public func clickPlan(sampleRate: Double, startSample: Int64) -> (all: [Int64], scored: [Int64]) {
        let spb = sampleRate * 60 / bpm
        let all = (0..<(countInBeats + taps)).map { startSample + Int64((Double($0) * spb).rounded()) }
        return (all, Array(all.suffix(taps)))
    }

    public func estimate(scoredClicks: [Int64], onsets: [Double], sampleRate: Double) throws -> CalibrationEstimate {
        let sorted = onsets.sorted()
        let spb = sampleRate * 60 / bpm
        var residuals: [Double] = []
        for c in scoredClicks {
            // Taps arrive after the click by roughly the latency; take the nearest
            // onset within (−0.5 beat, maxLag] of the click.
            let lo = Double(c) - 0.5 * spb, hi = Double(c) + min(maxLagSeconds * sampleRate, 0.5 * spb + maxLagSeconds * sampleRate)
            let cands = sorted.filter { $0 >= lo && $0 <= hi }
            if let o = cands.min(by: { abs($0 - Double(c)) < abs($1 - Double(c)) }) { residuals.append(o - Double(c)) }
        }
        guard residuals.count >= minInliers else { throw CalibrationError.tooFewClicks(heard: residuals.count, needed: minInliers) }
        let m = RobustStats.median(residuals)!
        let sigma = RobustStats.robustSigma(residuals)!
        let inliers = residuals.filter { abs($0 - m) <= max(3 * sigma, 0.002 * sampleRate) }
        guard inliers.count >= minInliers else { throw CalibrationError.tooFewClicks(heard: inliers.count, needed: minInliers) }
        let spreadMs = (RobustStats.robustSigma(inliers) ?? 0) / sampleRate * 1000
        guard spreadMs <= maxSpreadMs else { throw CalibrationError.tooNoisy(spreadMs: spreadMs) }
        return CalibrationEstimate(residualSeconds: RobustStats.median(inliers)! / sampleRate, spreadMs: spreadMs,
                                   inliers: inliers.count, rejected: residuals.count - inliers.count)
    }
}

/// Estimates for routes that can't be measured by loopback.
public enum LatencyEstimator {
    /// δ = R_loopback(speaker) − (reportedOut + reportedIn) on the speaker route.
    public static func deviceDelta(loopbackResidual r: Double, speakerRoute: AudioRouteInfo) -> Double {
        r - (speakerRoute.reportedOutputLatency + speakerRoute.reportedInputLatency)
    }

    /// Wired headphones with the built-in mic: swap the output latency.
    public static func transfer(speakerResidual r: Double, speakerOutputLatency: Double, newOutputLatency: Double) -> Double {
        r - speakerOutputLatency + newOutputLatency
    }

    /// Last resort: reported latencies plus the device constant (0 if unknown).
    public static func reported(_ route: AudioRouteInfo, deviceDelta: Double?) -> Double {
        route.reportedOutputLatency + route.reportedInputLatency + (deviceDelta ?? 0)
    }

    /// Picks the method for a route (see the plan's table).
    public static func preferredMethod(for route: AudioRouteInfo) -> CalibrationMethod {
        if route.supportsLoopback { return .loopback }
        if route.isBluetoothOutput { return .earbudLoopback }
        if route.outputPort.type == .headphones && route.inputPort.type == .builtInMic { return .transfer }
        return .reportedOnly
    }
}

/// Small deterministic RNG (SplitMix64) used for click plans and simulation.
public struct SplitMix64: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// Uniform in [0, 1).
    public mutating func nextUnit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    /// Standard normal (Box–Muller).
    public mutating func nextGaussian() -> Double {
        let u1 = max(nextUnit(), 1e-12), u2 = nextUnit()
        return (-2 * log(u1)).squareRoot() * cos(2 * Double.pi * u2)
    }
}

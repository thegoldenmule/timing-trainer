import Foundation
import TimingCore

/// Finds, removes and lines up the app's own click during a session.
///
/// Calibration alone isn't enough: a volume change afterwards makes the click
/// louder than the calibrated template, and then the app hears itself as the
/// drummer. So this keeps learning. The window around each expected click is
/// compared with the last few; when at least three agree (`minAgreement`),
/// their per-sample median becomes the click. Drum hits never repeat closely
/// enough to agree, so they aren't learned. The count-in is enough to learn from.
///
/// For each click it then
/// - subtracts the learned click, so a hit on the beat remains,
/// - keeps a gate over whatever is left, so leftovers aren't scored,
/// - updates `offsetSamples`: how far from the calibrated time the click is
///   really heard. Subtracting it from every onset puts the click at exactly
///   0 ms, and the drummer's hits move with it.
///
/// Runs on the consumer thread (not real-time) and delays audio by `delaySamples`.
public final class ClickTracker {
    /// Arrival may differ from calibration by up to this much.
    public static let searchSeconds = 0.010
    public static let templatePreSeconds = 0.003

    public let calibrated: ClickTemplate
    public let delaySamples: Int
    public var minAgreement = 0.9
    /// Correlation at which a click counts as heard.
    public var minMatch = 0.9
    public var onCheck: ((ClickCheck) -> Void)?
    /// Input frame and length of each click found, for the waveform.
    public var onClickHeard: ((_ frame: Double, _ frames: Int) -> Void)?

    /// Click arrival relative to calibration, in samples.
    public private(set) var offsetSamples = 0.0
    /// The current click shape is known to match what the mic hears.
    public private(set) var isLocked = false

    private struct Segment { var raw: [Float]; var band: [Float]; var energy: Double }
    private let fs: Double
    private let margin: Int
    private let windowCount: Int
    private let calibratedBand: [Float]
    private let calibratedEnergy: Double

    // Current click, over the whole window, scaled to the normal click sound.
    private var wave: [Float]
    private var waveBand: [Float]
    private var waveLevelDb = -200.0
    private var residualDb = -200.0
    private var active: Range<Int>
    private var runningGain = 1.0
    private var clicksSeen = 0
    private var hasLearned = false

    private var recent: [Segment] = []
    private var pending: [(click: ScheduledClick, gain: Double)] = []
    private var gates: [(from: Double, to: Double, minLevelDb: Double)] = []
    private var buffer: [Float] = []
    private var bufferStart: Double?

    public init(calibrated t: ClickTemplate) {
        calibrated = t
        fs = t.sampleRate
        margin = Int(Self.searchSeconds * fs)
        windowCount = t.samples.count + 2 * margin
        delaySamples = windowCount + 64
        calibratedBand = Self.bandFilter(t.samples, fs)
        calibratedEnergy = Self.dot(calibratedBand, calibratedBand, 0..<calibratedBand.count)
        let zeros = [Float](repeating: 0, count: margin)
        wave = zeros + t.samples + zeros
        waveBand = Self.bandFilter(wave, fs)
        active = 0..<0
        active = activeRange(onset: Double(margin) + Self.templatePreSeconds * fs)
        waveLevelDb = hitLevel(wave)
    }

    public func expect(_ clicks: [ScheduledClick]) {
        for c in clicks { pending.append((c, Double(ClickRenderer.gain(for: c.sound) / calibrated.referenceGain))) }
        pending.sort { $0.click.sessionSample < $1.click.sessionSample }
    }

    /// Discards buffered audio (after a discontinuity); keeps what was learned.
    public func reset() { buffer.removeAll(keepingCapacity: true); bufferStart = nil }

    /// Raised thresholds where part of a click may be left.
    public func gate(atFrame f: Double) -> BleedGate? {
        gates.last { f >= $0.from && f <= $0.to }.map { BleedGate(minLevelDb: $0.minLevelDb, minStrengthDb: 0) }
    }

    public func process(_ input: UnsafeBufferPointer<Float>, startFrame: Double, mapper: TimelineMapper, noiseFloorDb: Double?,
                        output: (UnsafeBufferPointer<Float>, Double) -> Void) {
        if let bs = bufferStart, abs(bs + Double(buffer.count) - startFrame) > 0.5 { reset() }
        if bufferStart == nil { bufferStart = startFrame }
        buffer.append(contentsOf: input)
        let bs = bufferStart!
        while let p = pending.first {
            let at = mapper.inputFrame(forSessionSample: Double(p.click.sessionSample) + calibrated.startOffsetSamples) - Double(margin) - bs
            if at + Double(windowCount) + 20 > Double(buffer.count) { break }
            pending.removeFirst()
            guard at >= 20 else { continue }   // audio lost
            var check = handle(at: at, soundGain: p.gain, bufferStart: bs)
            check.beat = p.click.beat
            check.noiseFloorDb = noiseFloorDb.map { Float($0) }
            onCheck?(check)
        }
        let emit = buffer.count - delaySamples
        if emit > 0 {
            buffer.withUnsafeBufferPointer { output(UnsafeBufferPointer(rebasing: $0[0..<emit]), bs) }
            buffer.removeFirst(emit)
            bufferStart = bs + Double(emit)
        }
    }

    // MARK: - One click

    private func handle(at p: Double, soundGain g: Double, bufferStart bs: Double) -> ClickCheck {
        let raw = FractionalDelay.read(buffer, at: p, count: windowCount).map { $0 / Float(g) }
        let band = Self.bandFilter(raw, fs)
        let seg = Segment(raw: raw, band: band, energy: Self.dot(band, band, 0..<band.count))
        recent.append(seg)
        if recent.count > 5 { recent.removeFirst() }
        clicksSeen += 1
        learn(from: seg)

        let fit = self.fit(band)
        let energy = Self.dot(band, band, active)
        let expected = Self.dot(waveBand, waveBand, active) * runningGain * runningGain
        if fit.match >= minMatch { isLocked = true }

        guard isLocked else {
            // Not learned yet. If it sounds like the click, don't let it score.
            let clickLike = searchMatch(band) >= 0.5
            // The first few are the count-in, which isn't scored: gate those anyway.
            if clickLike || clicksSeen <= 4 {
                addGate(bs + p, minLevelDb: hitLevel(raw) + 20 * log10(g) + 3, slack: Double(margin))
            }
            if clickLike {
                onClickHeard?(bs + p + Double(active.lowerBound), active.count)
            }
            return ClickCheck(beat: 0, result: clickLike || energy > 2 * expected ? .masked : .missing, correlation: Float(max(0, fit.match)))
        }

        let heard = fit.match >= minMatch
        if !heard && energy < 0.25 * expected {
            return ClickCheck(beat: 0, result: .missing, correlation: Float(max(0, fit.match)))
        }
        // Covered by a hit: the fit can't be trusted, so remove the click as last heard.
        if heard { runningGain = fit.gain }
        let lag = heard ? fit.lag : 0
        subtract(at: p + lag, gain: runningGain * g)
        let levelDb = 20 * log10(max(runningGain * g, 1e-6))
        addGate(bs + p, minLevelDb: leftoverDb(match: fit.match, heard: heard) + levelDb)
        onClickHeard?(bs + p + Double(active.lowerBound), active.count)
        guard heard else { return ClickCheck(beat: 0, result: .masked, correlation: Float(max(0, fit.match))) }
        let waveEnergy = Self.dot(waveBand, waveBand, active)
        return ClickCheck(beat: 0, result: .heard, offsetMs: Float(lag / fs * 1000),
                          gainDb: Float(10 * log10(max(waveEnergy * fit.gain * fit.gain / calibratedEnergy, 1e-12))),
                          correlation: Float(fit.match), correctionMs: Float(offsetSamples / fs * 1000))
    }

    /// Replaces the click with the median of the recent windows that agree with the newest.
    private func learn(from newest: Segment) {
        let group = recent.filter { s in
            let norm = (s.energy * newest.energy).squareRoot()
            return norm > 0 && Self.dot(s.band, newest.band, 0..<windowCount) / norm >= minAgreement
        }
        guard group.count >= 3 else { return }
        var next = [Float](repeating: 0, count: windowCount)
        var column = [Float](repeating: 0, count: group.count)
        for i in 0..<windowCount {
            for (k, s) in group.enumerated() { column[k] = s.raw[i] }
            column.sort()
            let m = column.count / 2
            next[i] = column.count % 2 == 1 ? column[m] : (column[m - 1] + column[m]) / 2
        }
        let nextBand = Self.bandFilter(next, fs)
        // It has to be our click, not some other sound repeating with the beat.
        guard searchMatch(nextBand) >= 0.5, let onset = onset(of: next) else { return }
        let level = hitLevel(next)
        let residuals = group.map { s in hitLevel(zip(s.raw, next).map { $0 - $1 }) }
        let residual = RobustStats.median(residuals) ?? -200
        // Loud clicks can agree even with hits on top. Such a group fits its own
        // median badly, so while the current click still matches, only take a cleaner one.
        if hasLearned, fit(newest.band).match >= minMatch, residual - level >= residualDb - waveLevelDb { return }
        let ramp = 48
        for i in 0..<ramp {
            next[i] *= Float(i) / Float(ramp)
            next[windowCount - 1 - i] *= Float(i) / Float(ramp)
        }
        wave = next
        waveBand = Self.bandFilter(next, fs)
        active = activeRange(onset: onset)
        waveLevelDb = level
        residualDb = residual
        hasLearned = true
        runningGain = 1
        offsetSamples = onset - Double(margin) - Self.templatePreSeconds * fs
        isLocked = true
    }

    /// Least-squares gain and sub-sample lag of the click in `x`, with the resulting similarity.
    private func fit(_ x: [Float]) -> (gain: Double, lag: Double, match: Double) {
        var pp = 0.0, pd = 0.0, dd = 0.0, xp = 0.0, xd = 0.0, xx = 0.0
        for k in active {
            let p = Double(waveBand[k]), d = Double(waveBand[k + 1] - waveBand[k - 1]) / 2, v = Double(x[k])
            pp += p * p; pd += p * d; dd += d * d; xp += v * p; xd += v * d; xx += v * v
        }
        let det = pp * dd - pd * pd
        guard det > 0, xx > 0 else { return (0, 0, 0) }
        let a = (xp * dd - xd * pd) / det, b = (pp * xd - pd * xp) / det
        guard a > 0 else { return (0, 0, 0) }
        let lag = min(max(-b / a, -2), 2)
        return (a, lag, ((a * xp + b * xd) / xx).squareRoot())
    }

    /// Best similarity to the calibrated click at any lag in the window. The
    /// calibrated one may be noisy (quiet volume), so this is only a sanity check.
    private func searchMatch(_ x: [Float]) -> Double {
        let n = min(calibratedBand.count, Int(0.018 * fs))
        let refEnergy = Self.dot(calibratedBand, calibratedBand, 0..<n)
        var best = 0.0
        x.withUnsafeBufferPointer { x in
            calibratedBand.withUnsafeBufferPointer { r in
                var energy = 0.0
                for k in 0..<n { energy += Double(x[k]) * Double(x[k]) }
                for lag in 0...(2 * margin) {
                    if lag > 0 {
                        let o = Double(x[lag - 1]), i = Double(x[lag + n - 1])
                        energy = max(0, energy - o * o + i * i)
                    }
                    var d: Float = 0
                    for k in 0..<n { d += x[lag + k] * r[k] }
                    let norm = (energy * refEnergy).squareRoot()
                    if norm > 0 { best = max(best, Double(d) / norm) }
                }
            }
        }
        return best
    }

    /// Where the detector used for calibration puts the attack of `x`, so that
    /// `offsetSamples` and the calibrated latency use the same definition.
    private func onset(of x: [Float]) -> Double? {
        var levels: [Double] = []
        let probe = EnergyOnsetDetector(config: .init(), sampleRate: fs)
        probe.hopObserver = { _, _, l in levels.append(l) }
        x.withUnsafeBufferPointer { probe.process($0, startFrame: 0) { _ in } }
        let floor = RobustStats.median(Array(levels[2..<8])) ?? -100
        guard let peak = levels.dropFirst(4).max(), peak > floor + 10 else { return nil }
        var config = EnergyOnsetDetector.Config()
        config.levelMarginDb = max(3, peak - floor - 15)
        let detector = EnergyOnsetDetector(config: config, sampleRate: fs)
        detector.noiseFloorDb = floor
        var found: Double?
        (x + [Float](repeating: 0, count: 512)).withUnsafeBufferPointer {
            detector.process($0, startFrame: 0) { if found == nil { found = $0.frame } }
        }
        return found
    }

    private func activeRange(onset: Double) -> Range<Int> {
        let lo = max(1, Int(onset - 0.001 * fs))
        return lo..<min(windowCount - 1, lo + Int(0.019 * fs))
    }

    /// Peak level the hit detector would see in `x` (after filter run-in).
    private func hitLevel(_ x: [Float]) -> Double {
        let d = EnergyOnsetDetector(config: .hitPath(withClickNotches: true), sampleRate: fs)
        var peak = -200.0
        let skip = 0.005 * fs
        d.hopObserver = { frame, _, l in if frame >= skip { peak = max(peak, l) } }
        x.withUnsafeBufferPointer { d.process($0, startFrame: 0) { _ in } }
        return peak
    }

    /// How loud a leftover of the click can be. A learned click has a measured
    /// residual; the calibrated one is judged by how well it matched.
    private func leftoverDb(match: Double, heard: Bool) -> Double {
        if hasLearned { return max(waveLevelDb - 20, residualDb + 6) }
        guard heard else { return waveLevelDb - 6 }
        return waveLevelDb + max(-20, 10 * log10(max(1e-6, 1 - match * match)) + 9)
    }

    private func addGate(_ windowStart: Double, minLevelDb: Double, slack: Double = 0) {
        let arrival = windowStart + Double(active.lowerBound)
        gates.append((arrival - 0.003 * fs - slack, arrival + 0.045 * fs + slack, minLevelDb))
        if gates.count > 8 { gates.removeFirst() }
    }

    private func subtract(at p: Double, gain: Double) {
        let placed = TestSignals.fractionallyPlaced(wave, at: p)
        for (k, v) in placed.samples.enumerated() {
            let n = placed.start + k
            if n >= 0 && n < buffer.count { buffer[n] -= Float(gain) * v }
        }
    }

    private static func dot(_ a: [Float], _ b: [Float], _ r: Range<Int>) -> Double {
        var s = 0.0
        for k in r { s += Double(a[k]) * Double(b[k]) }
        return s
    }

    private static func bandFilter(_ x: [Float], _ fs: Double) -> [Float] {
        var bands = ClickRenderer.partials.filter { $0.frequency < fs / 2 }
            .map { Biquad.bandPass(frequency: $0.frequency, q: 4, sampleRate: fs) }
        return x.map { v in bands.indices.reduce(Float(0)) { acc, i in acc + bands[i].process(v) } }
    }
}

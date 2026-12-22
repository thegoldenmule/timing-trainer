import Foundation
import TimingCore

/// Finds, removes and lines up the app's own click during a session.
///
/// Calibration alone isn't enough: a volume change afterwards makes the click
/// louder than the calibrated template, and then the app hears itself as the
/// drummer. So this keeps learning. The window around each expected click is
/// compared with the last few; when at least three agree (`minAgreement`),
/// their per-sample median becomes the click. The count-in is enough to learn
/// from. The click sounds different as soon as the phone or the player moves,
/// so it is re-learned whenever the recent clicks predict each other better
/// than the current one does. Hits differ every time, so a version with hits
/// in it predicts worse and isn't taken.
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
    /// Removal always gets the click at least this far down once it matches.
    static let maxLeftoverDb = -12.0
    static let exactSeconds = 0.0006
    static let deadOnSeconds = 0.0001
    static let aloneSeconds = 0.0012
    static let repeatWindowSeconds = 0.0025
    static let repeatSpreadSeconds = 0.00025

    /// One click window: as heard, around the click's partials, and without low rumble.
    private struct Segment { var raw: [Float]; var band: [Float]; var wide: [Float]; var energy: Double }
    private let fs: Double
    private let margin: Int
    private let windowCount: Int
    private let calibratedBand: [Float]
    private let calibratedEnergy: Double

    // Current click, over the whole window, scaled to the normal click sound.
    private var wave: [Float]
    private var waveBand: [Float]
    private var waveLevelDb = -200.0
    private var waveWide: [Float]
    /// What recent clicks left behind after removal, relative to the click (dB).
    private var leftovers: [Double] = []
    private var active: Range<Int>
    private var runningGain = 1.0
    private var clicksSeen = 0
    private var hasLearned = false

    private var recent: [Segment] = []
    private var pending: [(click: ScheduledClick, gain: Double)] = []
    private var gates: [(from: Double, to: Double, minLevelDb: Double)] = []
    private var arrivals: [(index: Int, frame: Double, levelDb: Double)] = []
    /// Quiet onsets right by a recent click, and the last click with any other onset near.
    private var closeOnsets: [(index: Int, late: Double)] = []
    private var relearned = false
    private var lastOtherOnset = Int.min / 2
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
        waveWide = Self.highPass(wave, fs)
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
        gates.filter { f >= $0.from && f <= $0.to }.map(\.minLevelDb).max().map { BleedGate(minLevelDb: $0, minStrengthDb: 0) }
    }

    var lastArrival: (frame: Double, levelDb: Double)? { arrivals.last.map { ($0.frame, $0.levelDb) } }

    /// Second check on an onset the detector found: is it our click after all?
    ///
    /// When removal fails, what is left starts within a fraction of a
    /// millisecond of the click and is quieter than it. People can do that
    /// once, but not repeatedly, and not without ever landing anywhere else.
    public func isOwnClick(onsetFrame f: Double, levelDb: Double) -> Bool {
        guard let c = arrivals.min(by: { abs($0.frame - f) < abs($1.frame - f) }) else { return false }
        let late = f - c.frame
        guard abs(late) < Self.repeatWindowSeconds * fs, levelDb < c.levelDb else {
            lastOtherOnset = c.index
            return false
        }
        // Dead on, or the same quarter of a millisecond, again and again is a machine.
        closeOnsets.removeAll { $0.index < c.index - 8 }
        let same = closeOnsets.filter { abs($0.late - late) < Self.repeatSpreadSeconds * fs }.count
        let exact = abs(late) < Self.exactSeconds * fs ? closeOnsets.filter { abs($0.late) < Self.exactSeconds * fs }.count : 0
        // Leftovers are often within a few samples of the click. Nobody does that twice in a few beats.
        let dead = Self.deadOnSeconds * fs
        let deadOn = abs(late) < dead && closeOnsets.contains { abs($0.late) < dead }
        closeOnsets.append((c.index, late))
        return deadOn || same >= 3 || exact >= 3 || (abs(late) < Self.aloneSeconds * fs && c.index - lastOtherOnset > 4)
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
            if relearned { check.relearned = true; relearned = false }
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
        let seg = Segment(raw: raw, band: band, wide: Self.highPass(raw, fs), energy: Self.dot(band, band, 0..<band.count))
        recent.append(seg)
        if recent.count > 6 { recent.removeFirst() }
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
        arrivals.append((clicksSeen, bs + p + Double(margin) + Self.templatePreSeconds * fs + offsetSamples, waveLevelDb + levelDb))
        if arrivals.count > 4 { arrivals.removeFirst() }
        if !hasLearned && clicksSeen <= 4 {
            // Count-in, going by calibration alone: nothing here is scored, so take no chances.
            addGate(bs + p, minLevelDb: hitLevel(raw) + 20 * log10(g) + 3, slack: Double(margin))
        } else {
            let gain = Float(runningGain)
            let left = hitLevel(zip(raw, wave).map { $0 - gain * $1 }) - waveLevelDb - 20 * log10(max(runningGain, 1e-6))
            // Louder than this is a hit or another sound, not what's left of the click.
            if left < Self.maxLeftoverDb { leftovers.append(left) }
            if leftovers.count > 6 { leftovers.removeFirst() }
            let worst = leftovers.max().map { min(max($0 + 6, -26), Self.maxLeftoverDb + 2) } ?? Self.maxLeftoverDb
            addGate(bs + p, minLevelDb: waveLevelDb + worst + levelDb)
            // Leftovers start exactly on the click, so there a hit has to be clearly louder.
            addGate(bs + p, minLevelDb: waveLevelDb + min(worst + 4, -8) + levelDb, onClickOnly: true)
        }
        onClickHeard?(bs + p + Double(active.lowerBound), active.count)
        guard heard else { return ClickCheck(beat: 0, result: .masked, correlation: Float(max(0, fit.match))) }
        let waveEnergy = Self.dot(waveBand, waveBand, active)
        return ClickCheck(beat: 0, result: .heard, offsetMs: Float(lag / fs * 1000),
                          gainDb: Float(10 * log10(max(waveEnergy * fit.gain * fit.gain / calibratedEnergy, 1e-12))),
                          correlation: Float(fit.match), correctionMs: Float(offsetSamples / fs * 1000))
    }

    /// Replaces the click with the median of the recent windows that agree with the newest.
    private func learn(from newest: Segment) {
        var group = recent.filter { s in
            let norm = (s.energy * newest.energy).squareRoot()
            return norm > 0 && Self.dot(s.band, newest.band, 0..<windowCount) / norm >= minAgreement
        }
        if hasLearned {
            // Loud hits on every beat keep windows from agreeing, but their
            // median is still mostly click, so try all of them as well.
            if group.count < 3 || !predictsBetter(group) {
                guard recent.count >= 5, predictsBetter(recent) else { return }
                group = recent
            }
        }
        guard group.count >= 3 else { return }
        let next = Self.median(group.map(\.raw))
        let nextBand = Self.bandFilter(next, fs)
        // It has to be our click, not some other sound repeating with the beat.
        guard searchMatch(nextBand) >= 0.5, let onset = arrival(of: next, band: nextBand) else { return }
        var tapered = next
        // Nothing before the attack is click; it could only be part of an early hit.
        let ramp = 48, start = max(0, Int(onset) - 2 * ramp)
        for i in 0..<start { tapered[i] = 0 }
        for i in 0..<ramp {
            tapered[start + i] *= Float(i) / Float(ramp)
            tapered[windowCount - 1 - i] *= Float(i) / Float(ramp)
        }
        wave = tapered
        waveBand = Self.bandFilter(tapered, fs)
        waveWide = Self.highPass(tapered, fs)
        active = activeRange(onset: onset)
        waveLevelDb = hitLevel(tapered)
        relearned = hasLearned   // the first time is just lining up
        hasLearned = true
        runningGain = 1
        offsetSamples = onset - Double(margin) - Self.templatePreSeconds * fs
        isLocked = true
    }

    /// Where the click starts in the window. Its attack is only looked for when
    /// the shape is new; otherwise it's lined up with the click known so far, so
    /// a hit just before it can't move the zero point.
    private func arrival(of x: [Float], band: [Float]) -> Double? {
        let known = Double(margin) + Self.templatePreSeconds * fs + offsetSamples
        var best = (lag: 0, match: 0.0)
        let energy = Self.dot(waveBand, waveBand, active)
        for lag in -margin...margin {
            let lo = active.lowerBound + lag, hi = active.upperBound + lag
            guard lo >= 0, hi <= windowCount else { continue }
            var xy = 0.0, xx = 0.0
            for k in active { let v = Double(band[k + lag]); xy += v * Double(waveBand[k]); xx += v * v }
            let match = xx > 0 && energy > 0 ? xy / (xx * energy).squareRoot() : 0
            if match > best.match { best = (lag, match) }
        }
        return best.match >= minMatch ? known + Double(best.lag) : onset(of: x)
    }

    /// Whether the recent clicks predict each other better than the current
    /// click predicts them. Each is compared with the median of the others,
    /// so it can't vouch for itself.
    ///
    /// Hits land at different moments each time, so this goes millisecond by
    /// millisecond and each time asks the clicks with the least on top.
    private func predictsBetter(_ group: [Segment]) -> Bool {
        let block = max(1, Int(0.001 * fs))
        let blocks = active.count / block
        var current = [[Double]](repeating: [], count: blocks), candidate = current
        for (i, s) in group.enumerated() {
            let others = Self.median(group.enumerated().filter { $0.offset != i }.map(\.element.wide))
            for (b, e) in misfit(s.wide, waveWide, block, blocks).enumerated() { current[b].append(e) }
            for (b, e) in misfit(s.wide, others, block, blocks).enumerated() { candidate[b].append(e) }
        }
        func total(_ x: [[Double]]) -> Double { x.reduce(0) { $0 + $1.sorted()[($1.count - 1) / 3] } }
        return total(candidate) < 0.8 * total(current)
    }

    /// Energy left in `x`, per block from the click's start, after removing the best-fitting amount of `y`.
    private func misfit(_ x: [Float], _ y: [Float], _ block: Int, _ blocks: Int) -> [Double] {
        let yy = Self.dot(y, y, active)
        let gain = yy > 0 ? Float(Self.dot(x, y, active) / yy) : 0
        return (0..<blocks).map { b in
            var e = 0.0
            for k in (active.lowerBound + b * block)..<(active.lowerBound + (b + 1) * block) {
                let d = Double(x[k] - gain * y[k])
                e += d * d
            }
            return e
        }
    }

    private static func median(_ rows: [[Float]]) -> [Float] {
        var column = [Float](repeating: 0, count: rows.count)
        let m = rows.count / 2
        return rows[0].indices.map { i in
            for (k, r) in rows.enumerated() { column[k] = r[i] }
            column.sort()
            return rows.count % 2 == 1 ? column[m] : (column[m - 1] + column[m]) / 2
        }
    }

    private static func highPass(_ x: [Float], _ fs: Double) -> [Float] {
        var hp = Biquad.highPass(frequency: 1000, sampleRate: fs)
        return x.map { hp.process($0) }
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

    private func addGate(_ windowStart: Double, minLevelDb: Double, slack: Double = 0, onClickOnly: Bool = false) {
        let arrival = windowStart + Double(active.lowerBound)
        gates.append((arrival - 0.003 * fs - slack, arrival + (onClickOnly ? 0.003 : 0.045) * fs + slack, minLevelDb))
        if gates.count > 12 { gates.removeFirst() }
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

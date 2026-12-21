import Foundation

/// The click as the mic hears it, relative to its scheduled session sample.
/// Measured during loopback calibration; it includes latency, the speaker and
/// the room, so subtracting it removes the app's own click from the input.
public struct ClickTemplate: Codable, Hashable, Sendable {
    /// Session samples from the scheduled click time to template sample 0.
    public var startOffsetSamples: Double
    public var samples: [Float]
    public var sampleRate: Double
    /// Renderer gain of the sound that was measured (`ClickRenderer.gain(for:)`).
    public var referenceGain: Float

    public init(startOffsetSamples: Double, samples: [Float], sampleRate: Double, referenceGain: Float) {
        self.startOffsetSamples = startOffsetSamples
        self.samples = samples
        self.sampleRate = sampleRate
        self.referenceGain = referenceGain
    }

    /// Builds a template from raw input captured during calibration.
    /// - Parameters:
    ///   - raw: contiguous raw input starting at input frame `rawStartFrame`.
    ///   - clicks: scheduled session samples of the calibration clicks.
    ///   - residualSeconds: measured round-trip R; the template window starts
    ///     `preSeconds` before the click's arrival.
    /// The per-sample median across clicks rejects stray sounds.
    public static func build(raw: [Float], rawStartFrame: Double, clicks: [Int64], mapper: TimelineMapper,
                             residualSeconds: Double, sound: ClickSoundID = .normal,
                             preSeconds: Double = 0.003, lengthSeconds: Double = 0.035) -> ClickTemplate? {
        let fs = mapper.sampleRate
        let start = residualSeconds * fs - preSeconds * fs
        let len = Int(lengthSeconds * fs)
        var segments: [[Float]] = []
        for c in clicks {
            let f = mapper.inputFrame(forSessionSample: Double(c) + start) - rawStartFrame
            guard f >= 16, Int(f) + len + 16 < raw.count else { continue }
            segments.append(FractionalDelay.read(raw, at: f, count: len))
        }
        guard segments.count >= 3 else { return nil }
        var t = [Float](repeating: 0, count: len)
        var column = [Double](repeating: 0, count: segments.count)
        for i in 0..<len {
            for (k, s) in segments.enumerated() { column[k] = Double(s[i]) }
            t[i] = Float(RobustStats.median(column)!)
        }
        return ClickTemplate(startOffsetSamples: start, samples: t, sampleRate: fs, referenceGain: ClickRenderer.gain(for: sound))
    }
}

/// Subtracts the app's own click from the input before detection.
///
/// Input passes through a delay line `delaySeconds` long (≥ the template), so
/// each expected click is fully buffered before it's removed. For each click
/// the canceller fits gain `a` and a sub-sample lag `δ` by least squares
/// (`x ≈ a·T + b·T'`, `δ = −b/a`), so mapping error and small speaker-gain
/// changes don't leave residual click behind; then it subtracts
/// `a·T(n − p − δ)`. The fit runs on band-passed copies around the click's
/// partials, so a broadband drum hit in the same window barely biases it. Runs on the consumer thread (not real-time). Adds
/// `delaySeconds` of latency to onsets.
public final class ClickCanceller {
    public let template: ClickTemplate
    public let delaySamples: Int
    public var maxLagSamples = 2.0
    public var gainRange: ClosedRange<Float> = 0.25...2.5
    public private(set) var lastFit: (gain: Float, lagSamples: Double)?
    private var pending: [(sessionSample: Int64, gain: Float)] = []
    private var buffer: [Float] = []
    private var bufferStart: Double?   // input frame of buffer[0]

    public init(template: ClickTemplate, delaySeconds: Double = 0.040) {
        self.template = template
        delaySamples = max(template.samples.count + 64, Int(delaySeconds * template.sampleRate))
        buffer.reserveCapacity(delaySamples * 4)
    }

    public func expect(_ clicks: [ScheduledClick]) {
        for c in clicks { pending.append((c.sessionSample, ClickRenderer.gain(for: c.sound) / template.referenceGain)) }
        pending.sort { $0.sessionSample < $1.sessionSample }
    }

    /// Discards buffered audio (after a discontinuity).
    public func reset() { buffer.removeAll(keepingCapacity: true); bufferStart = nil }

    /// Appends `input` (starting at input frame `startFrame`) and emits the
    /// cancelled audio that has left the delay line.
    public func process(_ input: UnsafeBufferPointer<Float>, startFrame: Double, mapper: TimelineMapper,
                        output: (UnsafeBufferPointer<Float>, Double) -> Void) {
        if let bs = bufferStart, abs(bs + Double(buffer.count) - startFrame) > 0.5 { reset() }
        if bufferStart == nil { bufferStart = startFrame }
        buffer.append(contentsOf: input)
        let bs = bufferStart!
        let bufferEnd = bs + Double(buffer.count)
        // Cancel every click whose window is fully buffered.
        while let c = pending.first {
            let p = mapper.inputFrame(forSessionSample: Double(c.sessionSample) + template.startOffsetSamples)
            if p + Double(template.samples.count) + 18 > bufferEnd { break }
            pending.removeFirst()
            if p - 18 < bs { continue }   // window already emitted (late registration); skip
            cancel(at: p - bs, expectedGain: c.gain)
        }
        // Emit everything older than the delay line.
        let emitCount = buffer.count - delaySamples
        if emitCount > 0 {
            buffer.withUnsafeBufferPointer { output(UnsafeBufferPointer(rebasing: $0[0..<emitCount]), bs) }
            buffer.removeFirst(emitCount)
            bufferStart = bs + Double(emitCount)
        }
    }

    /// Fits and subtracts the template at fractional buffer index `p`.
    private func cancel(at p: Double, expectedGain g: Float) {
        var placed = TestSignals.fractionallyPlaced(template.samples, at: p)
        var (a, b) = fit(placed, withDerivative: true)
        var gain = a, lag = 0.0
        if a > 0 {
            lag = min(max(-Double(b) / Double(a), -maxLagSamples), maxLagSamples)
            if abs(lag) > 0.05 {
                placed = TestSignals.fractionallyPlaced(template.samples, at: p + lag)
                (a, b) = fit(placed, withDerivative: false)
                gain = a
            }
        }
        let lo = gainRange.lowerBound * g, hi = gainRange.upperBound * g
        guard gain >= lo && gain <= hi else { gain = g; lastFit = (g, 0); subtract(TestSignals.fractionallyPlaced(template.samples, at: p), gain); return }
        lastFit = (gain, lag)
        subtract(placed, gain)
    }

    /// Band-passes `x` around the click partials (fresh filter state).
    private func bandFilter(_ x: [Float]) -> [Float] {
        var bands = ClickRenderer.partials.filter { $0.frequency < template.sampleRate / 2 }
            .map { Biquad.bandPass(frequency: $0.frequency, q: 4, sampleRate: template.sampleRate) }
        return x.map { v in bands.indices.reduce(Float(0)) { acc, i in acc + bands[i].process(v) } }
    }

    private func fit(_ placed: (start: Int, samples: [Float]), withDerivative: Bool) -> (Float, Float) {
        var spp = 0.0, spd = 0.0, sdd = 0.0, sxp = 0.0, sxd = 0.0
        let pre = 64
        let n0 = placed.start - pre
        let tpl = bandFilter([Float](repeating: 0, count: pre) + placed.samples)
        let obs = bandFilter((0..<tpl.count).map { k in
            let n = n0 + k
            return n >= 0 && n < buffer.count ? buffer[n] : 0
        })
        for k in (pre + 1)..<(tpl.count - 1) {
            let n = n0 + k
            guard n >= 0 && n < buffer.count else { continue }
            let pv = Double(tpl[k]), dv = Double(tpl[k + 1] - tpl[k - 1]) / 2, xv = Double(obs[k])
            spp += pv * pv; spd += pv * dv; sdd += dv * dv; sxp += xv * pv; sxd += xv * dv
        }
        if !withDerivative || sdd == 0 { return (spp > 0 ? Float(sxp / spp) : 0, 0) }
        let det = spp * sdd - spd * spd
        guard abs(det) > 1e-18 else { return (spp > 0 ? Float(sxp / spp) : 0, 0) }
        return (Float((sxp * sdd - sxd * spd) / det), Float((spp * sxd - spd * sxp) / det))
    }

    private func subtract(_ placed: (start: Int, samples: [Float]), _ gain: Float) {
        for (k, v) in placed.samples.enumerated() {
            let n = placed.start + k
            if n >= 0 && n < buffer.count { buffer[n] -= gain * v }
        }
    }
}

/// Windowed-sinc fractional reads.
public enum FractionalDelay {
    /// `count` samples of `x` starting at fractional index `at`.
    public static func read(_ x: [Float], at: Double, count: Int, halfTaps: Int = 16) -> [Float] {
        let i0 = Int(at.rounded(.down)), d = at - Double(i0)
        if d == 0 { return Array(x[i0..<(i0 + count)]) }
        var g = [Float](repeating: 0, count: 2 * halfTaps)
        for m in 0..<(2 * halfTaps) {
            let k = Double(m - halfTaps + 1) - d
            let sinc = k == 0 ? 1 : sin(Double.pi * k) / (Double.pi * k)
            let w = 0.42 + 0.5 * cos(Double.pi * k / Double(halfTaps)) + 0.08 * cos(2 * Double.pi * k / Double(halfTaps))
            g[m] = Float(sinc * max(w, 0))
        }
        var out = [Float](repeating: 0, count: count)
        for n in 0..<count {
            var acc: Float = 0
            for m in 0..<(2 * halfTaps) {
                let idx = i0 + n + m - halfTaps + 1
                if idx >= 0 && idx < x.count { acc += x[idx] * g[m] }
            }
            out[n] = acc
        }
        return out
    }
}

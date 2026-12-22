import Foundation
import TimingCore

/// Listens for the app's own clicks during a session and compares each with
/// the calibrated `ClickTemplate`: a live check that calibration still holds.
///
/// Sees the raw input (before `ClickCanceller`). For each click it slides the
/// template ± `searchSeconds` around the calibrated arrival, on audio
/// band-passed around the click's partials, and takes the lag with the highest
/// normalised correlation. Runs on the consumer thread (not real-time).
public final class ClickMonitor {
    public let template: ClickTemplate
    public var searchSeconds = 0.010
    /// Correlation needed to call the click heard.
    public var minCorrelation: Float = 0.7
    /// Without a match, this much more energy than the click should have
    /// means something else covered it.
    public var maskingRatio = 2.0
    public var onCheck: ((ClickCheck) -> Void)?

    /// Filter run-in before the search window.
    private let pre = 256
    /// Band-passed start of the template (most of the click's energy).
    private let reference: [Float]
    private let referenceEnergy: Double
    private var pending: [(click: ScheduledClick, gain: Float)] = []
    private var buffer: [Float] = []
    private var bufferStart: Double?

    public init(template: ClickTemplate, matchSeconds: Double = 0.018) {
        self.template = template
        let n = min(template.samples.count, Int(matchSeconds * template.sampleRate))
        reference = Self.bandFilter(Array(template.samples[0..<n]), sampleRate: template.sampleRate)
        referenceEnergy = reference.reduce(0) { $0 + Double($1) * Double($1) }
    }

    public func expect(_ clicks: [ScheduledClick]) {
        for c in clicks { pending.append((c, ClickRenderer.gain(for: c.sound) / template.referenceGain)) }
        pending.sort { $0.click.sessionSample < $1.click.sessionSample }
    }

    public func reset() { buffer.removeAll(keepingCapacity: true); bufferStart = nil }

    public func process(_ input: UnsafeBufferPointer<Float>, startFrame: Double, mapper: TimelineMapper, noiseFloorDb: Double?) {
        if let bs = bufferStart, abs(bs + Double(buffer.count) - startFrame) > 0.5 { reset() }
        if bufferStart == nil { bufferStart = startFrame }
        buffer.append(contentsOf: input)
        let bs = bufferStart!
        let search = Int(searchSeconds * template.sampleRate)
        let needed = search + reference.count + 2
        while let p = pending.first {
            let at = mapper.inputFrame(forSessionSample: Double(p.click.sessionSample) + template.startOffsetSamples) - bs
            if at + Double(needed) > Double(buffer.count) { break }
            pending.removeFirst()
            guard at - Double(search + pre) >= 0 else { continue }   // audio lost
            var check = measure(at: at, search: search, expectedGain: p.gain)
            check.beat = p.click.beat
            check.noiseFloorDb = noiseFloorDb.map { Float($0) }
            onCheck?(check)
        }
        // Keep enough history for a click whose window starts in this block.
        let keep = pre + 2 * search + reference.count + 64
        if buffer.count > 4 * keep {
            let drop = buffer.count - keep
            buffer.removeFirst(drop)
            bufferStart = bs + Double(drop)
        }
    }

    private func measure(at p: Double, search: Int, expectedGain g: Float) -> ClickCheck {
        let base = Int(p.rounded(.down))
        let n = reference.count, lags = 2 * search + 1
        let lo = base - search - pre
        let x = Self.bandFilter(Array(buffer[lo..<(base + search + n)]), sampleRate: template.sampleRate)
        var corr = [Double](repeating: 0, count: lags)   // normalised
        var best = 0, bestDot = 0.0, centreEnergy = 0.0
        x.withUnsafeBufferPointer { x in
            reference.withUnsafeBufferPointer { r in
                var energy = 0.0
                for k in 0..<n { energy += Double(x[pre + k]) * Double(x[pre + k]) }
                for lag in 0..<lags {
                    if lag > 0 {
                        let out = Double(x[pre + lag - 1]), new = Double(x[pre + lag + n - 1])
                        energy = max(0, energy - out * out + new * new)
                    }
                    if lag == search { centreEnergy = energy }
                    var dot: Float = 0
                    for k in 0..<n { dot += x[pre + lag + k] * r[k] }
                    let norm = (energy * referenceEnergy).squareRoot()
                    corr[lag] = norm > 0 ? Double(dot) / norm : 0
                    if corr[lag] > corr[best] || lag == 0 { best = lag; bestDot = Double(dot) }
                }
            }
        }
        let c = Float(corr[best])
        let edge = best == 0 || best == lags - 1
        guard c >= minCorrelation, !edge else {
            let expected = referenceEnergy * Double(g) * Double(g)
            return ClickCheck(beat: 0, result: centreEnergy > maskingRatio * expected ? .masked : .missing, correlation: max(0, c))
        }
        // Parabolic peak for the sub-sample part.
        let (a, b, d) = (corr[best - 1], corr[best], corr[best + 1])
        let curve = a - 2 * b + d
        let frac = curve < 0 ? min(max(0.5 * (a - d) / curve, -0.5), 0.5) : 0
        let lag = Double(base + best - search) + frac - p
        let gain = bestDot / referenceEnergy / Double(g)
        return ClickCheck(beat: 0, result: .heard, offsetMs: Float(lag / template.sampleRate * 1000),
                          gainDb: Float(20 * log10(max(gain, 1e-6))), correlation: c)
    }

    private static func bandFilter(_ x: [Float], sampleRate: Double) -> [Float] {
        var bands = ClickRenderer.partials.filter { $0.frequency < sampleRate / 2 }
            .map { Biquad.bandPass(frequency: $0.frequency, q: 4, sampleRate: sampleRate) }
        return x.map { v in bands.indices.reduce(Float(0)) { acc, i in acc + bands[i].process(v) } }
    }
}

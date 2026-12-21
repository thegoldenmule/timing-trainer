import Foundation

/// Synthetic signals for tests and the simulated audio route.
public enum TestSignals {
    /// A drum-pad-like hit: broadband noise burst with a ~0.2 ms rise and an
    /// exponential decay, plus a little low "thud". Peak magnitude ≈ `amplitude`.
    public static func padHit(sampleRate: Double, amplitude: Float, decaySeconds: Double, rng: inout SplitMix64) -> [Float] {
        let rise = 0.0002 * sampleRate
        let n = Int(min(5 * decaySeconds, 0.3) * sampleRate)
        var out = [Float](repeating: 0, count: n)
        var peak: Float = 0
        for i in 0..<n {
            let t = Double(i) / sampleRate
            let env = (Double(i) < rise ? Double(i) / rise : 1) * exp(-max(0, Double(i) - rise) / (decaySeconds * sampleRate))
            let thud = 0.3 * sin(2 * Double.pi * 150 * t) * exp(-t / 0.03)
            let v = Float(env * (rng.nextGaussian() * 0.35 + thud))
            out[i] = v
            peak = max(peak, abs(v))
        }
        let g = peak > 0 ? amplitude / peak : 0
        for i in out.indices { out[i] *= g }
        return out
    }

    /// A short random speaker→mic impulse response: direct path plus a few
    /// decaying reflections over `lengthSeconds`.
    public static func roomIR(sampleRate: Double, lengthSeconds: Double = 0.002, rng: inout SplitMix64) -> [Float] {
        let n = max(1, Int(lengthSeconds * sampleRate))
        var ir = [Float](repeating: 0, count: n)
        ir[0] = 1
        for i in 1..<n {
            if rng.nextUnit() < 0.15 { ir[i] = Float(rng.nextGaussian() * 0.3 * exp(-Double(i) / Double(n) * 3)) }
        }
        return ir
    }

    public static func convolve(_ x: [Float], _ h: [Float]) -> [Float] {
        guard !x.isEmpty, !h.isEmpty else { return x }
        var y = [Float](repeating: 0, count: x.count + h.count - 1)
        for (j, hv) in h.enumerated() where hv != 0 {
            for i in x.indices { y[i + j] += x[i] * hv }
        }
        return y
    }

    /// Places `x` so that its sample 0 lands at fractional time `t` (samples),
    /// using a windowed-sinc fractional delay. Returns the integer start index
    /// and the shifted samples.
    public static func fractionallyPlaced(_ x: [Float], at t: Double, halfTaps: Int = 16) -> (start: Int, samples: [Float]) {
        let i0 = Int(t.rounded(.down)), d = t - Double(i0)
        if d == 0 { return (i0, x) }
        let taps = 2 * halfTaps
        var g = [Float](repeating: 0, count: taps)
        for m in 0..<taps {
            let k = Double(m - halfTaps + 1) - d        // kernel position relative to the delay
            let sinc = k == 0 ? 1 : sin(Double.pi * k) / (Double.pi * k)
            let w = 0.42 + 0.5 * cos(Double.pi * k / Double(halfTaps)) + 0.08 * cos(2 * Double.pi * k / Double(halfTaps))
            g[m] = Float(sinc * max(w, 0))
        }
        var y = [Float](repeating: 0, count: x.count + taps)
        for (i, xv) in x.enumerated() where xv != 0 {
            for m in 0..<taps { y[i + m] += xv * g[m] }
        }
        return (i0 - halfTaps + 1, y)
    }
}

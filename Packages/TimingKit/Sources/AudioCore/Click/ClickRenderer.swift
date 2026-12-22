import Foundation

public enum ClickSoundID: String, Codable, Hashable, Sendable, CaseIterable { case normal, accent }

/// Synthesises the metronome click: a short tonal burst whose partials the hit
/// detector can notch out on the speaker route. Both sounds share partials;
/// the accent is louder.
public enum ClickRenderer {
    /// Partial frequencies (Hz) and relative amplitudes.
    public static let partials: [(frequency: Double, amplitude: Double)] = [(2500, 1.0), (5000, 0.45)]
    public static let attackSeconds = 0.0005
    public static let decayTimeConstant = 0.008
    public static let lengthSeconds = 0.032

    /// Peak level of each sound. Close to full scale: a phone speaker has to
    /// compete with a drum pad.
    public static func gain(for sound: ClickSoundID) -> Float { sound == .accent ? 0.98 : 0.85 }
    /// Soft saturation before scaling to the peak, which adds loudness.
    static let drive = 2.0

    public static func render(_ sound: ClickSoundID, sampleRate: Double) -> [Float] {
        let n = Int(lengthSeconds * sampleRate)
        let attackN = attackSeconds * sampleRate
        let norm = partials.reduce(0) { $0 + $1.amplitude }
        var shape = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / sampleRate
            let env: Double
            if Double(i) < attackN {
                env = 0.5 - 0.5 * cos(Double.pi * Double(i) / attackN)   // raised cosine
            } else {
                env = exp(-(t - attackSeconds) / decayTimeConstant)
            }
            // short fade over the last 2 ms so the buffer ends at zero
            let tail = min(1, Double(n - 1 - i) / (0.002 * sampleRate))
            var s = 0.0
            for p in partials { s += p.amplitude * sin(2 * Double.pi * p.frequency * t) }
            shape[i] = tail * tanh(drive * env * s / norm)
        }
        let peak = shape.reduce(0) { max($0, abs($1)) }
        let g = Double(gain(for: sound)) / max(peak, 1e-9)
        return shape.map { Float(g * $0) }
    }

    /// Notch filters matching the click's partials, for the hit-detection path.
    public static func notchFilters(sampleRate: Double, q: Double = 3) -> [Biquad] {
        partials.filter { $0.frequency < sampleRate / 2 }.map { Biquad.notch(frequency: $0.frequency, q: q, sampleRate: sampleRate) }
    }
}

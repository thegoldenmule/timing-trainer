import Foundation

/// Second-order IIR section (RBJ cookbook), transposed direct form II.
/// Coefficients and state are Double; samples are Float.
public struct Biquad: Sendable {
    public private(set) var b0: Double, b1: Double, b2: Double, a1: Double, a2: Double
    private var z1: Double = 0, z2: Double = 0

    public init(b0: Double, b1: Double, b2: Double, a0: Double, a1: Double, a2: Double) {
        self.b0 = b0 / a0; self.b1 = b1 / a0; self.b2 = b2 / a0
        self.a1 = a1 / a0; self.a2 = a2 / a0
    }

    /// Butterworth Q for a 2nd-order section.
    public static let butterworthQ = 1 / 2.0.squareRoot()

    public static func highPass(frequency f: Double, q: Double = butterworthQ, sampleRate fs: Double) -> Biquad {
        let w = 2 * Double.pi * f / fs, c = cos(w), al = sin(w) / (2 * q)
        return Biquad(b0: (1 + c) / 2, b1: -(1 + c), b2: (1 + c) / 2, a0: 1 + al, a1: -2 * c, a2: 1 - al)
    }

    public static func lowPass(frequency f: Double, q: Double = butterworthQ, sampleRate fs: Double) -> Biquad {
        let w = 2 * Double.pi * f / fs, c = cos(w), al = sin(w) / (2 * q)
        return Biquad(b0: (1 - c) / 2, b1: 1 - c, b2: (1 - c) / 2, a0: 1 + al, a1: -2 * c, a2: 1 - al)
    }

    /// Band-pass with 0 dB gain at the centre frequency.
    public static func bandPass(frequency f: Double, q: Double, sampleRate fs: Double) -> Biquad {
        let w = 2 * Double.pi * f / fs, c = cos(w), al = sin(w) / (2 * q)
        return Biquad(b0: al, b1: 0, b2: -al, a0: 1 + al, a1: -2 * c, a2: 1 - al)
    }

    public static func notch(frequency f: Double, q: Double, sampleRate fs: Double) -> Biquad {
        let w = 2 * Double.pi * f / fs, c = cos(w), al = sin(w) / (2 * q)
        return Biquad(b0: 1, b1: -2 * c, b2: 1, a0: 1 + al, a1: -2 * c, a2: 1 - al)
    }

    @inline(__always)
    public mutating func process(_ x: Float) -> Float {
        let xd = Double(x)
        let y = b0 * xd + z1
        z1 = b1 * xd - a1 * y + z2
        z2 = b2 * xd - a2 * y
        return Float(y)
    }

    public mutating func reset() { z1 = 0; z2 = 0 }

    /// Analytic magnitude response |H(e^jw)| at `frequency`.
    public func magnitude(at frequency: Double, sampleRate fs: Double) -> Double {
        let w = 2 * Double.pi * frequency / fs
        // e^{-jw} = cos w - j sin w
        let c1 = cos(w), s1 = -sin(w), c2 = cos(2 * w), s2 = -sin(2 * w)
        let nr = b0 + b1 * c1 + b2 * c2, ni = b1 * s1 + b2 * s2
        let dr = 1 + a1 * c1 + a2 * c2, di = a1 * s1 + a2 * s2
        return ((nr * nr + ni * ni) / (dr * dr + di * di)).squareRoot()
    }
}

/// A chain of biquads applied in series.
public struct BiquadChain: Sendable {
    public var sections: [Biquad]
    public init(_ sections: [Biquad] = []) { self.sections = sections }

    @inline(__always)
    public mutating func process(_ x: Float) -> Float {
        var y = x
        for i in sections.indices { y = sections[i].process(y) }
        return y
    }

    public mutating func reset() { for i in sections.indices { sections[i].reset() } }

    public func magnitude(at f: Double, sampleRate fs: Double) -> Double {
        sections.reduce(1) { $0 * $1.magnitude(at: f, sampleRate: fs) }
    }
}

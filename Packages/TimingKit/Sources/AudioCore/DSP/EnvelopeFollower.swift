import Foundation

/// One-pole attack/release follower on a rectified signal.
public struct EnvelopeFollower: Sendable {
    public private(set) var value: Float = 0
    private let attackCoeff: Float
    private let releaseCoeff: Float

    public init(attackSeconds: Double, releaseSeconds: Double, sampleRate: Double) {
        attackCoeff = Float(exp(-1 / (max(attackSeconds, 1e-9) * sampleRate)))
        releaseCoeff = Float(exp(-1 / (max(releaseSeconds, 1e-9) * sampleRate)))
    }

    @inline(__always)
    public mutating func process(_ x: Float) -> Float {
        let r = abs(x)
        let a = r > value ? attackCoeff : releaseCoeff
        value = a * value + (1 - a) * r
        return value
    }

    public mutating func reset(to v: Float = 0) { value = v }
}

/// Moving RMS over a fixed number of samples (running sum of squares).
public struct MovingRMS: Sendable {
    private var buffer: [Double]
    private var index = 0
    private var sum: Double = 0
    public init(length: Int) { buffer = Array(repeating: 0, count: max(1, length)) }

    @inline(__always)
    public mutating func process(_ x: Float) -> Float {
        let sq = Double(x) * Double(x)
        sum += sq - buffer[index]
        buffer[index] = sq
        index += 1
        if index == buffer.count { index = 0 }
        return Float(max(sum, 0) / Double(buffer.count)).squareRoot()
    }

    public mutating func reset() {
        for i in buffer.indices { buffer[i] = 0 }
        sum = 0; index = 0
    }
}

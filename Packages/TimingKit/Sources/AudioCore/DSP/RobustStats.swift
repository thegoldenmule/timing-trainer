import Foundation

public enum RobustStats {
    public static func mean(_ x: [Double]) -> Double? { x.isEmpty ? nil : x.reduce(0, +) / Double(x.count) }

    public static func standardDeviation(_ x: [Double]) -> Double? {
        guard x.count > 1, let m = mean(x) else { return nil }
        return (x.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(x.count - 1)).squareRoot()
    }

    public static func median(_ x: [Double]) -> Double? {
        guard !x.isEmpty else { return nil }
        let s = x.sorted(), n = s.count
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }

    /// Median absolute deviation (unscaled).
    public static func mad(_ x: [Double]) -> Double? {
        guard let m = median(x) else { return nil }
        return median(x.map { abs($0 - m) })
    }

    /// MAD scaled to estimate a Gaussian standard deviation.
    public static func robustSigma(_ x: [Double]) -> Double? { mad(x).map { $0 * 1.4826 } }

    /// Mean after dropping `fraction` of values from each end.
    public static func trimmedMean(_ x: [Double], fraction: Double) -> Double? {
        guard !x.isEmpty else { return nil }
        let s = x.sorted()
        let k = min(Int(Double(s.count) * fraction), (s.count - 1) / 2)
        return mean(Array(s[k..<(s.count - k)]))
    }

    /// Quantile with linear interpolation, q in 0...1.
    public static func quantile(_ x: [Double], _ q: Double) -> Double? {
        guard !x.isEmpty else { return nil }
        let s = x.sorted()
        let p = q * Double(s.count - 1), lo = Int(p.rounded(.down)), hi = min(lo + 1, s.count - 1)
        return s[lo] + (s[hi] - s[lo]) * (p - Double(lo))
    }
}

/// Fixed-window running quantiles with no allocation after init.
/// Keeps the window both in arrival order and sorted.
public struct RollingQuantile: Sendable {
    private var ring: [Double]
    private var sorted: [Double]
    private var next = 0
    public private(set) var count = 0
    public let capacity: Int

    public init(capacity: Int) {
        self.capacity = max(1, capacity)
        ring = Array(repeating: 0, count: self.capacity)
        sorted = []
        sorted.reserveCapacity(self.capacity)
    }

    public mutating func push(_ v: Double) {
        if count == capacity {
            let old = ring[next]
            sorted.remove(at: Self.lowerBound(sorted, old))
        } else {
            count += 1
        }
        ring[next] = v
        next = (next + 1) % capacity
        sorted.insert(v, at: Self.lowerBound(sorted, v))
    }

    public func quantile(_ q: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        let p = q * Double(sorted.count - 1), lo = Int(p), hi = min(lo + 1, sorted.count - 1)
        return sorted[lo] + (sorted[hi] - sorted[lo]) * (p - Double(lo))
    }

    public var median: Double? { quantile(0.5) }
    /// Approximates MAD as half the inter-quartile range (exact for symmetric data).
    public var approxMAD: Double? {
        guard let q1 = quantile(0.25), let q3 = quantile(0.75) else { return nil }
        return (q3 - q1) / 2
    }

    public mutating func reset() { sorted.removeAll(keepingCapacity: true); count = 0; next = 0 }

    private static func lowerBound(_ a: [Double], _ v: Double) -> Int {
        var lo = 0, hi = a.count
        while lo < hi { let m = (lo + hi) / 2; if a[m] < v { lo = m + 1 } else { hi = m } }
        return lo
    }
}

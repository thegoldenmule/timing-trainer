import Foundation

public struct OffsetStats: Codable, Hashable, Sendable {
    public var count: Int
    public var meanMs: Double
    /// Sample standard deviation (n−1); 0 for a single value.
    public var sdMs: Double
    public var medianMs: Double
    /// 1.4826 × median absolute deviation.
    public var robustSdMs: Double
    public var minMs: Double
    public var maxMs: Double

    public static func compute(_ offsets: [Double]) -> OffsetStats? {
        let xs = offsets.filter(\.isFinite)
        guard !xs.isEmpty else { return nil }
        let n = Double(xs.count)
        let mean = xs.reduce(0, +) / n
        let sd = xs.count > 1 ? (xs.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / (n - 1)).squareRoot() : 0
        let med = median(xs)
        let mad = median(xs.map { abs($0 - med) })
        return OffsetStats(count: xs.count, meanMs: mean, sdMs: sd, medianMs: med, robustSdMs: 1.4826 * mad,
                           minMs: xs.min()!, maxMs: xs.max()!)
    }

    static func median(_ xs: [Double]) -> Double {
        let s = xs.sorted()
        let m = s.count / 2
        return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
    }
}

/// Ordinary least-squares slope of y against x; nil with fewer than 3 points or no spread in x.
func olsSlope(_ points: [(x: Double, y: Double)]) -> Double? {
    guard points.count >= 3 else { return nil }
    let n = Double(points.count)
    let mx = points.reduce(0) { $0 + $1.x } / n
    let my = points.reduce(0) { $0 + $1.y } / n
    var sxx = 0.0, sxy = 0.0
    for p in points {
        sxx += (p.x - mx) * (p.x - mx)
        sxy += (p.x - mx) * (p.y - my)
    }
    return sxx > 1e-12 ? sxy / sxx : nil
}

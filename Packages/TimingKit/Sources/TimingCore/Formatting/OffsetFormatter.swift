import Foundation

/// Signed millisecond strings for display: "−8 ms", "+12 ms", "0 ms". Uses a true minus sign (U+2212).
public enum OffsetFormatter {
    public static let minus = "\u{2212}"

    public static func string(ms: Double, decimals: Int = 0, unit: Bool = true) -> String {
        guard ms.isFinite else { return "—" }
        let scale = pow(10.0, Double(max(0, decimals)))
        let rounded = (ms * scale).rounded() / scale
        let magnitude = abs(rounded)
        let body = decimals > 0 ? String(format: "%.\(decimals)f", magnitude) : String(Int(magnitude))
        let sign = rounded > 0 ? "+" : (rounded < 0 ? minus : "")
        return sign + body + (unit ? " ms" : "")
    }
}

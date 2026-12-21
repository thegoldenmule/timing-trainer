import SwiftUI

extension Font {
    /// Big stats: SF Pro black with tabular digits.
    static func stat(_ size: CGFloat) -> Font {
        .system(size: size, weight: .black, design: .default).monospacedDigit()
    }
}

/// Small all-caps label with wide tracking, e.g. `RUSHING`, `BPM`.
struct Eyebrow: View {
    let text: String
    var color: Color = Palette.textSecondary

    init(_ text: String, color: Color = Palette.textSecondary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .bold))
            .tracking(2.4)
            .foregroundStyle(color)
    }
}

/// Signed millisecond formatting with a true minus sign: "−8 ms", "+12 ms", "0 ms".
enum OffsetText {
    static func string(ms: Double, unit: Bool = true) -> String {
        let r = Int(ms.rounded())
        let sign = r > 0 ? "+" : (r < 0 ? "\u{2212}" : "")
        return "\(sign)\(abs(r))" + (unit ? " ms" : "")
    }
}

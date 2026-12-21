import SwiftUI

/// Colors from VISION.md "Look and feel" (borrowed from Terminal Wrapped).
enum Palette {
    static let background = Color(hex: 0x020617)
    static let surface = Color(hex: 0x0B1120)
    static let surfaceRaised = Color(hex: 0x1E293B)
    static let textPrimary = Color(hex: 0xF8FAFC)
    static let textSecondary = Color(hex: 0x94A3B8)

    static let purple = Color(hex: 0xA855F7)
    static let teal = Color(hex: 0x14B8A6)
    static let green = Color(hex: 0x22C55E)
    static let greenSoft = Color(hex: 0x34D399)
    static let amber = Color(hex: 0xFCD34D)
    static let orange = Color(hex: 0xFB923C)
    static let red = Color(hex: 0xEF4444)

    /// Direction accents: ahead of the beat / behind the beat.
    static let early = Color(hex: 0x38A3F5)
    static let late = Color(hex: 0xDF7A52)

    static let brandColors = [purple, teal, green]
    static let brandGradient = LinearGradient(colors: brandColors, startPoint: .leading, endPoint: .trailing)
}

extension Color {
    /// `Color(hex: 0xRRGGBB)`
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

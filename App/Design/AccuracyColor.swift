import SwiftUI
import TimingCore

extension Color {
    /// Color for how close a hit was. Direction is shown by position, never color alone.
    init(band: AccuracyBand) {
        switch band {
        case .onBeat: self = Palette.green
        case .slightlyOff: self = Palette.amber
        case .off: self = Palette.orange
        case .wayOff: self = Palette.red
        }
    }

    static func accuracy(ms: Double) -> Color {
        Color(band: AccuracyBand(offsetMs: ms))
    }
}

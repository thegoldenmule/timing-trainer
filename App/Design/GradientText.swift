import SwiftUI

extension View {
    /// Fills text (or any shape-like view) with the brand gradient.
    func brandGradientFill() -> some View {
        foregroundStyle(Palette.brandGradient)
    }
}

import SwiftUI

extension View {
    /// Soft glow behind a view: about `0 0 32px -4px` of the color at 45% in CSS terms.
    func glow(_ color: Color, radius: CGFloat = 16, opacity: Double = 0.45) -> some View {
        self
            .shadow(color: color.opacity(opacity), radius: radius)
            .shadow(color: color.opacity(opacity * 0.6), radius: radius / 2)
    }
}

import SwiftUI

extension Animation {
    /// Quick pop for hits and taps.
    static let pop = Animation.spring(response: 0.25, dampingFraction: 0.55)
    /// Cards sliding up into place.
    static let cardIn = Animation.spring(response: 0.5, dampingFraction: 0.85)
}

extension View {
    /// Applies `animation` normally, or a plain fade under Reduce Motion.
    func motionAware<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(MotionAwareModifier(animation: animation, value: value))
    }
}

private struct MotionAwareModifier<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? .easeInOut(duration: 0.2) : animation, value: value)
    }
}

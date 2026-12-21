import SwiftUI

/// Big glowing start button with a slow breathing glow.
struct StartButton: View {
    let action: () -> Void
    /// Bump to shake the button (e.g. the last session was too short to score).
    var shakeTrigger: Int = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(Palette.brandGradient)
                Image(systemName: "play.fill")
                    .font(.system(size: 44, weight: .black))
                    .foregroundStyle(Palette.background)
                    .offset(x: 4)
            }
            .frame(width: 132, height: 132)
            .modifier(Breathing(enabled: !reduceMotion))
        }
        .buttonStyle(PressScaleStyle())
        .keyframeAnimator(initialValue: CGFloat(0), trigger: shakeTrigger) { content, x in
            content.offset(x: x)
        } keyframes: { _ in
            KeyframeTrack {
                LinearKeyframe(-12, duration: 0.06)
                LinearKeyframe(12, duration: 0.08)
                LinearKeyframe(-8, duration: 0.08)
                LinearKeyframe(6, duration: 0.06)
                LinearKeyframe(0, duration: 0.06)
            }
        }
        .accessibilityLabel("Start test")
    }
}

private struct Breathing: ViewModifier {
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.phaseAnimator([false, true]) { view, expanded in
                view.glow(Palette.teal, radius: expanded ? 36 : 18, opacity: expanded ? 0.6 : 0.35)
            } animation: { _ in
                .easeInOut(duration: 1.8)
            }
        } else {
            content.glow(Palette.teal, radius: 24, opacity: 0.45)
        }
    }
}

private struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.pop, value: configuration.isPressed)
    }
}

#Preview {
    ZStack {
        Palette.background.ignoresSafeArea()
        StartButton {}
    }
}

import SwiftUI

/// A ring that pulses once per calibration click heard, with a progress arc,
/// then turns into a checkmark (or a cross on failure).
struct PulsingCircle: View {
    let status: CalibrationStatus

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var progress: Double {
        switch status {
        case .listening(let p): p
        case .succeeded: 1
        case .failed: 0
        }
    }

    /// Changes once per click, to trigger a pulse.
    private var pulseTrigger: Int { Int((progress * 100).rounded()) }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Palette.surfaceRaised, lineWidth: 10)

            Circle()
                .trim(from: 0, to: progress)
                .stroke(Palette.brandGradient, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.3), value: progress)
                .glow(Palette.teal, radius: 14, opacity: 0.4)

            center
        }
        .frame(width: 200, height: 200)
    }

    @ViewBuilder
    private var center: some View {
        switch status {
        case .listening:
            Circle()
                .fill(Palette.brandGradient)
                .frame(width: 90, height: 90)
                .glow(Palette.purple, radius: 20, opacity: 0.5)
                .keyframeAnimator(initialValue: CGFloat(1), trigger: pulseTrigger) { [reduceMotion] view, scale in
                    view.scaleEffect(reduceMotion ? 1 : scale)
                        .opacity(reduceMotion ? 0.6 + 0.4 * Double(scale - 1) / 0.2 : 1)
                } keyframes: { _ in
                    KeyframeTrack {
                        SpringKeyframe(1.2, duration: 0.08)
                        SpringKeyframe(1.0, duration: 0.3)
                    }
                }
        case .succeeded:
            Image(systemName: "checkmark")
                .font(.system(size: 72, weight: .black))
                .foregroundStyle(Palette.green)
                .glow(Palette.green, radius: 20, opacity: 0.6)
                .symbolEffect(.bounce, value: progress)
                .transition(.scale.combined(with: .opacity))
        case .failed:
            Image(systemName: "xmark")
                .font(.system(size: 64, weight: .black))
                .foregroundStyle(Palette.red)
                .glow(Palette.red, radius: 20, opacity: 0.5)
                .transition(.scale.combined(with: .opacity))
        }
    }
}

#Preview {
    ZStack {
        Palette.background.ignoresSafeArea()
        VStack(spacing: 40) {
            PulsingCircle(status: .listening(progress: 0.4))
            PulsingCircle(status: .succeeded(latencyMs: 38))
        }
    }
}

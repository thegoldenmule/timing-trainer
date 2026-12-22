import SwiftUI

/// Shown automatically when the current audio route has no calibration.
struct CalibrateView: View {
    let session: SessionController

    var body: some View {
        VStack(spacing: 40) {
            Spacer()
            PulsingCircle(status: session.calibration)
                .animation(.cardIn, value: session.calibration)
            Eyebrow(label, color: labelColor)
                .contentTransition(.opacity)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            if case .failed = session.calibration {
                failureActions
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .sensoryFeedback(trigger: session.calibration) { _, new in
            switch new {
            case .succeeded: .success
            case .failed: .error
            case .listening: nil
            }
        }
    }

    private var label: String {
        switch session.calibration {
        case .listening: "LISTENING"
        case .succeeded(let ms): "CALIBRATED · \(Int(ms.rounded())) MS"
        case .failed(let message): message
        }
    }

    private var labelColor: Color {
        switch session.calibration {
        case .listening: Palette.textSecondary
        case .succeeded: Palette.green
        case .failed: Palette.red
        }
    }

    private var failureActions: some View {
        HStack(spacing: 16) {
            Button {
                session.cancelCalibration()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Palette.textSecondary)
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(Palette.surface))
            }
            .accessibilityLabel("Back")

            Button {
                Task { await session.runCalibration() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 20, weight: .black))
                    .foregroundStyle(Palette.background)
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(Palette.brandGradient))
                    .glow(Palette.teal, radius: 12, opacity: 0.45)
            }
            .accessibilityLabel("Try again")
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    ZStack {
        Palette.background.ignoresSafeArea()
        CalibrateView(session: SessionController(engine: PreviewSessionEngine()))
    }
}

import SwiftUI
import UIKit

/// The mic is required. One glyph, one line, one main button, and a
/// quiet way back to Home.
struct MicDeniedView: View {
    let session: SessionController

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Image(systemName: "mic.slash.fill")
                .font(.system(size: 72, weight: .bold))
                .foregroundStyle(Palette.late)
                .glow(Palette.late, radius: 20, opacity: 0.45)
            Text("This app needs the microphone to hear your hits.")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            HStack(spacing: 16) {
                Button {
                    session.dismissPermissionDenied()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Palette.textSecondary)
                        .frame(width: 50, height: 50)
                        .background(Circle().fill(Palette.surface))
                }
                .accessibilityLabel("Back")

                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Text("OPEN SETTINGS")
                        .font(.system(size: 14, weight: .heavy))
                        .tracking(2.4)
                        .foregroundStyle(Palette.background)
                        .padding(.horizontal, 28)
                        .frame(minHeight: 50)
                        .background(Capsule().fill(Palette.brandGradient))
                        .glow(Palette.teal, radius: 14, opacity: 0.45)
                }
            }
            .buttonStyle(.plain)
            Spacer()
        }
    }
}

#Preview {
    ZStack {
        Palette.background.ignoresSafeArea()
        MicDeniedView(session: SessionController(engine: PreviewSessionEngine()))
    }
}

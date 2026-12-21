import SwiftUI

/// Placeholder until Stream G builds the real summary card from TimingCore's
/// `SessionSummary`.
struct SummaryView: View {
    let route: SummaryRoute
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Eyebrow("SESSION COMPLETE")
            Text("Summary")
                .font(.stat(48))
                .brandGradientFill()
            Spacer()
            Button(action: onDone) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Palette.textSecondary)
                    .frame(width: 56, height: 56)
            }
            .accessibilityLabel("Done")
        }
        .frame(maxWidth: .infinity)
    }
}

#Preview {
    ZStack {
        Palette.background.ignoresSafeArea()
        SummaryView(route: SummaryRoute(id: "preview")) {}
    }
}

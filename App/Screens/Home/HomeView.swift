import SessionKit
import SwiftUI

/// Tempo, mode, Start. Nothing else (plus a small history icon).
struct HomeView: View {
    let session: SessionController
    @Binding var showingHistory: Bool

    @AppStorage("tempo") private var tempo = 120
    @AppStorage("mode") private var mode: TestMode = .standard

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    showingHistory = true
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Palette.textSecondary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("History")
            }
            .padding(.horizontal, 12)

            if let reason = session.endedReason {
                Eyebrow(reason, color: Palette.amber)
                    .padding(.top, 4)
                    .transition(.opacity)
            }

            Spacer(minLength: 16)
            TempoDial(tempo: $tempo)
            Spacer(minLength: 24)
            ModeSwitch(mode: $mode)
            Spacer(minLength: 32)
            StartButton(action: start, shakeTrigger: session.rejectCount)
            Spacer(minLength: 40)
        }
        .padding(.bottom, 24)
    }

    private func start() {
        let config = SessionConfig(bpm: Double(tempo), mode: mode)
        Task { await session.start(config) }
    }
}

#Preview {
    ZStack {
        Palette.background.ignoresSafeArea()
        HomeView(session: SessionController(engine: PreviewSessionEngine()), showingHistory: .constant(false))
    }
}

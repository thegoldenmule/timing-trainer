import SwiftUI

/// Placeholder until Stream G builds the history list from `HistoryStore`.
struct HistoryView: View {
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()
            VStack(spacing: 16) {
                HStack {
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(Palette.textSecondary)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Close")
                }
                .padding(.horizontal, 12)
                Spacer()
                Image(systemName: "music.note.list")
                    .font(.system(size: 48, weight: .bold))
                    .foregroundStyle(Palette.surfaceRaised)
                Eyebrow("NO SESSIONS YET")
                Spacer()
            }
        }
        .preferredColorScheme(.dark)
    }
}

#Preview {
    HistoryView {}
}

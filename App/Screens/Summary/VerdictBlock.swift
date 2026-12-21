import SwiftUI
import TimingCore

/// The one-word verdict under the headline: LOCKED IN / RUSHING / DRAGGING.
/// Colored by how close the mean was; the word itself carries the direction.
struct VerdictBlock: View {
    let verdict: Verdict
    let meanMs: Double?

    private var color: Color {
        switch verdict {
        case .notEnoughData: return Palette.textSecondary
        case .lockedIn: return Palette.green
        case .rushing, .dragging: return Color.accuracy(ms: meanMs ?? 0)
        }
    }

    var body: some View {
        Text(verdict.title)
            .font(.system(size: verdict == .notEnoughData ? 18 : 28, weight: .black))
            .tracking(verdict == .notEnoughData ? 2.4 : 4)
            .foregroundStyle(color)
            .glow(color, radius: verdict == .notEnoughData ? 0 : 12, opacity: verdict == .notEnoughData ? 0 : 0.5)
            .accessibilityLabel(verdict.title.lowercased())
    }
}

#Preview {
    ZStack {
        Palette.background.ignoresSafeArea()
        VStack(spacing: 24) {
            VerdictBlock(verdict: .lockedIn, meanMs: 2)
            VerdictBlock(verdict: .rushing, meanMs: -18)
            VerdictBlock(verdict: .dragging, meanMs: 60)
            VerdictBlock(verdict: .notEnoughData, meanMs: nil)
        }
    }
}

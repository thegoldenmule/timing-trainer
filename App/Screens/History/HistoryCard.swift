import SwiftUI
import TimingCore

/// One row in History: when, tempo and mode on the left; the big mean offset
/// in its accuracy color on the right.
struct HistoryCard: View {
    let summary: SessionSummary

    private var meanColor: Color {
        guard let mean = summary.overall?.meanMs, summary.verdict != .notEnoughData else {
            return Palette.textSecondary
        }
        return Color.accuracy(ms: mean)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(SummaryText.relative(summary.date))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.textPrimary)
                HStack(spacing: 10) {
                    Eyebrow("\(SummaryText.bpm(summary.bpm)) BPM")
                    Eyebrow(SummaryText.mode(summary.mode),
                            color: SummaryText.isDropout(summary.mode) ? Palette.teal : Palette.textSecondary)
                }
                Eyebrow(summary.verdict.title, color: meanColor.opacity(0.9))
            }
            .lineLimit(1)
            .layoutPriority(1)
            Spacer(minLength: 12)
            Text(SummaryText.headline(summary))
                .font(.stat(36))
                .foregroundStyle(meanColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .glow(meanColor, radius: 10, opacity: 0.3)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(RoundedRectangle(cornerRadius: 18).fill(Palette.surface))
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SummaryText.relative(summary.date))
        .accessibilityValue(SummaryText.accessibility(summary))
    }
}

#Preview {
    ZStack {
        Palette.background.ignoresSafeArea()
        VStack(spacing: 12) {
            ForEach(PreviewFixtures.all) { HistoryCard(summary: $0) }
        }
        .padding()
    }
}

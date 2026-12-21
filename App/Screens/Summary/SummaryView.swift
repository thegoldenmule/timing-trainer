import SwiftUI
import TimingCore

/// The Wrapped-style summary card shown when a session ends, and as History's
/// detail screen. One big number, one word, then the evidence.
struct SummaryView: View {
    let summary: SessionSummary
    /// false from History: numbers show their final values and nothing staggers in.
    var animateIn: Bool = true
    /// Shows the dismiss chevron when set (the main flow). History uses its
    /// navigation back button instead.
    var onDone: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var showConfetti = false

    private var isDropout: Bool { SummaryText.isDropout(summary.mode) }

    var body: some View {
        ZStack {
            Palette.background.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 28) {
                    header.entrance(0, appeared: appeared, animate: animates)
                    headline.entrance(1, appeared: appeared, animate: animates)
                    consistency.entrance(2, appeared: appeared, animate: animates)
                    SessionStripView(summary: summary)
                        .entrance(3, appeared: appeared, animate: animates)
                    if isDropout {
                        VStack(spacing: 10) {
                            Eyebrow("BY STAGE")
                            StageBarsView(summary: summary)
                        }
                        .entrance(4, appeared: appeared, animate: animates)
                    }
                    footer.entrance(5, appeared: appeared, animate: animates)
                }
                .padding(.horizontal, 20)
                .padding(.top, onDone == nil ? 12 : 64)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)

            if showConfetti {
                ConfettiView().ignoresSafeArea()
            }

            if let onDone {
                VStack {
                    Button(action: onDone) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(Palette.textSecondary)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Palette.surface))
                    }
                    .accessibilityLabel("Done")
                    .padding(.top, 8)
                    Spacer()
                }
            }
        }
        .onAppear {
            appeared = true
            if summary.isTight && animateIn && !reduceMotion {
                showConfetti = true
                Haptics.success()
            }
        }
    }

    private var animates: Bool { animateIn && !reduceMotion }

    // MARK: Sections

    private var header: some View {
        Eyebrow(SummaryText.header(summary))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private var headline: some View {
        VStack(spacing: 6) {
            Group {
                if let mean = summary.overall?.meanMs {
                    CountUpText(value: mean, animate: animateIn,
                                format: { OffsetFormatter.string(ms: $0) })
                } else {
                    Text("—")
                }
            }
            .font(.stat(84))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .brandGradientFill()
            .glow(Palette.teal, radius: 18, opacity: 0.3)
            .accessibilityLabel(headlineAccessibility)

            Eyebrow("AVERAGE OFFSET")

            VerdictBlock(verdict: summary.verdict, meanMs: summary.overall?.meanMs)
                .padding(.top, 10)
        }
    }

    private var consistency: some View {
        HStack(spacing: 0) {
            stat(value: summary.overall == nil ? "—" : "\(summary.consistencyScore)", label: "CONSISTENCY",
                 color: consistencyColor)
            stat(value: SummaryText.spread(summary), label: "SPREAD", color: Palette.textPrimary)
        }
    }

    private var footer: some View {
        HStack(spacing: 0) {
            stat(value: "\(summary.counts.matched)", label: "HITS", color: Palette.textPrimary, size: 26)
            stat(value: "\(summary.counts.missed)", label: "MISSED",
                 color: summary.counts.missed > 0 ? Palette.amber : Palette.textPrimary, size: 26)
            stat(value: "\(summary.counts.extra)", label: "EXTRA",
                 color: summary.counts.extra > 0 ? Palette.amber : Palette.textPrimary, size: 26)
            stat(value: SummaryText.duration(summary.durationSeconds), label: "TIME", color: Palette.textPrimary, size: 26)
        }
    }

    private func stat(value: String, label: String, color: Color, size: CGFloat = 36) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.stat(size))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Eyebrow(label)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var consistencyColor: Color {
        switch summary.consistencyScore {
        case 85...: return Palette.green
        case 60..<85: return Palette.amber
        case 35..<60: return Palette.orange
        default: return Palette.red
        }
    }

    private var headlineAccessibility: String {
        guard let mean = summary.overall?.meanMs else { return "No hits scored" }
        let r = Int(mean.rounded())
        return r == 0 ? "On the beat on average" : "\(abs(r)) milliseconds \(r < 0 ? "early" : "late") on average"
    }
}

// MARK: Entrance

private struct Entrance: ViewModifier {
    let index: Int
    let appeared: Bool
    let animate: Bool

    func body(content: Content) -> some View {
        let shown = appeared || !animate
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 24)
            .animation(animate ? .cardIn.delay(0.15 + Double(index) * 0.06) : nil, value: appeared)
    }
}

private extension View {
    func entrance(_ index: Int, appeared: Bool, animate: Bool) -> some View {
        modifier(Entrance(index: index, appeared: appeared, animate: animate))
    }
}

// MARK: Previews

#Preview("Tight") { SummaryView(summary: PreviewFixtures.tight, onDone: {}) }
#Preview("Rushing") { SummaryView(summary: PreviewFixtures.rushing, onDone: {}) }
#Preview("Dragging") { SummaryView(summary: PreviewFixtures.dragging, onDone: {}) }
#Preview("Sparse") { SummaryView(summary: PreviewFixtures.sparse, onDone: {}) }
#Preview("Dropout") { SummaryView(summary: PreviewFixtures.dropout, onDone: {}) }
#Preview("From history") {
    NavigationStack { SummaryView(summary: PreviewFixtures.dropout, animateIn: false) }
}

import SwiftUI
import TimingCore

/// Dropout mode: one bar per stage. Bars grow up for late and down for early
/// from a centre line, colored by accuracy. The first stage where the time
/// started to drift is marked.
struct StageBarsView: View {
    let summary: SessionSummary
    var columnHeight: CGFloat = 120

    var body: some View {
        let scale = SummaryGeometry.stageScale(summary)
        let driftIndex = summary.driftStartStageIndex()

        HStack(alignment: .top, spacing: 10) {
            ForEach(summary.stages, id: \.index) { stage in
                StageColumn(stage: stage,
                            scale: scale,
                            isDriftStart: stage.index == driftIndex,
                            height: columnHeight)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct StageColumn: View {
    let stage: StageSummary
    let scale: Double
    let isDriftStart: Bool
    let height: CGFloat

    private var mean: Double? { stage.reached ? stage.stats?.meanMs : nil }

    var body: some View {
        VStack(spacing: 8) {
            // Marker slot keeps every column aligned.
            Group {
                if isDriftStart {
                    VStack(spacing: 2) {
                        Text("DRIFT\nSTARTS")
                            .font(.system(size: 9, weight: .heavy))
                            .tracking(1.2)
                            .multilineTextAlignment(.center)
                        Image(systemName: "arrowtriangle.down.fill")
                            .font(.system(size: 7))
                    }
                    .foregroundStyle(Palette.amber)
                } else {
                    Color.clear
                }
            }
            .frame(height: 30)

            bar
                .frame(height: height)

            Text(SummaryText.stageShort(stage.kind))
                .font(.system(size: 13, weight: .bold).monospacedDigit())
                .foregroundStyle(stage.reached ? Palette.textPrimary : Palette.textSecondary.opacity(0.5))

            Text(mean.map { OffsetFormatter.string(ms: $0, unit: false) } ?? "—")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(Palette.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stage \(stage.index + 1), \(stage.kind.displayName.lowercased())")
        .accessibilityValue(accessibilityValue)
    }

    private var bar: some View {
        GeometryReader { geo in
            let half = geo.size.height / 2
            let width = geo.size.width
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Palette.surface)
                if stage.reached {
                    Rectangle()
                        .fill(Palette.textPrimary.opacity(0.3))
                        .frame(width: width, height: 1)
                        .offset(y: half)
                }
                if let m = mean {
                    let length = max(3, CGFloat(min(1, abs(m) / scale)) * (half - 4))
                    let color = Color.accuracy(ms: m)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(color)
                        .frame(width: width * 0.56, height: length)
                        .glow(color, radius: 8, opacity: 0.4)
                        .offset(y: m > 0 ? half - length : half)
                } else if !stage.reached {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Palette.textSecondary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .overlay {
                if stage.lostPulse {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.red.opacity(0.7), lineWidth: 1.5)
                }
            }
        }
    }

    private var accessibilityValue: String {
        guard stage.reached else { return "not reached" }
        guard let m = mean else { return "no hits" }
        let r = Int(m.rounded())
        var text = r == 0 ? "on the beat" : "\(abs(r)) milliseconds \(r < 0 ? "early" : "late")"
        if stage.lostPulse { text += ", lost the pulse" }
        if isDriftStart { text += ", drift starts here" }
        return text
    }
}

#Preview {
    ZStack {
        Palette.background.ignoresSafeArea()
        StageBarsView(summary: PreviewFixtures.dropout)
            .padding()
    }
}

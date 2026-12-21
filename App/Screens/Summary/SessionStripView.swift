import SwiftUI
import TimingCore

/// The whole session as a scatter: time left to right, offset up (late) and
/// down (early), each hit colored by accuracy. Misses sit on the centre line as
/// hollow rings; extra hits are small dim ticks along the top. Dropout stages
/// are shaded in alternating bands.
struct SessionStripView: View {
    let summary: SessionSummary
    var height: CGFloat = 150

    var body: some View {
        let range = SummaryGeometry.stripRange(summary.hits)
        let span = SummaryGeometry.timeSpan(summary)
        let stageSpans = SummaryText.isDropout(summary.mode) ? SummaryGeometry.stageSpans(summary) : []

        Canvas { context, size in
            let w = size.width
            let h = size.height
            let mid = h / 2
            let duration = max(span.end - span.start, 0.001)
            func x(_ t: Double) -> CGFloat { CGFloat((t - span.start) / duration) * w }
            func y(_ ms: Double) -> CGFloat {
                let clamped = min(range, max(-range, ms))
                return mid - CGFloat(clamped / range) * (mid - 6)
            }

            // Background card.
            let card = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 16)
            context.fill(card, with: .color(Palette.surface))

            // Dropout stage bands.
            context.drawLayer { layer in
                layer.clip(to: card)
                for s in stageSpans where s.index % 2 == 1 {
                    let rect = CGRect(x: x(s.start), y: 0, width: max(0, x(s.end) - x(s.start)), height: h)
                    layer.fill(Path(rect), with: .color(Color.white.opacity(0.04)))
                }
            }

            // Centre line ("on the beat") and soft ±10 ms band.
            let band = CGRect(x: 0, y: y(10), width: w, height: max(0, y(-10) - y(10)))
            context.fill(Path(band), with: .color(Palette.green.opacity(0.08)))
            var centre = Path()
            centre.move(to: CGPoint(x: 0, y: mid))
            centre.addLine(to: CGPoint(x: w, y: mid))
            context.stroke(centre, with: .color(Palette.textPrimary.opacity(0.35)), lineWidth: 1)

            // Events.
            for hit in summary.hits {
                let px = x(Double(hit.t))
                switch hit.kind {
                case .matched:
                    let ms = Double(hit.offsetMs ?? 0)
                    let r: CGFloat = 3.5
                    let dot = Path(ellipseIn: CGRect(x: px - r, y: y(ms) - r, width: r * 2, height: r * 2))
                    context.fill(dot, with: .color(Color.accuracy(ms: ms)))
                case .missed:
                    let r: CGFloat = 3
                    let ring = Path(ellipseIn: CGRect(x: px - r, y: mid - r, width: r * 2, height: r * 2))
                    context.stroke(ring, with: .color(Palette.textSecondary.opacity(0.7)), lineWidth: 1)
                case .extra:
                    var tick = Path()
                    tick.move(to: CGPoint(x: px, y: 4))
                    tick.addLine(to: CGPoint(x: px, y: 10))
                    context.stroke(tick, with: .color(Palette.textSecondary.opacity(0.5)), lineWidth: 1.5)
                }
            }
        }
        .frame(height: height)
        .overlay(alignment: .topLeading) {
            Eyebrow("LATE", color: Palette.late).padding(.leading, 10).padding(.top, 8)
        }
        .overlay(alignment: .bottomLeading) {
            Eyebrow("EARLY", color: Palette.early).padding(.leading, 10).padding(.bottom, 8)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timing over the session")
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        let c = summary.counts
        return "\(c.matched) hits, \(c.missed) missed, \(c.extra) extra"
    }
}

#Preview {
    ZStack {
        Palette.background.ignoresSafeArea()
        VStack(spacing: 20) {
            SessionStripView(summary: PreviewFixtures.rushing)
            SessionStripView(summary: PreviewFixtures.dropout)
        }
        .padding()
    }
}

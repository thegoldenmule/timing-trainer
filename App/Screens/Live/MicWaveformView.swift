import SessionKit
import SwiftUI

/// A basic scrolling waveform of the mic input: the last few seconds of peak
/// levels, newest on the right, mirrored around a centre line and filled with
/// the brand gradient. Shows what the mic hears, including the click.
struct MicWaveformView: View {
    let meter: MicLevelMeter?

    /// Seconds of history across the width.
    var seconds: Double = 3

    var body: some View {
        TimelineView(.animation) { timeline in
            // Capturing the frame date makes the Canvas redraw every frame.
            Canvas { [date = timeline.date] context, size in
                _ = date
                draw(in: &context, size: size)
            }
        }
        .frame(height: 56)
        .accessibilityHidden(true)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let midY = size.height / 2
        var baseline = Path()
        baseline.move(to: CGPoint(x: 0, y: midY))
        baseline.addLine(to: CGPoint(x: size.width, y: midY))
        context.stroke(baseline, with: .color(Palette.textSecondary.opacity(0.25)), lineWidth: 1)

        guard let meter else { return }
        let slots = max(1, Int(seconds / meter.bucketSeconds))
        let levels = meter.snapshot(maxCount: slots)
        guard !levels.isEmpty else { return }

        // Bars are drawn right-aligned so the newest level sits at the right edge.
        let step = size.width / CGFloat(slots)
        let barWidth = max(1, step * 0.7)
        let startX = size.width - CGFloat(levels.count) * step
        var bars = Path()
        for (i, level) in levels.enumerated() {
            // Square-root scale so quiet pad hits still show.
            let h = max(1, CGFloat(level.squareRoot()) * (size.height / 2))
            let x = startX + CGFloat(i) * step
            bars.addRect(CGRect(x: x, y: midY - h, width: barWidth, height: h * 2))
        }
        context.fill(bars, with: .linearGradient(Gradient(colors: Palette.brandColors),
                                                 startPoint: CGPoint(x: 0, y: midY),
                                                 endPoint: CGPoint(x: size.width, y: midY)))
    }
}

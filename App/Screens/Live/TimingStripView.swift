import SessionKit
import SwiftUI
import TimingCore

/// Horizontal strip: center line = on the beat. Each hit drops a dot left
/// (early) or right (late), colored by accuracy, fading out over a few seconds.
struct TimingStripView: View {
    let reader: LiveFeedReader
    let clock: BeatClock

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// ± range shown, in ms: 100 ms or a quarter of a beat, whichever is smaller.
    private var rangeMs: Double { min(100, clock.beatMs * 0.25) }

    var body: some View {
        VStack(spacing: 10) {
            TimelineView(.animation) { _ in
                // Captured by the Canvas so it changes, and redraws, every frame.
                let now = HostClock.now
                Canvas { context, size in
                    let hits = reader.update(now: now, ticksPerSecond: clock.live.hostTicksPerSecond)
                    drawTrack(in: &context, size: size)
                    for hit in hits {
                        drawDot(hit, now: now, in: &context, size: size)
                    }
                }
            }
            .frame(height: 64)

            HStack {
                Eyebrow("EARLY", color: Palette.early)
                Spacer()
                Eyebrow("LATE", color: Palette.late)
            }
        }
        .accessibilityHidden(true)
    }

    private func drawTrack(in context: inout GraphicsContext, size: CGSize) {
        let midY = size.height / 2
        var track = Path()
        track.move(to: CGPoint(x: 0, y: midY))
        track.addLine(to: CGPoint(x: size.width, y: midY))
        context.stroke(track, with: .color(Palette.surfaceRaised), style: StrokeStyle(lineWidth: 4, lineCap: .round))

        var center = Path()
        center.move(to: CGPoint(x: size.width / 2, y: 4))
        center.addLine(to: CGPoint(x: size.width / 2, y: size.height - 4))
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: Palette.green.opacity(0.7), radius: 8))
            layer.stroke(center, with: .color(Palette.green), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }
    }

    private func drawDot(_ hit: LiveHit, now: UInt64, in context: inout GraphicsContext, size: CGSize) {
        let age = max(0, HostClock.seconds(from: hit.hostTime, to: now, ticksPerSecond: clock.live.hostTicksPerSecond))
        let opacity = max(0, 1 - age / reader.window)
        guard opacity > 0 else { return }

        let normalized = max(-1, min(1, Double(hit.offsetMs) / rangeMs))
        let halfWidth = size.width / 2 - 12
        let x = size.width / 2 + normalized * halfWidth
        // Small vertical spread so stacked dots stay visible.
        let jitter = Double(((hit.beatIndex * 37) % 7 + 7) % 7 - 3) * 4
        let y = size.height / 2 + jitter

        // Pop in over the first 150 ms with a little overshoot.
        let t = min(1, age / 0.15)
        let scale = reduceMotion ? 1 : t + 0.35 * sin(t * .pi)
        let r = 9 * scale

        let color = Color(band: hit.band)
        let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
        context.drawLayer { layer in
            layer.opacity = opacity
            layer.addFilter(.shadow(color: color.opacity(0.7), radius: 10))
            layer.fill(Path(ellipseIn: rect), with: .color(color))
        }
    }
}

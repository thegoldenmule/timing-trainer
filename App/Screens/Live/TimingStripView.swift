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

            scale

            HStack {
                Eyebrow("EARLY", color: Palette.early)
                Spacer()
                Text("MS").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.textSecondary)
                Spacer()
                Eyebrow("LATE", color: Palette.late)
            }
        }
        .accessibilityHidden(true)
    }

    /// Round numbers that fit the range: 25 ms apart, or 50 when there's room for ±100.
    private var marks: [Int] {
        let step = rangeMs >= 100 ? 50 : 25
        let n = Int(rangeMs) / step
        return (-n...n).map { $0 * step }
    }

    private func x(ms: Double, width: Double) -> Double {
        width / 2 + max(-1, min(1, ms / rangeMs)) * (width / 2 - 12)
    }

    private var scale: some View {
        GeometryReader { geo in
            ForEach(marks, id: \.self) { ms in
                Text(ms > 0 ? "+\(ms)" : ms < 0 ? "\u{2212}\(-ms)" : "0")
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundStyle(ms == 0 ? Palette.green : Palette.textSecondary)
                    .fixedSize()
                    .position(x: x(ms: Double(ms), width: geo.size.width), y: 8)
            }
        }
        .frame(height: 16)
    }

    private func drawTrack(in context: inout GraphicsContext, size: CGSize) {
        let midY = size.height / 2
        var track = Path()
        track.move(to: CGPoint(x: 0, y: midY))
        track.addLine(to: CGPoint(x: size.width, y: midY))
        context.stroke(track, with: .color(Palette.surfaceRaised), style: StrokeStyle(lineWidth: 4, lineCap: .round))

        for ms in marks where ms != 0 {
            let tickX = x(ms: Double(ms), width: size.width)
            var tick = Path()
            tick.move(to: CGPoint(x: tickX, y: midY - 14))
            tick.addLine(to: CGPoint(x: tickX, y: midY + 14))
            context.stroke(tick, with: .color(Palette.textSecondary.opacity(0.6)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }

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

        let x = x(ms: Double(hit.offsetMs), width: size.width)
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

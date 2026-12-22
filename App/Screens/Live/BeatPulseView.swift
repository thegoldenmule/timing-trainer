import SessionKit
import SwiftUI

/// A circle that flashes on each click. In Dropout mode, silent beats show only
/// a faint ghost outline where the beat is.
struct BeatPulseView: View {
    let clock: BeatClock
    var size: CGFloat = 180

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation) { _ in
            // Captured by the Canvas so it changes, and redraws, every frame.
            let now = HostClock.now
            Canvas { context, canvasSize in
                draw(in: &context, size: canvasSize, beat: clock.beat(atHost: now))
            }
        }
        .frame(width: size * 1.5, height: size * 1.5)
        .accessibilityHidden(true)
    }

    private func draw(in context: inout GraphicsContext, size canvasSize: CGSize, beat: Double) {
        let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        let base = size / 2

        // Resting ring, always visible so the drummer knows where to look.
        let ring = Path(ellipseIn: CGRect(x: center.x - base, y: center.y - base, width: base * 2, height: base * 2))
        context.stroke(ring, with: .color(Palette.surfaceRaised), lineWidth: 2)

        guard clock.hasStarted(beat: beat) else { return }

        let phase = beat - beat.rounded(.down)
        let intensity = exp(-phase * 7)            // 1 on the beat, dropout through it
        let accent = clock.isDownbeat(beat: beat)

        if clock.isAudible(beat: beat) {
            let grow = reduceMotion ? 0 : 0.25 * intensity * (accent ? 1.3 : 1)
            let r = base * (0.82 + grow)
            let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            let gradient = Gradient(colors: Palette.brandColors)
            context.drawLayer { layer in
                layer.opacity = 0.35 + 0.65 * intensity
                layer.addFilter(.shadow(color: Palette.teal.opacity(0.6 * intensity), radius: 30 * intensity))
                layer.fill(
                    Path(ellipseIn: rect),
                    with: .linearGradient(gradient, startPoint: CGPoint(x: rect.minX, y: rect.midY),
                                          endPoint: CGPoint(x: rect.maxX, y: rect.midY))
                )
            }
        } else {
            // Ghost: the beat still happens, but there's no click.
            let r = base * 0.82
            let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            context.stroke(Path(ellipseIn: rect),
                           with: .color(Palette.textSecondary.opacity(0.15 + 0.15 * intensity)),
                           style: StrokeStyle(lineWidth: 3, dash: [6, 6]))
        }
    }
}

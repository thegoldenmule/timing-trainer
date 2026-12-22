import SessionKit
import SwiftUI
import TimingCore

/// Shows whether calibration still holds: a tiny strip with a dot where the mic
/// heard the app's last click relative to calibration, and one short label.
struct ClickCheckView: View {
    let feed: ClickCheckFeed
    let ticksPerSecond: Double

    /// ± range of the strip, in ms.
    private let rangeMs = 5.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            let now = HostClock.now
            let snap = feed.snapshot()
            let color = color(snap.status)
            HStack(spacing: 10) {
                Canvas { context, size in
                    draw(in: &context, size: size, latest: snap.latest, color: color,
                         age: now > snap.hostTime ? Double(now - snap.hostTime) / ticksPerSecond : 0)
                }
                .frame(width: 72, height: 20)
                Eyebrow(label(snap.status), color: color)
                    .monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label(snap.status))
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, latest: ClickCheck?, color: Color, age: Double) {
        let midY = size.height / 2
        var track = Path()
        track.move(to: CGPoint(x: 0, y: midY))
        track.addLine(to: CGPoint(x: size.width, y: midY))
        context.stroke(track, with: .color(Palette.surfaceRaised), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        var center = Path()
        center.move(to: CGPoint(x: size.width / 2, y: 3))
        center.addLine(to: CGPoint(x: size.width / 2, y: size.height - 3))
        context.stroke(center, with: .color(Palette.textSecondary), lineWidth: 1.5)

        // Bright when a click comes in, then settles.
        guard let ms = latest?.offsetMs else { return }
        let r = 4.5
        let x = size.width / 2 + max(-1, min(1, Double(ms) / rangeMs)) * (size.width / 2 - r)
        context.opacity = 0.4 + 0.6 * exp(-age * 5)
        context.addFilter(.shadow(color: color.opacity(0.7), radius: 5))
        context.fill(Path(ellipseIn: CGRect(x: x - r, y: midY - r, width: 2 * r, height: 2 * r)), with: .color(color))
    }

    private func label(_ status: ClickStatus) -> String {
        switch status {
        case .waiting: "CLICK"
        case .good(let ms): "CLICK \(Self.tenths(ms))"
        case .shifted(let ms): "CLICK OFF \(Self.tenths(ms))"
        case .louder: "CLICK LOUDER"
        case .quieter: "CLICK QUIETER"
        case .notHeard: "CLICK NOT HEARD"
        }
    }

    private func color(_ status: ClickStatus) -> Color {
        switch status {
        case .waiting: Palette.textSecondary
        case .good: Palette.green
        case .louder, .quieter: Palette.amber
        case .shifted: Palette.orange
        case .notHeard: Palette.red
        }
    }

    /// "+0.1 ms", with a true minus sign and no signed zero.
    private static func tenths(_ ms: Double) -> String {
        let r = (ms * 10).rounded() / 10
        let sign = r > 0 ? "+" : (r < 0 ? "\u{2212}" : "")
        return sign + String(format: "%.1f ms", abs(r))
    }
}

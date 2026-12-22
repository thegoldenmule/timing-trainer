import SessionKit
import SwiftUI
import TimingCore

/// Legend for the waveform that doubles as the click check: which color is the
/// app's own click and which is the drummer, and whether the click is lined up.
struct ClickCheckView: View {
    let feed: ClickCheckFeed
    let ticksPerSecond: Double

    static let clickColor = Palette.purple
    static let hitColor = Palette.greenSoft

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            let now = HostClock.now
            let snap = feed.snapshot()
            let age = now > snap.hostTime ? Double(now - snap.hostTime) / ticksPerSecond : 0
            let adjusting = isLiningUp(snap.status, now: now)
            HStack(spacing: 20) {
                // Flashes each time the app picks out its own click; spins while it lines up to it.
                key(label(snap, adjusting: adjusting), spin: adjusting ? now : nil, color: snap.status == .notHeard ? Palette.red : Self.clickColor,
                    flash: snap.latest?.result == .heard ? exp(-age * 6) : 0)
                key("YOU", spin: nil, color: Self.hitColor, flash: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label(snap, adjusting: adjusting))
        }
    }

    /// Finding the click at the start, or lining up to it again (shown long enough to notice).
    private func isLiningUp(_ status: ClickStatus, now: UInt64) -> Bool {
        if status == .waiting { return true }
        guard status == .synced, let at = feed.lastRelearn else { return false }
        return now <= at || Double(now - at) / ticksPerSecond < 1.5
    }

    private func key(_ text: String, spin: UInt64?, color: Color, flash: Double) -> some View {
        HStack(spacing: 8) {
            ZStack {
                if let spin {
                    Circle()
                        .trim(from: 0, to: 0.7)
                        .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees((Double(spin) / ticksPerSecond).truncatingRemainder(dividingBy: 1) * 360))
                        .glow(color, radius: 8, opacity: 0.8)
                } else {
                    Circle()
                        .fill(color)
                        .frame(width: 9, height: 9)
                        .scaleEffect(1 + 0.6 * flash)
                        .glow(color, radius: 8, opacity: 0.8 * flash)
                }
            }
            .frame(width: 18, height: 18)
            Eyebrow(text, color: color).monospacedDigit()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(color.opacity(spin == nil ? 0 : 0.25)))
    }

    private func label(_ snap: (latest: ClickCheck?, hostTime: UInt64, status: ClickStatus, offsetMs: Double), adjusting: Bool) -> String {
        if adjusting { return "CALIBRATING" }
        return switch snap.status {
        case .waiting: "CALIBRATING"
        case .synced: "CLICK \u{00B7} \(OffsetText.string(ms: snap.offsetMs))"
        case .notHeard: "CAN\u{2019}T HEAR CLICK"
        }
    }
}

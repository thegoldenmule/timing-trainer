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
            HStack(spacing: 20) {
                // Flashes each time the app picks out its own click.
                key(label(snap), color: snap.status == .notHeard ? Palette.red : Self.clickColor,
                    flash: snap.latest?.result == .heard ? exp(-age * 6) : 0)
                key("YOU", color: Self.hitColor, flash: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label(snap))
        }
    }

    private func key(_ text: String, color: Color, flash: Double) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 9, height: 9)
                .scaleEffect(1 + 0.6 * flash)
                .glow(color, radius: 8, opacity: 0.8 * flash)
            Eyebrow(text, color: color).monospacedDigit()
        }
    }

    private func label(_ snap: (latest: ClickCheck?, hostTime: UInt64, status: ClickStatus, offsetMs: Double)) -> String {
        switch snap.status {
        case .waiting: "FINDING CLICK"
        case .synced: "CLICK \u{00B7} \(OffsetText.string(ms: snap.offsetMs))"
        case .notHeard: "CAN\u{2019}T HEAR CLICK"
        }
    }
}

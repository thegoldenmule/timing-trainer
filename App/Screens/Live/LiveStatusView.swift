import SessionKit
import SwiftUI
import TimingCore

/// One big rolling number, the average of the last few hits (or the count-in), with a one-word eyebrow above it.
struct LiveStatusView: View {
    let clock: BeatClock
    let mode: TestMode

    @State private var throttle = Throttle()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            let beat = clock.beat(atHost: HostClock.now)
            content(beat: beat)
        }
    }

    @ViewBuilder
    private func content(beat: Double) -> some View {
        let feed = clock.live.feed
        VStack(spacing: 8) {
            if !clock.hasStarted(beat: beat) || clock.isCountIn(beat: beat) {
                Eyebrow("GET READY")
                let remaining = clock.hasStarted(beat: beat) ? Int((-beat).rounded(.up)) : clock.live.countInBeats
                Text("\(max(1, remaining))")
                    .font(.stat(120))
                    .brandGradientFill()
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.pop, value: remaining)
            } else {
                // No number unless someone is playing: stray sounds aren't a performance.
                let playing = feed.isPlaying(now: HostClock.now, beatTicks: clock.beatMs / 1000 * clock.live.hostTicksPerSecond)
                let mean = playing ? throttle.value(feed.runningMeanMs, count: feed.hitCount) : nil
                Eyebrow(eyebrow(beat: beat, mean: mean), color: eyebrowColor(mean: mean))
                Text(mean.map { OffsetText.string(ms: $0) } ?? "\u{2013}")
                    .font(.stat(96))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .foregroundStyle(mean.map { Color.accuracy(ms: $0) } ?? Palette.textSecondary)
                    .contentTransition(.numericText(value: mean ?? 0))
                    .animation(.snappy(duration: 0.2), value: mean)
                    .glow(mean.map { Color.accuracy(ms: $0) } ?? .clear, radius: 18, opacity: 0.4)
                Eyebrow("LAST 8 HITS").opacity(mean == nil ? 0 : 1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var verdictThresholdMs: Double { max(8, clock.beatMs * 0.015) }

    private func eyebrow(beat: Double, mean: Double?) -> String {
        if mode == .dropout, let stage = clock.live.stageLabel(Int(beat.rounded(.down))) {
            return stage
        }
        guard let mean else { return "LISTENING" }
        if mean < -verdictThresholdMs { return "RUSHING" }
        if mean > verdictThresholdMs { return "DRAGGING" }
        return "LOCKED IN"
    }

    private func eyebrowColor(mean: Double?) -> Color {
        guard let mean else { return Palette.textSecondary }
        if mean < -verdictThresholdMs { return Palette.early }
        if mean > verdictThresholdMs { return Palette.late }
        return Palette.green
    }
}

/// Updates the shown number at most every 250 ms so it's readable mid-groove,
/// and hides it until there are a few hits.
private final class Throttle {
    private var shown: Double?
    private var lastUpdate = Date.distantPast

    func value(_ latest: Double?, count: Int, minHits: Int = 4) -> Double? {
        guard count >= minHits, let latest else { return nil }
        let now = Date()
        if shown == nil || now.timeIntervalSince(lastUpdate) >= 0.25 {
            shown = latest
            lastUpdate = now
        }
        return shown
    }
}

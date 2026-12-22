import SessionKit
import SwiftUI

/// The live session: beat pulse, mic waveform, click check, timing strip, one big number,
/// and a stop button. Sessions only end when the user taps Stop.
struct LiveView: View {
    let live: LiveSession
    let mode: TestMode
    let onStop: () -> Void

    @State private var reader: LiveFeedReader

    init(live: LiveSession, mode: TestMode, onStop: @escaping () -> Void) {
        self.live = live
        self.mode = mode
        self.onStop = onStop
        _reader = State(initialValue: LiveFeedReader(feed: live.feed))
    }

    private var clock: BeatClock { BeatClock(live: live) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Eyebrow("\(Int(live.grid.bpm)) BPM · \(mode.title)")
                Spacer()
            }
            .padding(.horizontal, 20)
            .frame(minHeight: 44)

            Spacer(minLength: 12)
            LiveStatusView(clock: clock, mode: mode)
            Spacer(minLength: 12)
            BeatPulseView(clock: clock)
            Spacer(minLength: 12)
            MicWaveformView(meter: live.mic)
                .padding(.horizontal, 24)
            if let checks = live.clickChecks {
                ClickCheckView(feed: checks, ticksPerSecond: live.hostTicksPerSecond)
                    .padding(.top, 8)
            }
            Spacer(minLength: 12)
            TimingStripView(reader: reader, clock: clock)
                .padding(.horizontal, 24)
            Spacer(minLength: 24)
            StopButton(action: onStop)
                .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A big, obvious stop button: a rounded square glyph in a glowing ring.
private struct StopButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .stroke(Palette.textSecondary.opacity(0.5), lineWidth: 2)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Palette.textPrimary)
                    .frame(width: 26, height: 26)
            }
            .frame(width: 76, height: 76)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Stop")
    }
}

#Preview {
    ZStack {
        Palette.background.ignoresSafeArea()
        let feed = PreviewHitFeed()
        let live = PreviewSessionEngine.makeLiveSession(config: .init(bpm: 100, mode: .dropout), feed: feed)
        LiveView(live: live, mode: .dropout) {}
            .onAppear { PreviewSessionEngine.perform(live: live, mode: .dropout, feed: feed) }
    }
}

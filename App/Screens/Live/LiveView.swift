import SessionKit
import SwiftUI

/// The live session: beat pulse, timing strip, one big number. Tap anywhere to stop.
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
                Button(action: onStop) {
                    Image(systemName: "xmark")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Palette.textSecondary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Stop")
            }
            .padding(.horizontal, 20)

            Spacer(minLength: 12)
            LiveStatusView(clock: clock, mode: mode)
            Spacer(minLength: 12)
            BeatPulseView(clock: clock)
            Spacer(minLength: 12)
            TimingStripView(reader: reader, clock: clock)
                .padding(.horizontal, 24)
            Spacer(minLength: 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(perform: onStop)
        .accessibilityAction(named: "Stop", onStop)
    }
}

#Preview {
    ZStack {
        Palette.background.ignoresSafeArea()
        let feed = PreviewHitFeed()
        let live = PreviewSessionEngine.makeLiveSession(config: .init(bpm: 100, mode: .fading), feed: feed)
        LiveView(live: live, mode: .fading) {}
            .onAppear { PreviewSessionEngine.perform(live: live, mode: .fading, feed: feed) }
    }
}

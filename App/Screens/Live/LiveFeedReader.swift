import SessionKit

/// Keeps the hits seen in the last few seconds for the timing strip. Drained
/// once per frame by the strip's TimelineView; deliberately not observable so
/// SwiftUI doesn't re-diff views on every hit.
final class LiveFeedReader {
    let feed: any LiveHitFeed
    let window: Double
    private(set) var recent: [LiveHit] = []

    init(feed: any LiveHitFeed, window: Double = 4) {
        self.feed = feed
        self.window = window
    }

    /// Pulls new hits and drops ones older than `window` seconds.
    func update(now: UInt64, ticksPerSecond: Double) -> [LiveHit] {
        recent.append(contentsOf: feed.drain())
        let cutoff = window * ticksPerSecond
        recent.removeAll { hit in
            now > hit.hostTime && Double(now - hit.hostTime) > cutoff
        }
        return recent
    }
}

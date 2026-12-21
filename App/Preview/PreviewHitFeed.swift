import Foundation
import SessionKit

/// Lock-guarded `LiveHitFeed` for previews and the fake engine.
/// The real one is SessionKit's `HitRingBuffer` (Stream F).
final class PreviewHitFeed: LiveHitFeed, @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [LiveHit] = []
    private var sum: Double = 0
    private var count = 0

    func push(_ hit: LiveHit) {
        lock.lock(); defer { lock.unlock() }
        pending.append(hit)
        sum += Double(hit.offsetMs)
        count += 1
    }

    func drain() -> [LiveHit] {
        lock.lock(); defer { lock.unlock() }
        let out = pending
        pending.removeAll(keepingCapacity: true)
        return out
    }

    var runningMeanMs: Double? {
        lock.lock(); defer { lock.unlock() }
        return count == 0 ? nil : sum / Double(count)
    }

    var hitCount: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }
}

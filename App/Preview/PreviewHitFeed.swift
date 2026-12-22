import Foundation
import SessionKit

/// Lock-guarded `LiveHitFeed` for previews and the fake engine.
/// The real one is SessionKit's `HitRingBuffer` (Stream F).
final class PreviewHitFeed: LiveHitFeed, @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [LiveHit] = []
    private var recent: [Double] = []
    private var count = 0
    private var times: [UInt64] = []

    func push(_ hit: LiveHit) {
        lock.lock(); defer { lock.unlock() }
        pending.append(hit)
        recent = (recent + [Double(hit.offsetMs)]).suffix(8)
        count += 1
        times = (times + [hit.hostTime]).suffix(4)
    }

    func drain() -> [LiveHit] {
        lock.lock(); defer { lock.unlock() }
        let out = pending
        pending.removeAll(keepingCapacity: true)
        return out
    }

    var runningMeanMs: Double? {
        lock.lock(); defer { lock.unlock() }
        return recent.isEmpty ? nil : recent.reduce(0, +) / Double(recent.count)
    }

    var recentHitTimes: [UInt64] {
        lock.lock(); defer { lock.unlock() }
        return times
    }

    var hitCount: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }
}

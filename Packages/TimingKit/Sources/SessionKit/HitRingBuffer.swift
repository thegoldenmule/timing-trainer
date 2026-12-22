import Foundation
import TimingCore

/// Fixed-capacity, lock-protected feed of live hits. One writer (the matching
/// worker), one reader (the Live screen, once per frame). The critical
/// sections only copy a few structs, so neither side stalls. On overflow the
/// oldest unread hits are dropped.
public final class HitRingBuffer: LiveHitFeed, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [LiveHit?]
    private var writeIndex = 0   // total written
    private var readIndex = 0    // total drained
    private var meanMs: Double?
    private var count = 0
    private var lastTimes: [UInt64] = []

    public let capacity: Int

    public init(capacity: Int = 256) {
        precondition(capacity > 0)
        self.capacity = capacity
        storage = Array(repeating: nil, count: capacity)
    }

    public func push(_ hit: LiveHit) {
        lock.withLock {
            storage[writeIndex % capacity] = hit
            writeIndex += 1
            lastTimes.append(hit.hostTime)
            if lastTimes.count > 4 { lastTimes.removeFirst() }
            if writeIndex - readIndex > capacity { readIndex = writeIndex - capacity }
        }
    }

    /// Sets the running stats. Kept apart from `push` because the live matcher
    /// can revise earlier matches, so they aren't a sum over the pushed hits.
    public func setRunning(meanMs: Double?, count: Int) {
        lock.withLock {
            self.meanMs = meanMs
            self.count = count
        }
    }

    public func drain() -> [LiveHit] {
        lock.withLock {
            guard readIndex < writeIndex else { return [] }
            var out: [LiveHit] = []
            out.reserveCapacity(writeIndex - readIndex)
            for i in readIndex..<writeIndex {
                if let h = storage[i % capacity] { out.append(h) }
            }
            readIndex = writeIndex
            return out
        }
    }

    public var runningMeanMs: Double? {
        lock.withLock { meanMs }
    }

    public var recentHitTimes: [UInt64] { lock.withLock { lastTimes } }

    public var hitCount: Int { lock.withLock { count } }

    /// Hits dropped because the reader fell behind.
    public var unreadCount: Int { lock.withLock { writeIndex - readIndex } }
}

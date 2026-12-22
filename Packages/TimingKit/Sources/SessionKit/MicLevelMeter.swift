import Foundation

/// Rolling peak levels of the mic input for the live waveform.
///
/// The audio side pushes samples (off the real-time thread); the UI reads a
/// snapshot each frame. One value per bucket (5 ms by default), linear peak
/// amplitude 0...1, newest last. Fixed capacity, so memory never grows.
public final class MicLevelMeter: @unchecked Sendable {
    public let bucketSeconds: Double
    public let capacity: Int

    /// What made a stretch of sound, so the waveform can tell them apart.
    public enum Source: UInt8, Sendable { case room, click, hit }

    private let lock = NSLock()
    private var ring: [Float]
    private var sources: [Source]
    private var clickStarts: [Bool]
    private var total = 0                 // buckets finished
    private var firstFrame = 0.0          // input frame of bucket 0
    private var writeIndex = 0
    private var count = 0
    private var framesPerBucket: Int
    private var partialPeak: Float = 0
    private var partialFrames = 0

    public init(sampleRate: Double, bucketSeconds: Double = 0.005, capacity: Int = 1200) {
        self.bucketSeconds = bucketSeconds
        self.capacity = max(1, capacity)
        framesPerBucket = max(1, Int((sampleRate * bucketSeconds).rounded()))
        ring = [Float](repeating: 0, count: max(1, capacity))
        sources = [Source](repeating: .room, count: max(1, capacity))
        clickStarts = [Bool](repeating: false, count: max(1, capacity))
    }

    /// Adds raw mic samples. Not for the real-time audio thread (takes a lock).
    /// `startFrame` is the input frame of the first sample, for `mark`.
    public func push(_ samples: UnsafeBufferPointer<Float>, startFrame: Double? = nil) {
        lock.withLock {
            if let startFrame { firstFrame = startFrame - Double(total * framesPerBucket + partialFrames) }
            for x in samples {
                let a = abs(x)
                if a > partialPeak { partialPeak = a }
                partialFrames += 1
                if partialFrames >= framesPerBucket {
                    appendLocked(min(1, partialPeak))
                    partialPeak = 0
                    partialFrames = 0
                }
            }
        }
    }

    /// Adds one finished bucket (used by the simulated engine).
    public func appendBucket(_ peak: Float, source: Source = .room, clickStart: Bool = false) {
        lock.withLock { appendLocked(min(1, max(0, peak)), source, clickStart) }
    }

    /// Labels sound already pushed, from input frame `frame` on. A hit wins over a click.
    public func mark(_ source: Source, atFrame frame: Double, frames: Int) {
        lock.withLock {
            let first = Int(((frame - firstFrame) / Double(framesPerBucket)).rounded(.down))
            let last = Int(((frame + Double(frames) - firstFrame) / Double(framesPerBucket)).rounded(.down))
            if source == .click, first >= total - count, first < total { clickStarts[first % capacity] = true }
            for b in max(first, total - count)..<max(first, total - count, min(last + 1, total)) {
                let i = b % capacity
                if source.rawValue > sources[i].rawValue { sources[i] = source }
            }
        }
    }

    /// Like `snapshot(maxCount:)`, with what made each bucket and where clicks
    /// start (kept even when a hit covers the click).
    public func labelledSnapshot(maxCount: Int) -> [(level: Float, source: Source, clickStart: Bool)] {
        lock.withLock {
            let n = min(maxCount, count)
            return (0..<n).map { k in
                let i = (writeIndex - n + k + capacity) % capacity
                return (ring[i], sources[i], clickStarts[i])
            }
        }
    }

    /// The most recent `maxCount` buckets, oldest first.
    public func snapshot(maxCount: Int) -> [Float] {
        lock.withLock {
            let n = min(maxCount, count)
            var out = [Float]()
            out.reserveCapacity(n)
            var i = (writeIndex - n + capacity) % capacity
            for _ in 0..<n {
                out.append(ring[i])
                i = (i + 1) % capacity
            }
            return out
        }
    }

    private func appendLocked(_ v: Float, _ source: Source = .room, _ clickStart: Bool = false) {
        ring[writeIndex] = v
        sources[writeIndex] = source
        clickStarts[writeIndex] = clickStart
        total += 1
        writeIndex = (writeIndex + 1) % capacity
        count = min(count + 1, capacity)
    }
}

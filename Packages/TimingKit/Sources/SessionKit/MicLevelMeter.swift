import Foundation

/// Rolling peak levels of the mic input for the live waveform.
///
/// The audio side pushes samples (off the real-time thread); the UI reads a
/// snapshot each frame. One value per bucket (5 ms by default), linear peak
/// amplitude 0...1, newest last. Fixed capacity, so memory never grows.
public final class MicLevelMeter: @unchecked Sendable {
    public let bucketSeconds: Double
    public let capacity: Int

    private let lock = NSLock()
    private var ring: [Float]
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
    }

    /// Adds raw mic samples. Not for the real-time audio thread (takes a lock).
    public func push(_ samples: UnsafeBufferPointer<Float>) {
        lock.withLock {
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
    public func appendBucket(_ peak: Float) {
        lock.withLock { appendLocked(min(1, max(0, peak))) }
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

    private func appendLocked(_ v: Float) {
        ring[writeIndex] = v
        writeIndex = (writeIndex + 1) % capacity
        count = min(count + 1, capacity)
    }
}

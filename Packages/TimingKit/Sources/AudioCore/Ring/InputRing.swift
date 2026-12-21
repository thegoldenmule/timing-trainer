import Atomics
import Foundation

/// Metadata for one block of input frames, as delivered by the audio callback.
public struct BlockMeta: Hashable, Sendable {
    /// The input node's sample counter for the block's first frame.
    public var inputSampleTime: Double
    /// Host-clock ticks for the block's first frame.
    public var hostTime: UInt64
    public var frames: Int
    public init(inputSampleTime: Double, hostTime: UInt64, frames: Int) {
        self.inputSampleTime = inputSampleTime
        self.hostTime = hostTime
        self.frames = frames
    }
}

/// Single-producer / single-consumer ring of mono Float input frames plus a
/// parallel ring of block metadata.
///
/// The producer side (`write`) is safe to call on the real-time audio thread:
/// no allocation, no locks, no reference counting beyond what the caller
/// already holds. Storage is allocated once in `init`. If either ring is full
/// the whole block is dropped and `overrunCount` is incremented; the consumer
/// treats that as a discontinuity.
public final class InputRing: @unchecked Sendable {
    public let capacity: Int        // frames, power of two
    public let metaCapacity: Int    // blocks, power of two
    private let samples: UnsafeMutablePointer<Float>
    private let metas: UnsafeMutablePointer<BlockMeta>
    private let sampleMask: Int
    private let metaMask: Int

    // Monotonic counters (never wrapped); index = counter & mask.
    private let sampleWrite = UnsafeAtomic<Int>.create(0)
    private let sampleRead = UnsafeAtomic<Int>.create(0)
    private let metaWrite = UnsafeAtomic<Int>.create(0)
    private let metaRead = UnsafeAtomic<Int>.create(0)
    private let overruns = UnsafeAtomic<Int>.create(0)

    public init(capacityFrames: Int = 131_072, metaCapacity: Int = 1024) {
        precondition(capacityFrames > 0 && capacityFrames & (capacityFrames - 1) == 0, "capacity must be a power of two")
        precondition(metaCapacity > 0 && metaCapacity & (metaCapacity - 1) == 0, "metaCapacity must be a power of two")
        capacity = capacityFrames
        self.metaCapacity = metaCapacity
        sampleMask = capacityFrames - 1
        metaMask = metaCapacity - 1
        samples = .allocate(capacity: capacityFrames)
        samples.initialize(repeating: 0, count: capacityFrames)
        metas = .allocate(capacity: metaCapacity)
        metas.initialize(repeating: BlockMeta(inputSampleTime: 0, hostTime: 0, frames: 0), count: metaCapacity)
    }

    deinit {
        samples.deallocate()
        metas.deallocate()
        sampleWrite.destroy(); sampleRead.destroy()
        metaWrite.destroy(); metaRead.destroy()
        overruns.destroy()
    }

    /// Number of blocks dropped because the consumer fell behind.
    public var overrunCount: Int { overruns.load(ordering: .relaxed) }

    // MARK: Producer (real-time safe)

    /// Copies `count` frames and their timestamp in. Returns false (and counts
    /// an overrun) if there isn't room.
    @discardableResult
    public func write(frames: UnsafePointer<Float>, count: Int, inputSampleTime: Double, hostTime: UInt64) -> Bool {
        let sw = sampleWrite.load(ordering: .relaxed)
        let sr = sampleRead.load(ordering: .acquiring)
        let mw = metaWrite.load(ordering: .relaxed)
        let mr = metaRead.load(ordering: .acquiring)
        guard count <= capacity - (sw - sr), mw - mr < metaCapacity else {
            overruns.wrappingIncrement(ordering: .relaxed)
            return false
        }
        let start = sw & sampleMask
        let first = min(count, capacity - start)
        (samples + start).update(from: frames, count: first)
        if first < count { samples.update(from: frames + first, count: count - first) }
        metas[mw & metaMask] = BlockMeta(inputSampleTime: inputSampleTime, hostTime: hostTime, frames: count)
        sampleWrite.store(sw + count, ordering: .releasing)
        metaWrite.store(mw + 1, ordering: .releasing)
        return true
    }

    // MARK: Consumer

    /// Frames of the next block, without consuming it.
    public func peekNextBlock() -> BlockMeta? {
        let mr = metaRead.load(ordering: .relaxed)
        guard mr < metaWrite.load(ordering: .acquiring) else { return nil }
        return metas[mr & metaMask]
    }

    /// Copies the next whole block into `buffer` (which must hold at least the
    /// block's frames) and consumes it. Returns nil when empty.
    public func readBlock(into buffer: UnsafeMutableBufferPointer<Float>) -> BlockMeta? {
        let mr = metaRead.load(ordering: .relaxed)
        guard mr < metaWrite.load(ordering: .acquiring) else { return nil }
        let meta = metas[mr & metaMask]
        precondition(buffer.count >= meta.frames, "read buffer too small for block of \(meta.frames) frames")
        let sr = sampleRead.load(ordering: .relaxed)
        let start = sr & sampleMask
        let first = min(meta.frames, capacity - start)
        buffer.baseAddress!.update(from: samples + start, count: first)
        if first < meta.frames { (buffer.baseAddress! + first).update(from: samples, count: meta.frames - first) }
        sampleRead.store(sr + meta.frames, ordering: .releasing)
        metaRead.store(mr + 1, ordering: .releasing)
        return meta
    }

    /// Convenience for tests and non-real-time callers.
    @discardableResult
    public func write(_ frames: [Float], inputSampleTime: Double, hostTime: UInt64) -> Bool {
        frames.withUnsafeBufferPointer { write(frames: $0.baseAddress!, count: $0.count, inputSampleTime: inputSampleTime, hostTime: hostTime) }
    }
}

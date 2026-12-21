import Foundation

/// A monotonic host clock in ticks. The real engine uses mach ticks; the
/// default here uses `DispatchTime` nanoseconds so it builds on Linux.
public protocol SessionClock: Sendable {
    var now: UInt64 { get }
    var ticksPerSecond: Double { get }
}

public struct SystemSessionClock: SessionClock {
    public init() {}
    public var now: UInt64 { DispatchTime.now().uptimeNanoseconds }
    public var ticksPerSecond: Double { 1e9 }
}

/// A clock that only moves when told to. For tests and accelerated simulation.
public final class ManualSessionClock: SessionClock, @unchecked Sendable {
    private let lock = NSLock()
    private var ticks: UInt64
    public let ticksPerSecond: Double

    public init(start: UInt64 = 1_000_000_000, ticksPerSecond: Double = 1e9) {
        ticks = start
        self.ticksPerSecond = ticksPerSecond
    }

    public var now: UInt64 { lock.withLock { ticks } }

    public func advance(seconds: Double) {
        guard seconds > 0 else { return }
        lock.withLock { ticks &+= UInt64(seconds * ticksPerSecond) }
    }

    /// Moves forward to `target` if it's in the future.
    public func advance(to target: UInt64) {
        lock.withLock { if target > ticks { ticks = target } }
    }
}

/// Converts between session samples and host ticks for one session.
public struct SessionTimeMapping: Hashable, Sendable {
    /// Host ticks at session sample 0.
    public var startHostTime: UInt64
    public var ticksPerSecond: Double
    public var sampleRate: Double

    public init(startHostTime: UInt64, ticksPerSecond: Double, sampleRate: Double) {
        self.startHostTime = startHostTime
        self.ticksPerSecond = ticksPerSecond
        self.sampleRate = sampleRate
    }

    public func hostTime(forSample s: Double) -> UInt64 {
        let ticks = s / sampleRate * ticksPerSecond
        if ticks >= 0 { return startHostTime &+ UInt64(ticks) }
        let back = UInt64(-ticks)
        return back > startHostTime ? 0 : startHostTime - back
    }

    public func sample(forHostTime h: UInt64) -> Double {
        let seconds = h >= startHostTime ? Double(h - startHostTime) / ticksPerSecond
                                         : -Double(startHostTime - h) / ticksPerSecond
        return seconds * sampleRate
    }
}

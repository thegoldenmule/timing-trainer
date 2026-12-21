/// Monotonic host clock (mach_absolute_time on Apple platforms).
public protocol HostClock: Sendable {
    var now: UInt64 { get }
    var ticksPerSecond: Double { get }
}

/// A clock whose time is set by hand. For tests and simulation.
public final class ManualHostClock: HostClock, @unchecked Sendable {
    public var now: UInt64
    public let ticksPerSecond: Double
    public init(now: UInt64 = 1_000_000_000, ticksPerSecond: Double = 1_000_000_000) {
        self.now = now
        self.ticksPerSecond = ticksPerSecond
    }
}

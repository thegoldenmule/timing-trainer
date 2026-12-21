import Darwin

/// Host-clock helpers (mach ticks), shared by the live views and the fake engine.
enum HostClock {
    static var now: UInt64 { mach_absolute_time() }

    static let ticksPerSecond: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        // ticks * numer / denom = nanoseconds
        return 1e9 * Double(info.denom) / Double(info.numer)
    }()

    static func seconds(from start: UInt64, to end: UInt64, ticksPerSecond: Double = HostClock.ticksPerSecond) -> Double {
        if end >= start { return Double(end - start) / ticksPerSecond }
        return -Double(start - end) / ticksPerSecond
    }
}

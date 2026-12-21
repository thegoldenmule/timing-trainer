#if canImport(AVFoundation) && os(iOS)
import Darwin
import AudioCore

/// `mach_absolute_time`, the clock `AVAudioTime` host times use. Same domain as
/// SessionKit's `SystemSessionClock` and the app's live views.
public struct MachHostClock: HostClock {
    public init() {}
    public var now: UInt64 { mach_absolute_time() }
    public var ticksPerSecond: Double { Self.machTicksPerSecond }

    public static let machTicksPerSecond: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return 1e9 * Double(info.denom) / Double(info.numer)
    }()

    /// Host ticks for a duration in seconds.
    public static func ticks(seconds: Double) -> UInt64 { UInt64(max(0, seconds) * machTicksPerSecond) }
}
#endif

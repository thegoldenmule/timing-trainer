import Foundation

/// Requested session settings; the real values come back in `AudioRouteInfo`.
public struct AudioSessionConfig: Hashable, Sendable {
    public var preferredSampleRate = 48_000.0
    public var preferredIOBufferDuration = 0.005
    /// `.measurement` mode turns off AGC / voice processing.
    public var measurementMode = true
    public init() {}
}

public enum RouteChangeReason: String, Hashable, Sendable {
    case newDeviceAvailable, oldDeviceUnavailable, override, categoryChange, other
}

public enum AudioSessionEvent: Hashable, Sendable {
    case interruptionBegan
    case interruptionEnded(shouldResume: Bool)
    case routeChanged(RouteChangeReason, AudioRouteInfo)
    case mediaServicesReset
    case engineConfigurationChanged
}

/// AVAudioSession, behind a protocol (implemented in AudioIO on iOS).
public protocol AudioSessionControlling: AnyObject {
    func configure(_ config: AudioSessionConfig) throws -> AudioRouteInfo
    var currentRoute: AudioRouteInfo { get }
    var events: AsyncStream<AudioSessionEvent> { get }
    func requestRecordPermission() async -> Bool
}

/// AVAudioEngine (player + input sink), behind a protocol. All click times are
/// session samples: sample 0 is `startTransport`'s host time.
public protocol AudioIOEngine: AnyObject {
    var sampleRate: Double { get }
    var hostClock: HostClock { get }
    /// Preloads click sounds and starts the engine (input flowing into `inputRing`).
    func start(clickSounds: [ClickSoundID: [Float]]) throws
    /// Starts the click player so that session sample 0 plays at host time `t0`.
    func startTransport(atHostTime t0: UInt64) throws
    func schedule(_ clicks: [ScheduledClick])
    /// The player's current session sample (for lookahead scheduling).
    var currentSessionSample: Int64 { get }
    var inputRing: InputRing { get }
    func stop()
}

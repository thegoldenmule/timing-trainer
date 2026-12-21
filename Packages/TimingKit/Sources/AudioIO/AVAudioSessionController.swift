#if canImport(AVFoundation) && os(iOS)
import AVFoundation
import AudioCore

/// `AVAudioSession` behind `AudioSessionControlling`.
///
/// Category `.playAndRecord` with `.defaultToSpeaker` (otherwise output goes to
/// the earpiece). No Bluetooth options: the app must hear its own click to
/// calibrate, so output stays on the built-in speaker even with AirPods
/// connected [verify on device]. Wired headphones still take the output; the
/// engine then refuses to calibrate or play. Mode `.measurement`
/// turns off AGC and voice processing, which smear transients.
public final class AVAudioSessionController: AudioSessionControlling, @unchecked Sendable {
    public let events: AsyncStream<AudioSessionEvent>
    private let continuation: AsyncStream<AudioSessionEvent>.Continuation
    private let session = AVAudioSession.sharedInstance()
    private var observers: [NSObjectProtocol] = []
    public private(set) var isConfigured = false

    public init() {
        let pair = AsyncStream.makeStream(of: AudioSessionEvent.self)
        events = pair.stream
        continuation = pair.continuation
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session,
                                            queue: nil) { [weak self] note in self?.handleInterruption(note) })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session,
                                            queue: nil) { [weak self] note in self?.handleRouteChange(note) })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session,
                                            queue: nil) { [weak self] _ in
            self?.isConfigured = false
            self?.continuation.yield(.mediaServicesReset)
        })
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        continuation.finish()
    }

    /// Lets the engine report `AVAudioEngineConfigurationChange` through the same stream.
    public func post(_ event: AudioSessionEvent) { continuation.yield(event) }

    public func configure(_ config: AudioSessionConfig) throws -> AudioRouteInfo {
        try session.setCategory(.playAndRecord,
                                mode: config.measurementMode ? .measurement : .default,
                                options: [.defaultToSpeaker])
        try session.setPreferredSampleRate(config.preferredSampleRate)
        try session.setPreferredIOBufferDuration(config.preferredIOBufferDuration)
        try session.setActive(true)
        preferBuiltInMic()
        isConfigured = true
        return currentRoute
    }

    /// Releases the session so other apps' audio can resume.
    public func deactivate() {
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        isConfigured = false
    }

    /// Built-in mic, omnidirectional where the data source supports it. Which
    /// data source (bottom/front/back) suits a pad best is a device question;
    /// the system default is kept.
    private func preferBuiltInMic() {
        guard let mic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) else { return }
        try? session.setPreferredInput(mic)
        if let source = mic.selectedDataSource ?? mic.preferredDataSource,
           source.supportedPolarPatterns?.contains(.omnidirectional) == true {
            try? source.setPreferredPolarPattern(.omnidirectional)
        }
    }

    public var currentRoute: AudioRouteInfo {
        let route = session.currentRoute
        let out = route.outputs.first.map(Self.portInfo)
            ?? PortInfo(type: .builtInSpeaker, uid: "speaker", name: "Speaker")
        let inp = route.inputs.first.map(Self.portInfo)
            ?? PortInfo(type: .builtInMic, uid: "mic", name: "Microphone")
        return AudioRouteInfo(outputPort: out, inputPort: inp, sampleRate: session.sampleRate,
                              ioBufferDuration: session.ioBufferDuration,
                              reportedOutputLatency: session.outputLatency,
                              reportedInputLatency: session.inputLatency)
    }

    public var hasRecordPermission: Bool { AVAudioApplication.shared.recordPermission == .granted }

    public func requestRecordPermission() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default: return await AVAudioApplication.requestRecordPermission()
        }
    }

    // MARK: - Notifications

    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            continuation.yield(.interruptionBegan)
        case .ended:
            let opts = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map(AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
            continuation.yield(.interruptionEnded(shouldResume: opts.contains(.shouldResume)))
        @unknown default:
            break
        }
    }

    private func handleRouteChange(_ note: Notification) {
        let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
        let reason: RouteChangeReason
        switch AVAudioSession.RouteChangeReason(rawValue: raw) {
        case .newDeviceAvailable: reason = .newDeviceAvailable
        case .oldDeviceUnavailable: reason = .oldDeviceUnavailable
        case .override: reason = .override
        case .categoryChange: reason = .categoryChange
        default: reason = .other
        }
        continuation.yield(.routeChanged(reason, currentRoute))
    }

    static func portInfo(_ p: AVAudioSessionPortDescription) -> PortInfo {
        PortInfo(type: portType(p.portType), uid: p.uid, name: p.portName)
    }

    static func portType(_ t: AVAudioSession.Port) -> PortType {
        switch t {
        case .builtInSpeaker: return .builtInSpeaker
        case .builtInReceiver: return .builtInReceiver
        case .builtInMic: return .builtInMic
        case .headphones: return .headphones
        case .headsetMic: return .headsetMic
        case .bluetoothA2DP: return .bluetoothA2DP
        case .bluetoothHFP: return .bluetoothHFP
        case .bluetoothLE: return .bluetoothLE
        case .usbAudio: return .usb
        case .airPlay: return .airPlay
        default: return .other
        }
    }
}
#endif

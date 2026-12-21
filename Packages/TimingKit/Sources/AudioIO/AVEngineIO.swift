#if canImport(AVFoundation) && os(iOS)
import AVFoundation
import AudioCore

/// `AVAudioEngine` behind `AudioIOEngine`: an `AVAudioPlayerNode` for clicks
/// scheduled at exact sample times, and the mic copied into an `InputRing`.
///
/// Time base: the player is started with `play(at: AVAudioTime(hostTime: t0))`,
/// so player sample time p is session sample p. Clicks are scheduled one
/// buffer each at their session sample; gaps play as silence.
///
/// Input: an `AVAudioSinkNode` (or, with `useTapFallback`, a tap) whose
/// real-time block only copies channel 0 and the block's timestamp into the
/// ring. It captures an unretained ring reference set up before the engine
/// starts: no allocation, locks, logging or ARC traffic on the audio thread.
///
/// Create a new `AVEngineIO` per session or calibration; `stop()` tears the
/// graph down.
public final class AVEngineIO: AudioIOEngine {
    public let hostClock: HostClock = MachHostClock()
    public let inputRing: InputRing
    /// Output (player) rate: the session sample rate.
    public private(set) var sampleRate: Double = 48_000
    /// Hardware input rate. If it differs from `sampleRate`, use the
    /// `.independent` timeline model.
    public private(set) var inputSampleRate: Double = 48_000
    /// Use `installTap` instead of a sink node (larger, ~100 ms blocks: fine for
    /// accuracy, worse for live-dot latency).
    public var useTapFallback = false
    /// Clicks closer than this to the player's current position are skipped.
    public var minLeadSeconds = 0.010
    /// Called (on an arbitrary thread) when AVAudioEngine reports a configuration change.
    public var onConfigurationChange: (() -> Void)?

    public private(set) var transportStartHostTime: UInt64?
    public private(set) var lateSkipped = 0
    public private(set) var isRunning = false

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var sink: AVAudioSinkNode?
    private var tapInstalled = false
    private var playerFormat: AVAudioFormat?
    private var clickBuffers: [ClickSoundID: AVAudioPCMBuffer] = [:]
    private var configObserver: NSObjectProtocol?

    public init(ring: InputRing = InputRing()) {
        inputRing = ring
    }

    deinit { stop() }

    public func start(clickSounds: [ClickSoundID: [Float]]) throws {
        stop()
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let input = engine.inputNode   // requires a record-capable session category
        let inFormat = input.inputFormat(forBus: 0)
        let outFormat = engine.outputNode.outputFormat(forBus: 0)
        sampleRate = outFormat.sampleRate > 0 ? outFormat.sampleRate : 48_000
        inputSampleRate = inFormat.sampleRate > 0 ? inFormat.sampleRate : sampleRate

        // Player: mono Float32 at the output rate, so the click path has no
        // sample-rate conversion. The mixer up-mixes to the output channels.
        guard let monoOut = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            throw AVEngineIOError.formatUnavailable
        }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: monoOut)
        playerFormat = monoOut

        clickBuffers = [:]
        for (id, samples) in clickSounds {
            guard let buf = AVAudioPCMBuffer(pcmFormat: monoOut, frameCapacity: AVAudioFrameCount(samples.count)),
                  let dst = buf.floatChannelData?[0] else { throw AVEngineIOError.formatUnavailable }
            buf.frameLength = AVAudioFrameCount(samples.count)
            samples.withUnsafeBufferPointer { src in
                guard let base = src.baseAddress else { return }
                dst.update(from: base, count: samples.count)
            }
            clickBuffers[id] = buf
        }

        // Input → ring.
        let ringRef = Unmanaged.passUnretained(inputRing)
        if useTapFallback {
            input.installTap(onBus: 0, bufferSize: 256, format: inFormat) { buffer, when in
                guard let ch = buffer.floatChannelData?[0] else { return }
                let host = when.isHostTimeValid ? when.hostTime : mach_absolute_time()
                let sampleTime = when.isSampleTimeValid ? Double(when.sampleTime) : 0
                _ = ringRef._withUnsafeGuaranteedRef {
                    $0.write(frames: UnsafePointer(ch), count: Int(buffer.frameLength),
                             inputSampleTime: sampleTime, hostTime: host)
                }
            }
            tapInstalled = true
        } else {
            let sink = AVAudioSinkNode { timestamp, frameCount, bufferList -> OSStatus in
                let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: bufferList))
                guard abl.count > 0, let data = abl[0].mData else { return noErr }
                let ts = timestamp.pointee
                let host = ts.mFlags.contains(.hostTimeValid) ? ts.mHostTime : mach_absolute_time()
                _ = ringRef._withUnsafeGuaranteedRef {
                    $0.write(frames: UnsafePointer(data.assumingMemoryBound(to: Float.self)), count: Int(frameCount),
                             inputSampleTime: ts.mSampleTime, hostTime: host)
                }
                return noErr
            }
            engine.attach(sink)
            engine.connect(input, to: sink, format: inFormat)
            self.sink = sink
        }

        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                object: engine, queue: nil) { [weak self] _ in
            self?.onConfigurationChange?()
        }

        engine.prepare()
        try engine.start()
        self.engine = engine
        self.player = player
        isRunning = true
    }

    public func startTransport(atHostTime t0: UInt64) throws {
        guard let player else { throw AVEngineIOError.notStarted }
        transportStartHostTime = t0
        player.play(at: AVAudioTime(hostTime: t0))
    }

    public func schedule(_ clicks: [ScheduledClick]) {
        guard let player else { return }
        // Before the transport starts everything is in the future.
        let now = transportStartHostTime == nil ? Int64.min : currentSessionSample
        let minLead = Int64(minLeadSeconds * sampleRate)
        for click in clicks {
            if now != Int64.min, click.sessionSample < now + minLead { lateSkipped += 1; continue }
            guard let buffer = clickBuffers[click.sound] ?? clickBuffers[.normal] else { continue }
            let when = AVAudioTime(sampleTime: AVAudioFramePosition(click.sessionSample), atRate: sampleRate)
            player.scheduleBuffer(buffer, at: when, options: [], completionHandler: nil)
        }
    }

    /// The player's position in session samples. Before the first render (or
    /// before `t0`), estimated from the host clock.
    public var currentSessionSample: Int64 {
        if let ts = outputTimestamp { return Int64(ts.sessionSample) }
        guard let t0 = transportStartHostTime else { return 0 }
        let now = hostClock.now
        let seconds = now >= t0 ? Double(now - t0) / hostClock.ticksPerSecond : -Double(t0 - now) / hostClock.ticksPerSecond
        return Int64((seconds * sampleRate).rounded(.down))
    }

    /// The latest (session sample, host time) pair from the player's render
    /// clock, for `TimelineMapper.ingestOutputTimestamp`. Nil until the player
    /// has rendered past `t0`.
    public var outputTimestamp: (sessionSample: Double, hostTime: UInt64)? {
        guard let player, transportStartHostTime != nil,
              let nodeTime = player.lastRenderTime, nodeTime.isHostTimeValid,
              let playerTime = player.playerTime(forNodeTime: nodeTime), playerTime.isSampleTimeValid,
              playerTime.sampleTime >= 0 else { return nil }
        return (Double(playerTime.sampleTime), nodeTime.hostTime)
    }

    public func stop() {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
        configObserver = nil
        player?.stop()
        if tapInstalled { engine?.inputNode.removeTap(onBus: 0) }
        tapInstalled = false
        engine?.stop()
        engine = nil
        player = nil
        sink = nil
        clickBuffers = [:]
        transportStartHostTime = nil
        isRunning = false
    }
}

public enum AVEngineIOError: Error {
    case formatUnavailable
    case notStarted
}
#endif

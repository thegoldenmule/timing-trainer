import Foundation

/// A simulated route for end-to-end tests on Linux. Clicks scheduled on the
/// "player" reach the "mic" after a known round-trip latency, through a short
/// room impulse response; scripted drummer hits, white noise and jittered host
/// timestamps are added; input arrives in random block sizes through the real
/// `InputRing`.
public final class SimulatedAudioIO: AudioIOEngine {
    public struct Scene: Sendable {
        public var sampleRate = 48_000.0
        /// True round-trip latency R (seconds).
        public var roundTripSeconds = 0.035
        /// Click level at the mic, before the room IR (0 = headphones: mic can't hear it).
        public var clickGainAtMic: Float = 0.5
        public var noiseRMS: Float = 0.001
        public var hostJitterSeconds = 50e-6
        public var blockSizes: ClosedRange<Int> = 64...4800
        public var inputSampleTimeStart = 9_000.0
        public var seed: UInt64 = 1
        /// The speaker→mic path; keep it the same between calibration and session.
        public var roomSeed: UInt64 = 99
        /// The phone moves: the speaker→mic path turns from `roomSeed`'s into
        /// another one over this many clicks (0 = it stays put).
        public var movesOverClicks = 0
        /// Random change of the path from click to click, relative to its reflections.
        public var clickVariation: Float = 0
        /// Audio clock speed relative to nominal, in parts per million
        /// (host timestamps reflect it; session samples follow the audio clock).
        public var clockErrorPPM = 0.0
        public init() {}
    }

    public let scene: Scene
    public var sampleRate: Double { scene.sampleRate }
    public let manualClock: ManualHostClock
    public var hostClock: HostClock { manualClock }
    public let inputRing: InputRing
    public private(set) var transportStartHostTime: UInt64 = 0
    public private(set) var renderedSamples: Int64 = 0
    public var currentSessionSample: Int64 { renderedSamples }
    public private(set) var scheduledClicks: [ScheduledClick] = []

    private var rng: SplitMix64
    private let roomIR: [Float]
    private let otherIR: [Float]
    private var clicksPlayed = 0
    private var clickSounds: [ClickSoundID: [Float]] = [:]
    private var events: [(start: Int, samples: [Float])] = []
    private var running = false

    public init(scene: Scene = Scene(), ringCapacity: Int = 1 << 18) {
        self.scene = scene
        rng = SplitMix64(seed: scene.seed)
        manualClock = ManualHostClock()
        inputRing = InputRing(capacityFrames: ringCapacity, metaCapacity: 4096)
        var irRng = SplitMix64(seed: scene.roomSeed)
        roomIR = TestSignals.roomIR(sampleRate: scene.sampleRate, rng: &irRng)
        otherIR = TestSignals.roomIR(sampleRate: scene.sampleRate, rng: &irRng)
    }

    public func start(clickSounds: [ClickSoundID: [Float]]) throws {
        self.clickSounds = clickSounds
        running = true
    }

    public func startTransport(atHostTime t0: UInt64) throws {
        transportStartHostTime = t0
        manualClock.now = t0
    }

    public func schedule(_ clicks: [ScheduledClick]) {
        scheduledClicks.append(contentsOf: clicks)
        guard scene.clickGainAtMic > 0 else { return }
        for c in clicks {
            guard let sound = clickSounds[c.sound] else { continue }
            let atMic = TestSignals.convolve(sound, nextIR()).map { $0 * scene.clickGainAtMic }
            addEvent(atMic, at: Double(c.sessionSample) + scene.roundTripSeconds * sampleRate)
        }
    }

    private func nextIR() -> [Float] {
        defer { clicksPlayed += 1 }
        guard scene.movesOverClicks > 0 || scene.clickVariation > 0 else { return roomIR }
        let x = scene.movesOverClicks > 0 ? min(1, Float(clicksPlayed) / Float(scene.movesOverClicks)) : 0
        return roomIR.indices.map { i in
            let ir = roomIR[i] * (1 - x) + otherIR[i] * x
            // Reflections change; the direct sound doesn't.
            return i == 0 ? ir : ir * (1 + scene.clickVariation * Float(rng.nextGaussian()))
        }
    }

    /// A hit the drummer makes at session time `heardAlignedSample`, i.e. in
    /// the same frame of reference as scheduled clicks (offset = this − click).
    public func addHit(atSessionSample heardAlignedSample: Double, amplitude: Float = 0.3, decaySeconds: Double? = nil) {
        let decay = decaySeconds ?? (0.03 + 0.05 * rng.nextUnit())
        let hit = TestSignals.padHit(sampleRate: sampleRate, amplitude: amplitude, decaySeconds: decay, rng: &rng)
        addEvent(hit, at: heardAlignedSample + scene.roundTripSeconds * sampleRate)
    }

    private func addEvent(_ x: [Float], at t: Double) {
        let placed = TestSignals.fractionallyPlaced(x, at: t)
        events.append((placed.start, placed.samples))
    }

    /// Renders input up to `sessionSample` into the ring in random block sizes.
    /// Returns false if the ring overran.
    @discardableResult
    public func render(until sessionSample: Int64) -> Bool {
        var ok = true
        var block = [Float](repeating: 0, count: scene.blockSizes.upperBound)
        while renderedSamples < sessionSample {
            let span = scene.blockSizes.upperBound - scene.blockSizes.lowerBound
            let n = min(scene.blockSizes.lowerBound + Int(rng.nextUnit() * Double(span + 1)), Int(sessionSample - renderedSamples))
            let t0 = Int(renderedSamples)
            for i in 0..<n { block[i] = Float(rng.nextGaussian()) * scene.noiseRMS }
            for e in events where e.start < t0 + n && e.start + e.samples.count > t0 {
                let lo = max(t0, e.start), hi = min(t0 + n, e.start + e.samples.count)
                for t in lo..<hi { block[t - t0] += e.samples[t - e.start] }
            }
            events.removeAll { $0.start + $0.samples.count <= t0 + n }
            let trueRate = sampleRate * (1 + scene.clockErrorPPM * 1e-6)
            let seconds = Double(t0) / trueRate + scene.hostJitterSeconds * rng.nextGaussian()
            let host = UInt64(Int64(transportStartHostTime) + Int64((seconds * manualClock.ticksPerSecond).rounded()))
            let wrote = block.withUnsafeBufferPointer {
                inputRing.write(frames: $0.baseAddress!, count: n, inputSampleTime: scene.inputSampleTimeStart + Double(t0), hostTime: host)
            }
            ok = ok && wrote
            renderedSamples += Int64(n)
            manualClock.now = transportStartHostTime + UInt64(Double(renderedSamples) / trueRate * manualClock.ticksPerSecond)
        }
        return ok
    }

    /// (session sample, host time) of the output right now, as a real engine
    /// would read from the player's last render time.
    public var outputTimestamp: (sessionSample: Double, hostTime: UInt64) {
        let trueRate = sampleRate * (1 + scene.clockErrorPPM * 1e-6)
        let jitter = scene.hostJitterSeconds * rng.nextGaussian()
        return (Double(renderedSamples), transportStartHostTime + UInt64(max(0, (Double(renderedSamples) / trueRate + jitter) * manualClock.ticksPerSecond)))
    }

    public func stop() { running = false }
}

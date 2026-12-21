import Foundation
@testable import AudioCore
import TimingCore

/// Feeds a mono signal through a detector in random block sizes.
func detectOnsets(_ signal: [Float], detector: OnsetDetecting, seed: UInt64, startFrame: Double = 0) -> [Onset] {
    var rng = SplitMix64(seed: seed)
    var out: [Onset] = []
    var i = 0
    signal.withUnsafeBufferPointer { buf in
        while i < buf.count {
            let n = min(64 + Int(rng.nextUnit() * 4737), buf.count - i)
            detector.process(UnsafeBufferPointer(rebasing: buf[i..<(i + n)]), startFrame: startFrame + Double(i)) { out.append($0) }
            i += n
        }
    }
    return out
}

/// Builds a noise bed with pad hits at given fractional times.
func signalWithHits(seconds: Double, sampleRate: Double, noiseRMS: Float, hits: [(t: Double, amp: Float)], seed: UInt64) -> [Float] {
    var rng = SplitMix64(seed: seed)
    var x = (0..<Int(seconds * sampleRate)).map { _ in Float(rng.nextGaussian()) * noiseRMS }
    for h in hits {
        let hit = TestSignals.padHit(sampleRate: sampleRate, amplitude: h.amp, decaySeconds: 0.03 + 0.05 * rng.nextUnit(), rng: &rng)
        let p = TestSignals.fractionallyPlaced(hit, at: h.t)
        for (k, v) in p.samples.enumerated() where p.start + k >= 0 && p.start + k < x.count { x[p.start + k] += v }
    }
    return x
}

struct MatchStats {
    var recall: Double
    var falsePositives: Int
    var errorsMs: [Double]   // detected − true, for matched hits
}

func match(onsets: [Double], truth: [Double], sampleRate: Double, toleranceMs: Double = 5) -> MatchStats {
    let tol = toleranceMs / 1000 * sampleRate
    var used = Set<Int>()
    var errs: [Double] = []
    for t in truth {
        if let (i, o) = onsets.enumerated().filter({ !used.contains($0.offset) && abs($0.element - t) <= tol }).min(by: { abs($0.element - t) < abs($1.element - t) }) {
            used.insert(i)
            errs.append((o - t) / sampleRate * 1000)
        }
    }
    return MatchStats(recall: Double(errs.count) / Double(truth.count), falsePositives: onsets.count - used.count, errorsMs: errs)
}

enum Sim {
    static let fs = 48_000.0
    static let t0: UInt64 = 5_000_000_000

    static func makeIO(_ scene: SimulatedAudioIO.Scene) throws -> SimulatedAudioIO {
        let io = SimulatedAudioIO(scene: scene)
        try io.start(clickSounds: [.normal: ClickRenderer.render(.normal, sampleRate: scene.sampleRate),
                                   .accent: ClickRenderer.render(.accent, sampleRate: scene.sampleRate)])
        try io.startTransport(atHostTime: t0)
        return io
    }

    static func pipeline(_ io: SimulatedAudioIO, detector: OnsetDetecting, clockModel: TimelineMapper.ClockModel = .shared) -> OnsetPipeline {
        OnsetPipeline(ring: io.inputRing,
                      mapper: TimelineMapper(startHostTime: io.transportStartHostTime, ticksPerSecond: io.manualClock.ticksPerSecond,
                                             sampleRate: io.sampleRate, clockModel: clockModel),
                      detector: detector)
    }

    /// Renders to `end` in chunks, polling the pipeline like a 20 ms timer would.
    static func run(_ io: SimulatedAudioIO, _ p: OnsetPipeline, until end: Int64) -> [SessionOnset] {
        var out: [SessionOnset] = []
        var t = io.renderedSamples
        while t < end {
            t = min(end, t + Int64(0.02 * io.sampleRate))
            io.render(until: t)
            let ts = io.outputTimestamp
            p.ingestOutputTimestamp(sessionSample: ts.sessionSample, hostTime: ts.hostTime)
            out += p.poll()
        }
        return out + p.poll()
    }

    /// Loopback calibration exactly as the app would run it.
    static func calibrate(_ scene: SimulatedAudioIO.Scene, calibrator: LoopbackCalibrator = LoopbackCalibrator(),
                          dropClick: Int? = nil, extraHitsAt: [Double] = []) throws -> LoopbackResult {
        let io = try makeIO(scene)
        let plan = calibrator.clickPlan(sampleRate: scene.sampleRate, seed: scene.seed &+ 17)
        let audible = plan.enumerated().filter { $0.offset != dropClick }.map { ScheduledClick(sessionSample: $0.element, sound: .normal, beat: $0.offset) }
        io.schedule(audible)
        for h in extraHitsAt { io.addHit(atSessionSample: h - scene.roundTripSeconds * scene.sampleRate) }
        let p = pipeline(io, detector: EnergyOnsetDetector(config: .init(), sampleRate: scene.sampleRate))
        var raw: [Float] = []
        var rawStart: Double?
        p.rawObserver = { block, frame in
            if rawStart == nil { rawStart = frame }
            raw.append(contentsOf: block)
        }
        let onsets = run(io, p, until: plan.last! + Int64(0.6 * scene.sampleRate))
        return try LoopbackAnalysis.analyze(raw: raw, rawStartFrame: rawStart!, clicks: plan,
                                            onsets: onsets.map(\.rawSessionSample), mapper: p.mapper, calibrator: calibrator)
    }
}

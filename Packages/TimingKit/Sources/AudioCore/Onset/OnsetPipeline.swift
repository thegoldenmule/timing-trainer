import Foundation
import TimingCore

/// An onset mapped onto the session timeline.
public struct SessionOnset: Hashable, Sendable {
    /// Session sample of the onset as captured (no latency correction).
    public var rawSessionSample: Double
    /// `rawSessionSample - latencySamples`: where the hit lands relative to clicks.
    public var correctedSessionSample: Double
    public var inputFrame: Double
    public var strengthDb: Double
    public var levelDb: Double

    public var detectedHit: DetectedHit { 
        DetectedHit(time: correctedSessionSample, strength: Float(levelDb), levelDb: Float(levelDb), riseDb: Float(strengthDb))
    }
}

/// Consumer side of the input path, run off the audio thread (e.g. every 5 ms):
/// drains `InputRing`, keeps `TimelineMapper` up to date, subtracts the app's
/// own click (if a `ClickCanceller` is set), runs the detector and returns
/// onsets in session samples. `rawObserver` sees the input before
/// cancellation (calibration records it to build the click template).
/// Optional auxiliary detectors see the same (cancelled) audio.
public final class OnsetPipeline {
    public let ring: InputRing
    public private(set) var mapper: TimelineMapper
    public let detector: OnsetDetecting
    public var auxiliaryDetectors: [OnsetDetecting] = []
    /// Round-trip latency to subtract, in session samples.
    public var latencySamples: Double = 0
    /// Session-sample arrival times where the click is expected at the mic.
    public private(set) var clickArrivals: [Double] = []
    public var bleedModel: ClickBleedModel? { didSet { installGate() } }
    public var canceller: ClickCanceller?
    /// Learns, removes and lines up the app's click (sessions). Replaces
    /// `canceller` and `bleedModel` when set.
    public var tracker: ClickTracker? {
        didSet { detector.gate = tracker.map { t in { [weak t] in t?.gate(atFrame: $0) } } }
    }
    public var rawObserver: ((UnsafeBufferPointer<Float>, Double) -> Void)?
    public private(set) var discontinuities = 0
    private var lastOverruns = 0
    private var scratch: UnsafeMutableBufferPointer<Float>

    public init(ring: InputRing, mapper: TimelineMapper, detector: OnsetDetecting, maxBlockFrames: Int = 16_384) {
        self.ring = ring
        self.mapper = mapper
        self.detector = detector
        scratch = .allocate(capacity: maxBlockFrames)
        scratch.initialize(repeating: 0)
    }

    deinit { scratch.deallocate() }

    /// Registers clicks (session samples, as scheduled); arrival = sample + latency.
    public func expectClicks(atSessionSamples samples: [Int64]) {
        clickArrivals.append(contentsOf: samples.map { Double($0) + latencySamples })
        clickArrivals.sort()
    }

    /// Registers scheduled clicks for the bleed gate and the canceller.
    public func expectClicks(_ clicks: [ScheduledClick]) {
        expectClicks(atSessionSamples: clicks.map(\.sessionSample))
        canceller?.expect(clicks)
        tracker?.expect(clicks)
    }

    private func installGate() {
        guard let model = bleedModel else { detector.gate = nil; return }
        let sr = mapper.sampleRate
        detector.gate = { [weak self] frame in
            guard let self else { return nil }
            let s = self.mapper.sessionSample(forInputFrame: frame)
            guard ClickWindows.index(containing: s, in: self.clickArrivals, pre: model.windowPreSeconds * sr, post: model.windowPostSeconds * sr) != nil else { return nil }
            return model.gate
        }
    }

    /// Forwards an output-clock timestamp to the mapper (see TimelineMapper).
    public func ingestOutputTimestamp(sessionSample: Double, hostTime: UInt64) {
        mapper.ingestOutputTimestamp(sessionSample: sessionSample, hostTime: hostTime)
    }

    /// Drains everything available and returns the onsets found.
    public func poll() -> [SessionOnset] {
        var out: [SessionOnset] = []
        while let meta = ring.readBlock(into: scratch) {
            let overruns = ring.overrunCount
            if mapper.ingest(meta) || overruns != lastOverruns {
                discontinuities += 1
                detector.reset()
                auxiliaryDetectors.forEach { $0.reset() }
                canceller?.reset()
                tracker?.reset()
            }
            lastOverruns = overruns
            let raw = UnsafeBufferPointer(rebasing: scratch[0..<meta.frames])
            rawObserver?(raw, meta.inputSampleTime)
            if let t = tracker {
                t.process(raw, startFrame: meta.inputSampleTime, mapper: mapper, noiseFloorDb: detector.noiseFloorDb) { block, frame in
                    detect(block, frame, into: &out)
                }
            } else if let c = canceller {
                c.process(raw, startFrame: meta.inputSampleTime, mapper: mapper) { block, frame in detect(block, frame, into: &out) }
            } else {
                detect(raw, meta.inputSampleTime, into: &out)
            }
        }
        return out
    }

    private func detect(_ block: UnsafeBufferPointer<Float>, _ frame: Double, into out: inout [SessionOnset]) {
        for aux in auxiliaryDetectors { aux.process(block, startFrame: frame) { _ in } }
        detector.process(block, startFrame: frame) { onset in
            if let t = tracker, t.isOwnClick(onsetFrame: onset.frame, levelDb: onset.levelDb) {
                detector.forgetLastOnset()
                return
            }
            let s = mapper.sessionSample(forInputFrame: onset.frame)
            out.append(SessionOnset(rawSessionSample: s, correctedSessionSample: s - latencySamples - (tracker?.offsetSamples ?? 0),
                                    inputFrame: onset.frame, strengthDb: onset.strengthDb, levelDb: onset.levelDb))
        }
    }
}

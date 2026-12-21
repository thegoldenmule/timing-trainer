import Foundation

/// Everything a speaker-route loopback calibration produces.
public struct LoopbackResult: Sendable {
    public var estimate: CalibrationEstimate
    /// The click as heard by the mic (for cancellation in sessions).
    public var template: ClickTemplate?
    /// Bleed left after cancellation + notches (for the detector gate).
    public var bleed: ClickBleedModel?
}

/// Turns a recorded loopback calibration into a `LoopbackResult`. Pure; the
/// caller records `raw` via `OnsetPipeline.rawObserver` and the onsets from a
/// plain (un-notched) detector on the same pipeline.
public enum LoopbackAnalysis {
    /// Cancellation assumed in a live session when setting the bleed gate.
    /// The in-sample residual (template built from the same clicks) is
    /// optimistic; out of sample, a 1–2 % gain or ~0.1-sample lag misfit
    /// leaves roughly −30 dB, and a hit inside the fit window can make it worse.
    public static var assumedCancellationDb = 20.0

    public static func analyze(raw: [Float], rawStartFrame: Double, clicks: [Int64], onsets: [Double],
                               mapper: TimelineMapper, calibrator: LoopbackCalibrator = LoopbackCalibrator()) throws -> LoopbackResult {
        let fs = mapper.sampleRate
        let estimate = try calibrator.estimate(clicks: clicks, onsets: onsets, sampleRate: fs)
        guard let template = ClickTemplate.build(raw: raw, rawStartFrame: rawStartFrame, clicks: clicks, mapper: mapper,
                                                 residualSeconds: estimate.residualSeconds) else {
            return LoopbackResult(estimate: estimate, template: nil, bleed: nil)
        }
        // Re-run the session path over the recording, with and without
        // cancellation, and record what's left of the click.
        let arrivals = clicks.map { Double($0) + estimate.residualSeconds * fs }
        func measure(cancel: Bool) -> ClickBleedModel? {
            let canceller = ClickCanceller(template: template)
            canceller.expect(clicks.enumerated().map { ScheduledClick(sessionSample: $0.element, sound: .normal, beat: $0.offset) })
            let detector = EnergyOnsetDetector(config: .hitPath(withClickNotches: true), sampleRate: fs)
            var measurer = ClickBleedModel.Measurer(arrivals: arrivals, sampleRate: fs)
            detector.hopObserver = { frame, d, l in
                measurer.observe(sessionSample: mapper.sessionSample(forInputFrame: frame), strengthDb: d, levelDb: l)
            }
            let blockSize = 512
            var i = 0
            raw.withUnsafeBufferPointer { all in
                while i < all.count {
                    let n = min(blockSize, all.count - i)
                    let chunk = UnsafeBufferPointer(rebasing: all[i..<(i + n)])
                    if cancel {
                        canceller.process(chunk, startFrame: rawStartFrame + Double(i), mapper: mapper) { block, frame in
                            detector.process(block, startFrame: frame) { _ in }
                        }
                    } else {
                        detector.process(chunk, startFrame: rawStartFrame + Double(i)) { _ in }
                    }
                    i += n
                }
            }
            return measurer.model()
        }
        let cancelled = measure(cancel: true)
        let uncancelled = measure(cancel: false)
        var bleed = cancelled
        if let c = cancelled, let u = uncancelled {
            bleed = ClickBleedModel(bleedLevelDb: max(c.bleedLevelDb, u.bleedLevelDb - assumedCancellationDb),
                                    bleedStrengthDb: c.bleedStrengthDb)
        }
        return LoopbackResult(estimate: estimate, template: template, bleed: bleed)
    }
}

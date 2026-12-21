import Foundation
import TimingCore

/// How a simulated drummer plays.
public struct PerformerProfile: Hashable, Sendable {
    /// Constant offset, ms (negative = early).
    public var biasMs: Double
    /// Gaussian jitter sd, ms.
    public var jitterSdMs: Double
    /// Offset growth per beat after `driftStartBeat`, ms (e.g. drifting during silence).
    public var driftMsPerBeat: Double
    public var driftStartBeat: Double
    /// Drummer's tempo relative to the click from `tempoStartBeat` on (1.0166 ≈ 122 vs 120 bpm).
    public var tempoFactor: Double
    public var tempoStartBeat: Double
    /// Extra offset per pattern position, ms (e.g. a late swung "&").
    public var positionOffsetMs: [Int: Double]
    public var missProbability: Double
    /// Probability per note of a stray hit somewhere in the middle of the following gap.
    public var extraProbability: Double
    /// Probability per played note of a second trigger `doubleTriggerDelayMs` later.
    public var doubleTriggerProbability: Double
    public var doubleTriggerDelayMs: Double

    public init(biasMs: Double = 0, jitterSdMs: Double = 0, driftMsPerBeat: Double = 0, driftStartBeat: Double = 0,
                tempoFactor: Double = 1, tempoStartBeat: Double = 0, positionOffsetMs: [Int: Double] = [:],
                missProbability: Double = 0, extraProbability: Double = 0,
                doubleTriggerProbability: Double = 0, doubleTriggerDelayMs: Double = 15) {
        self.biasMs = biasMs
        self.jitterSdMs = jitterSdMs
        self.driftMsPerBeat = driftMsPerBeat
        self.driftStartBeat = driftStartBeat
        self.tempoFactor = tempoFactor
        self.tempoStartBeat = tempoStartBeat
        self.positionOffsetMs = positionOffsetMs
        self.missProbability = missProbability
        self.extraProbability = extraProbability
        self.doubleTriggerProbability = doubleTriggerProbability
        self.doubleTriggerDelayMs = doubleTriggerDelayMs
    }

    public static let perfect = PerformerProfile()
}

/// What was generated, with ground truth for tests.
public struct Performance: Sendable {
    /// Sorted by time.
    public var hits: [DetectedHit]
    /// Intended offset (ms) of each played note, by ordinal.
    public var intendedOffsetsMs: [Int: Double]
    public var missedOrdinals: [Int]
    public var extraCount: Int
}

public enum SyntheticPerformer {
    public static func perform(timeline: ExpectedTimeline, ordinals: Range<Int>, profile: PerformerProfile,
                               seed: UInt64) -> Performance {
        var rng = SeededRNG(seed: seed)
        let grid = timeline.grid
        var hits: [DetectedHit] = []
        var intended: [Int: Double] = [:]
        var missed: [Int] = []
        var extras = 0
        for n in ordinals {
            let note = timeline.note(ordinal: n)
            var offset = profile.biasMs + (profile.positionOffsetMs[note.patternIndex] ?? 0)
            offset += profile.driftMsPerBeat * max(0, note.beat - profile.driftStartBeat)
            if profile.tempoFactor != 1 {
                let beats = max(0, note.beat - profile.tempoStartBeat)
                offset += grid.ms(samples: beats * grid.samplesPerBeat * (1 / profile.tempoFactor - 1))
            }
            if profile.jitterSdMs > 0 { offset += rng.nextGaussian(sd: profile.jitterSdMs) }
            if profile.missProbability > 0 && rng.nextUnit() < profile.missProbability {
                missed.append(n)
            } else {
                intended[n] = offset
                let t = note.time + grid.samples(ms: offset)
                hits.append(DetectedHit(time: t, strength: 1))
                if profile.doubleTriggerProbability > 0 && rng.nextUnit() < profile.doubleTriggerProbability {
                    hits.append(DetectedHit(time: t + grid.samples(ms: profile.doubleTriggerDelayMs), strength: 0.5))
                    extras += 1
                }
            }
            if profile.extraProbability > 0 && rng.nextUnit() < profile.extraProbability {
                let gap = timeline.gap(around: n).next
                hits.append(DetectedHit(time: note.time + gap * (0.4 + 0.2 * rng.nextUnit()), strength: 0.3))
                extras += 1
            }
        }
        hits.sort { $0.time < $1.time }
        return Performance(hits: hits, intendedOffsetsMs: intended, missedOrdinals: missed, extraCount: extras)
    }
}

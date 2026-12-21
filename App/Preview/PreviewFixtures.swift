import Foundation
import TimingCore
import TimingSimulation

/// Realistic `SessionSummary` values for previews and the fake engine. Built by
/// running TimingCore's real matcher and scorer on a seeded synthetic drummer,
/// so every number on the card is consistent with every other.
enum PreviewFixtures {
    static let sampleRate = 48_000.0

    /// Plays `bars` of `pattern` (or the whole Dropout run) with `profile` and scores it.
    static func make(bpm: Double = 120,
                     mode: SessionMode = .standard,
                     bars: Int = 24,
                     patternID: String = "quarters",
                     profile: PerformerProfile,
                     seed: UInt64 = 7,
                     date: Date = Date(),
                     latencyMs: Double = 24) -> SessionSummary {
        let countInBars = 1
        var grid = TempoGrid(bpm: bpm, sampleRate: sampleRate)
        grid.originSample = Int64((Double(countInBars * grid.timeSignature.beatsPerBar) * grid.samplesPerBeat).rounded())
        let clicks = ClickSchedule(grid: grid, mode: mode, countInBars: countInBars)
        let pattern = PatternPresets.pattern(id: patternID) ?? PatternPresets.quarters
        let timeline = ExpectedTimeline(pattern: pattern, clicks: clicks)

        // Dropout runs to the end of its stages; Standard stops after `bars`.
        let beatsPerBar = grid.timeSignature.beatsPerBar
        let stopBeat = clicks.endBeat ?? bars * beatsPerBar
        let stopTime = grid.time(ofBeat: Double(stopBeat))
        let range = timeline.scoredRange(stopTime: stopTime)

        let performance = SyntheticPerformer.perform(timeline: timeline, ordinals: range, profile: profile, seed: seed)
        let match = NearestMatcher().match(hits: performance.hits, timeline: timeline, scoredRange: range)
        let meta = SessionMeta(date: date,
                               durationSeconds: Double(stopBeat) * 60 / bpm,
                               latencyMs: latencyMs,
                               audioRoute: "Speaker")
        return Scorer.summarize(match: match, timeline: timeline, meta: meta)
    }

    // MARK: Named fixtures

    /// Confetti-worthy: centred and consistent over 40 s.
    static var tight: SessionSummary {
        make(bpm: 120, bars: 24, profile: PerformerProfile(biasMs: -1, jitterSdMs: 4), seed: 1,
             date: Date(timeIntervalSinceNow: -60 * 5))
    }

    static var rushing: SessionSummary {
        make(bpm: 140, bars: 24, profile: PerformerProfile(biasMs: -18, jitterSdMs: 9, missProbability: 0.03), seed: 2,
             date: Date(timeIntervalSinceNow: -3600 * 20))
    }

    static var dragging: SessionSummary {
        make(bpm: 90, bars: 16, profile: PerformerProfile(biasMs: 14, jitterSdMs: 11, extraProbability: 0.03), seed: 3,
             date: Date(timeIntervalSinceNow: -3600 * 50))
    }

    /// Too few hits for a verdict.
    static var sparse: SessionSummary {
        make(bpm: 100, bars: 1, profile: PerformerProfile(biasMs: 3, jitterSdMs: 12, missProbability: 0.25), seed: 4,
             date: Date(timeIntervalSinceNow: -3600 * 80))
    }

    /// Dropout: solid with the click, starts dragging once it goes quiet.
    static var dropout: SessionSummary {
        // Default Dropout: 16 bars of click (64 beats), then sparse/silent. Drift from beat 40.
        make(bpm: 110, mode: .defaultDropout,
             profile: PerformerProfile(biasMs: -3, jitterSdMs: 7, driftMsPerBeat: 0.9, driftStartBeat: 40,
                                       missProbability: 0.02),
             seed: 5, date: Date(timeIntervalSinceNow: -3600 * 2))
    }

    static var all: [SessionSummary] { [dropout, tight, rushing, dragging, sparse] }

    /// A summary resembling what the fake engine just "played".
    static func forPreviewEngine(bpm: Double, dropout: Bool, beatsPlayed: Int, biasMs: Double, jitterMs: Double) -> SessionSummary {
        let bars = max(1, beatsPlayed / 4)
        return make(bpm: bpm, mode: dropout ? .defaultDropout : .standard, bars: bars,
                    profile: PerformerProfile(biasMs: biasMs, jitterSdMs: jitterMs,
                                              driftMsPerBeat: dropout ? 0.6 : 0, driftStartBeat: 48,
                                              missProbability: 0.03),
                    seed: UInt64.random(in: 1...UInt64.max))
    }
}

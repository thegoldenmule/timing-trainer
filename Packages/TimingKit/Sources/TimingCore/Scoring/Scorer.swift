import Foundation

public enum Scorer {
    public static func consistencyScore(sdMs: Double?, thresholds: ScoringThresholds = .default) -> Int {
        guard let sd = sdMs, sd.isFinite else { return 0 }
        let raw = 100 - (sd - thresholds.consistencyPerfectSdMs) * thresholds.consistencyPointsPerMs
        return Int(min(100, max(0, raw.rounded())))
    }

    /// Builds the persisted summary from a match result.
    public static func summarize(match: MatchResult, timeline: ExpectedTimeline, meta: SessionMeta,
                                 thresholds: ScoringThresholds = .default) -> SessionSummary {
        let grid = timeline.grid
        let origin = Double(grid.originSample)
        let beatMs = 60_000 / grid.bpm
        let offsets = match.offsetsByOrdinal
        let missed = Set(match.missedOrdinals)
        let extraTimes = zip(match.hits, match.hitOutcomes).compactMap { $1 == .extra ? $0.time : nil }

        let overall = OffsetStats.compute(match.scoredRange.compactMap { offsets[$0] })
        let counts = HitCounts(expected: offsets.count + missed.count, matched: offsets.count,
                               missed: missed.count, extra: extraTimes.count)

        // Per-event records.
        var records: [HitRecord] = []
        records.reserveCapacity(offsets.count + missed.count + extraTimes.count)
        for (h, outcome) in zip(match.hits, match.hitOutcomes) {
            switch outcome {
            case .matched(let n, let ms):
                let note = timeline.note(ordinal: n)
                records.append(HitRecord(t: Float((h.time - origin) / grid.sampleRate), offsetMs: Float(ms), kind: .matched,
                                         stage: UInt8(clamping: note.stageIndex), pos: UInt8(clamping: note.patternIndex),
                                         onClick: note.onClick, levelDb: h.levelDb, riseDb: h.riseDb))
            case .extra:
                let note = timeline.note(ordinal: timeline.nearestOrdinal(to: h.time))
                records.append(HitRecord(t: Float((h.time - origin) / grid.sampleRate), offsetMs: nil, kind: .extra,
                                         stage: UInt8(clamping: note.stageIndex), pos: UInt8(clamping: note.patternIndex),
                                         onClick: false, levelDb: h.levelDb, riseDb: h.riseDb))
            case .ignored:
                break
            }
        }
        for n in match.missedOrdinals {
            let note = timeline.note(ordinal: n)
            records.append(HitRecord(t: Float((note.time - origin) / grid.sampleRate), offsetMs: nil, kind: .missed,
                                     stage: UInt8(clamping: note.stageIndex), pos: UInt8(clamping: note.patternIndex),
                                     onClick: note.onClick))
        }
        records.sort { $0.t < $1.t }

        // Per stage.
        let map = timeline.stageMap
        let scoredNotes = match.scoredRange.map { timeline.note(ordinal: $0) }
        let lastBar = scoredNotes.last?.bar ?? -1
        var stages: [StageSummary] = []
        for (i, stage) in map.stages.enumerated() {
            let start = map.startBars[i]
            let end = stage.bars.map { start + $0 - 1 } ?? max(start, lastBar)
            let notes = scoredNotes.filter { $0.stageIndex == i }
            let stageOffsets = notes.compactMap { n in offsets[n.ordinal].map { (n, $0) } }
            let stageMissed = notes.filter { missed.contains($0.ordinal) }.count
            let stageExtras = extraTimes.filter {
                timeline.note(ordinal: timeline.nearestOrdinal(to: $0)).stageIndex == i
            }.count
            let stats = OffsetStats.compute(stageOffsets.map(\.1))
            let drift = olsSlope(stageOffsets.map { (x: $0.0.beat / Double(grid.timeSignature.beatsPerBar), y: $0.1) })
            let expected = stageOffsets.count + stageMissed
            let lost = stageOffsets.contains { n, ms in
                let g = timeline.gap(around: n.ordinal)
                return abs(ms) >= thresholds.lostPulseGapFraction * grid.ms(samples: ms < 0 ? g.prev : g.next)
            } || (expected > 0 && Double(stageMissed) / Double(expected) > thresholds.lostPulseMissRate)
            stages.append(StageSummary(index: i, kind: stage.kind, bars: start...max(start, end), stats: stats,
                                       counts: HitCounts(expected: expected, matched: stageOffsets.count,
                                                         missed: stageMissed, extra: stageExtras),
                                       driftMsPerBar: drift, lostPulse: lost, reached: !notes.isEmpty))
        }

        // Per pattern position.
        let positions = timeline.pattern.notes.enumerated().map { idx, pn in
            let notes = scoredNotes.filter { $0.patternIndex == idx }
            return PositionSummary(patternIndex: idx, label: pn.label,
                                   stats: OffsetStats.compute(notes.compactMap { offsets[$0.ordinal] }),
                                   missed: notes.filter { missed.contains($0.ordinal) }.count)
        }

        let verdict = Verdict.from(stats: overall, beatMs: beatMs, thresholds: thresholds)
        let isTight = tight(overall: overall, counts: counts, stages: stages, mode: timeline.clicks.mode,
                            duration: meta.durationSeconds, thresholds: thresholds)

        return SessionSummary(id: meta.id, date: meta.date, mode: timeline.clicks.mode, bpm: grid.bpm,
                              timeSignature: grid.timeSignature, patternID: timeline.pattern.id,
                              durationSeconds: meta.durationSeconds, latencyMs: meta.latencyMs, audioRoute: meta.audioRoute,
                              overall: overall, counts: counts, verdict: verdict,
                              consistencyScore: consistencyScore(sdMs: overall?.sdMs, thresholds: thresholds),
                              isTight: isTight, stages: stages, positions: positions, hits: records)
    }

    static func tight(overall: OffsetStats?, counts: HitCounts, stages: [StageSummary], mode: SessionMode,
                      duration: Double, thresholds t: ScoringThresholds) -> Bool {
        guard let s = overall, counts.expected > 0 else { return false }
        guard counts.matched >= t.tightMinMatched, duration >= t.tightMinDurationSeconds,
              abs(s.meanMs) <= t.tightMaxAbsMeanMs, s.sdMs <= t.tightMaxSdMs,
              Double(counts.missed) / Double(counts.expected) <= t.tightMaxMissRate,
              Double(counts.extra) / Double(counts.expected) <= t.tightMaxExtraRate else { return false }
        if case .dropout = mode {
            for st in stages where st.reached {
                if st.lostPulse { return false }
                if let m = st.stats?.meanMs, abs(m) > t.tightDropoutStageMaxAbsMeanMs { return false }
            }
            guard stages.contains(where: { $0.kind == .silence && $0.reached }) else { return false }
        }
        return true
    }
}

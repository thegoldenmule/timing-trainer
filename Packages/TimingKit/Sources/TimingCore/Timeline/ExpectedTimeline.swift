import Foundation

/// One note the drummer is expected to play.
public struct ExpectedNote: Hashable, Sendable {
    /// 0 = first note at or after beat 0. Negative ordinals fall in the count-in.
    public let ordinal: Int
    /// Session samples.
    public let time: Double
    public let beat: Double
    public let bar: Int
    public let cycle: Int
    public let patternIndex: Int
    public let stageIndex: Int
    /// An audible click lands exactly on this note.
    public let onClick: Bool
}

/// Expected hit times from tempo and pattern, computed analytically (never accumulated).
public struct ExpectedTimeline: Sendable {
    public let grid: TempoGrid
    public let pattern: Pattern
    public let clicks: ClickSchedule

    public init(pattern: Pattern, clicks: ClickSchedule) {
        self.grid = clicks.grid
        self.pattern = pattern
        self.clicks = clicks
    }

    public var notesPerCycle: Int { pattern.notes.count }
    public var stageMap: StageMap { clicks.stageMap }

    public func beat(ofOrdinal n: Int) -> Double {
        let k = notesPerCycle
        let cycle = floorDiv(n, k)
        return Double(cycle * pattern.cycleBeats) + pattern.notes[floorMod(n, k)].position
    }

    public func time(ofOrdinal n: Int) -> Double { grid.time(ofBeat: beat(ofOrdinal: n)) }

    public func note(ordinal n: Int) -> ExpectedNote {
        let k = notesPerCycle
        let cycle = floorDiv(n, k)
        let idx = floorMod(n, k)
        let b = Double(cycle * pattern.cycleBeats) + pattern.notes[idx].position
        let bar = Int((b / Double(grid.timeSignature.beatsPerBar)).rounded(.down))
        let wholeBeat = b.rounded()
        let onClick = abs(b - wholeBeat) < 1e-9 && clicks.isAudible(beat: Int(wholeBeat))
        return ExpectedNote(ordinal: n, time: grid.time(ofBeat: b), beat: b, bar: bar, cycle: cycle,
                            patternIndex: idx, stageIndex: stageMap.stageIndex(forBar: bar), onClick: onClick)
    }

    /// Ordinal whose expected time is nearest `t` (ties go to the earlier note).
    public func nearestOrdinal(to t: Double) -> Int {
        let k = notesPerCycle
        let c = Int((grid.beat(atTime: t) / Double(pattern.cycleBeats)).rounded(.down))
        var best = (c - 1) * k
        var bestDist = Double.infinity
        for n in ((c - 1) * k)..<((c + 2) * k) {
            let d = abs(time(ofOrdinal: n) - t)
            if d < bestDist { best = n; bestDist = d }
        }
        return best
    }

    /// Samples to the previous and next expected notes.
    public func gap(around n: Int) -> (prev: Double, next: Double) {
        let t = time(ofOrdinal: n)
        return (t - time(ofOrdinal: n - 1), time(ofOrdinal: n + 1) - t)
    }

    /// Notes with time in [t0, t1).
    public func notes(from t0: Double, to t1: Double) -> [ExpectedNote] {
        guard t1 > t0 else { return [] }
        var n = nearestOrdinal(to: t0)
        while time(ofOrdinal: n) >= t0 { n -= 1 }
        n += 1
        var out: [ExpectedNote] = []
        while time(ofOrdinal: n) < t1 {
            out.append(note(ordinal: n))
            n += 1
        }
        return out
    }

    /// One past the last ordinal before the mode's own end (Dropout); nil for Standard.
    public var endOrdinal: Int? {
        guard let endBeat = clicks.endBeat else { return nil }
        let endTime = grid.time(ofBeat: Double(endBeat))
        var n = nearestOrdinal(to: endTime)
        while time(ofOrdinal: n) >= endTime - 1e-6 { n -= 1 }
        return n + 1
    }

    /// Ordinals to score when the session stopped at `stopTime`: from 0 up to the
    /// last note whose half-gap window closed before the stop, so stopping is never a miss.
    public func scoredRange(stopTime: Double) -> Range<Int> {
        var n = nearestOrdinal(to: stopTime) + 1
        while n >= 0 && time(ofOrdinal: n) + 0.5 * gap(around: n).next > stopTime { n -= 1 }
        var upper = n + 1
        if let end = endOrdinal { upper = min(upper, end) }
        return 0..<max(0, upper)
    }
}

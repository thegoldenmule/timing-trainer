import Foundation

/// The default step-down stages from docs/PLAN.md, for the fake engine only.
/// The last stage (silence) runs until the user stops.
/// The real schedule comes from TimingCore's `ClickSchedule`.
enum PreviewDropout {
    struct Stage {
        let name: String
        let bars: Int
        let audible: (_ beatInBar: Int, _ barInStage: Int) -> Bool
    }

    static let stages: [Stage] = [
        Stage(name: "QUARTERS", bars: 4) { _, _ in true },
        Stage(name: "HALF NOTES", bars: 4) { b, _ in b % 2 == 0 },
        Stage(name: "WHOLE NOTES", bars: 4) { b, _ in b == 0 },
        Stage(name: "EVERY TWO BARS", bars: 4) { b, bar in b == 0 && bar % 2 == 0 },
        Stage(name: "SILENCE", bars: 8) { _, _ in false },
    ]

    /// (stage index, bar within stage) for a bar. Past the listed bars, the
    /// last stage continues.
    static func locate(bar: Int) -> (Int, Int)? {
        guard bar >= 0 else { return nil }
        var start = 0
        for (i, stage) in stages.enumerated() {
            if bar < start + stage.bars { return (i, bar - start) }
            start += stage.bars
        }
        let last = stages.count - 1
        return (last, bar - (start - stages[last].bars))
    }

    static func isAudible(beat: Int, beatsPerBar: Int = 4) -> Bool {
        guard beat >= 0 else { return true }
        guard let (i, barInStage) = locate(bar: beat / beatsPerBar) else { return false }
        return stages[i].audible(beat % beatsPerBar, barInStage)
    }

    static func label(beat: Int, beatsPerBar: Int = 4) -> String? {
        guard beat >= 0, let (i, _) = locate(bar: beat / beatsPerBar) else { return nil }
        return "STAGE \(i + 1) · \(stages[i].name)"
    }
}

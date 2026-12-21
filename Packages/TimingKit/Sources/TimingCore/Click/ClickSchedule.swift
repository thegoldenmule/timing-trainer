/// Which beats get an audible click, and when. Decides only what is *heard*;
/// what the drummer is expected to play comes from `ExpectedTimeline`.
public struct ClickSchedule: Hashable, Sendable {
    public let grid: TempoGrid
    public let mode: SessionMode
    public let countInBars: Int
    public let stageMap: StageMap

    public init(grid: TempoGrid, mode: SessionMode, countInBars: Int = 1) {
        self.grid = grid
        self.mode = mode
        self.countInBars = max(0, countInBars)
        self.stageMap = StageMap(mode: mode)
    }

    public var beatsPerBar: Int { grid.timeSignature.beatsPerBar }
    public var countInBeats: Int { countInBars * beatsPerBar }
    /// First click beat (negative: the count-in).
    public var firstBeat: Int { -countInBeats }

    /// One past the last scored beat when the mode ends by itself (Dropout); nil for Standard.
    public var endBeat: Int? { stageMap.totalBars.map { $0 * beatsPerBar } }

    public func bar(ofBeat beat: Int) -> Int { floorDiv(beat, beatsPerBar) }

    public func isAudible(beat: Int) -> Bool {
        if beat < firstBeat { return false }
        if beat < 0 { return true }
        if let end = endBeat, beat >= end { return false }
        let bar = bar(ofBeat: beat)
        let beatInBar = beat - bar * beatsPerBar
        let stage = stageMap.stages[stageMap.stageIndex(forBar: bar)]
        switch stage.kind {
        case .quarters, .continuous: return true
        case .halves: return beatInBar % 2 == 0
        case .wholes: return beatInBar == 0
        case .everyTwoBars: return beatInBar == 0 && stageMap.barInStage(bar) % 2 == 0
        case .silence: return false
        }
    }

    /// Stage index of a scored beat; nil during the count-in.
    public func stageIndex(forBeat beat: Int) -> Int? {
        beat < 0 ? nil : stageMap.stageIndex(forBar: bar(ofBeat: beat))
    }

    /// Eyebrow label for the live screen, e.g. "STAGE 3 · WHOLE NOTES"; nil in Standard mode and the count-in.
    public func stageLabel(forBeat beat: Int) -> String? {
        guard case .dropout = mode, let i = stageIndex(forBeat: beat) else { return nil }
        return "STAGE \(i + 1) · \(stageMap.stages[i].kind.displayName)"
    }

    /// Audible clicks with beat in [fromBeat, toBeat). The audio engine pulls these in lookahead windows.
    public func clicks(fromBeat: Int, toBeat: Int) -> [ClickEvent] {
        var lo = max(fromBeat, firstBeat)
        var hi = toBeat
        if let end = endBeat { hi = min(hi, end) }
        guard lo < hi else { return [] }
        var out: [ClickEvent] = []
        out.reserveCapacity(hi - lo)
        while lo < hi {
            if isAudible(beat: lo) {
                let t = grid.time(ofBeat: Double(lo)).rounded()
                out.append(ClickEvent(beat: lo, sampleTime: Int64(t),
                                      accent: floorMod(lo, beatsPerBar) == 0,
                                      stageIndex: stageIndex(forBeat: lo)))
            }
            lo += 1
        }
        return out
    }
}

@inlinable func floorDiv(_ a: Int, _ b: Int) -> Int {
    let q = a / b
    return (a % b != 0 && ((a < 0) != (b < 0))) ? q - 1 : q
}

@inlinable func floorMod(_ a: Int, _ b: Int) -> Int { a - floorDiv(a, b) * b }

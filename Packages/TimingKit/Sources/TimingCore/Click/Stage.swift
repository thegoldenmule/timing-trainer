/// A stage of the click. Standard mode is a single `.continuous` stage.
public enum StageKind: String, Codable, Hashable, Sendable {
    case quarters, halves, wholes, everyTwoBars, silence, continuous

    /// Short caps label for the live eyebrow.
    public var displayName: String {
        switch self {
        case .quarters: return "QUARTER NOTES"
        case .halves: return "HALF NOTES"
        case .wholes: return "WHOLE NOTES"
        case .everyTwoBars: return "EVERY TWO BARS"
        case .silence: return "SILENCE"
        case .continuous: return "CLICK"
        }
    }
}

public struct Stage: Codable, Hashable, Sendable {
    public var kind: StageKind
    /// nil = until stop (only valid for the last stage).
    public var bars: Int?
    public init(kind: StageKind, bars: Int?) {
        self.kind = kind
        self.bars = bars
    }
}

public enum SessionMode: Codable, Hashable, Sendable {
    case standard
    case dropout(stages: [Stage])

    /// quarters 4 → halves 4 → wholes 4 → every two bars 4 → silence until the
    /// user stops. The click steps straight from one rate to the next (no
    /// volume fade), and like every session it only ends when the user stops it.
    public static let defaultDropoutStages: [Stage] = [
        Stage(kind: .quarters, bars: 4), Stage(kind: .halves, bars: 4), Stage(kind: .wholes, bars: 4),
        Stage(kind: .everyTwoBars, bars: 4), Stage(kind: .silence, bars: nil),
    ]
    public static let defaultDropout = SessionMode.dropout(stages: defaultDropoutStages)

    public var stages: [Stage] {
        switch self {
        case .standard: return [Stage(kind: .continuous, bars: nil)]
        case .dropout(let s): return s
        }
    }
}

/// Maps scored bars (bar 0 = first scored bar) to stages.
public struct StageMap: Hashable, Sendable {
    public let stages: [Stage]
    /// First bar of each stage.
    public let startBars: [Int]

    public init(mode: SessionMode) {
        var s = mode.stages
        if s.isEmpty { s = [Stage(kind: .continuous, bars: nil)] }
        stages = s
        var starts: [Int] = []
        var bar = 0
        for stage in s {
            starts.append(bar)
            bar += stage.bars ?? 0
        }
        startBars = starts
    }

    /// Total scored bars, or nil if the last stage runs until stop.
    public var totalBars: Int? {
        guard let last = stages.last, let lastBars = last.bars else { return nil }
        return startBars[startBars.count - 1] + lastBars
    }

    /// Stage of a scored bar. Negative bars map to stage 0; bars past the end map to the last stage.
    public func stageIndex(forBar bar: Int) -> Int {
        var index = 0
        for (i, start) in startBars.enumerated() where bar >= start {
            if let b = stages[i].bars, b == 0 { continue }
            index = i
        }
        return index
    }

    /// Bar within its stage.
    public func barInStage(_ bar: Int) -> Int { bar - startBars[stageIndex(forBar: bar)] }
}

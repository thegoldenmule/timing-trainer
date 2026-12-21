import TimingCore

/// A click to hand to the output player, in session samples.
public struct ScheduledClick: Hashable, Sendable {
    public var sessionSample: Int64
    public var sound: ClickSoundID
    public var beat: Int
    public init(sessionSample: Int64, sound: ClickSoundID, beat: Int) {
        self.sessionSample = sessionSample
        self.sound = sound
        self.beat = beat
    }
}

/// Returns the audible clicks for beats in `fromBeat..<toBeat`. Stream A's
/// `ClickSchedule` provides this; tests use a closure.
public protocol ClickSource {
    func clicks(fromBeat: Int, toBeat: Int) -> [ClickEvent]
}

public struct ClosureClickSource: ClickSource {
    private let body: (Int, Int) -> [ClickEvent]
    public init(_ body: @escaping (Int, Int) -> [ClickEvent]) { self.body = body }
    public func clicks(fromBeat: Int, toBeat: Int) -> [ClickEvent] { body(fromBeat, toBeat) }
}

/// Turns a click source into lookahead windows for the player. Each beat is
/// requested exactly once, in order, so clicks are never scheduled twice or
/// skipped (except deliberately, when one would already be late).
public struct ClickScheduler {
    public let grid: TempoGrid
    public var lookaheadSeconds: Double
    public private(set) var nextBeat: Int
    public let endBeat: Int?
    public private(set) var lateSkipped = 0
    private let source: ClickSource

    /// `firstBeat` is negative when there's a count-in.
    public init(grid: TempoGrid, source: ClickSource, firstBeat: Int, endBeat: Int? = nil, lookaheadSeconds: Double = 1.5) {
        self.grid = grid
        self.source = source
        self.nextBeat = firstBeat
        self.endBeat = endBeat
        self.lookaheadSeconds = lookaheadSeconds
    }

    public var isFinished: Bool { endBeat.map { nextBeat >= $0 } ?? false }

    /// Call periodically (e.g. every 100 ms) with the player's current
    /// session sample. Clicks closer than `minLeadSamples` to now are dropped
    /// and counted in `lateSkipped`, since playing them would shift them.
    public mutating func tick(nowSample: Int64, minLeadSamples: Int64) -> [ScheduledClick] {
        let horizon = Double(nowSample) + lookaheadSeconds * grid.sampleRate
        var upTo = Int(grid.beat(atTime: horizon).rounded(.down)) + 1
        if let e = endBeat { upTo = min(upTo, e) }
        guard upTo > nextBeat else { return [] }
        let events = source.clicks(fromBeat: nextBeat, toBeat: upTo)
        nextBeat = upTo
        var out: [ScheduledClick] = []
        out.reserveCapacity(events.count)
        for e in events {
            if e.sampleTime < nowSample + minLeadSamples { lateSkipped += 1; continue }
            out.append(ScheduledClick(sessionSample: e.sampleTime, sound: e.accent ? .accent : .normal, beat: e.beat))
        }
        return out
    }
}

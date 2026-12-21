import Foundation

/// One note of a pattern. `position` is in beats from the start of the cycle.
public struct PatternNote: Codable, Hashable, Sendable {
    public var position: Double
    /// Count label, e.g. "1", "&", "trip", "a".
    public var label: String
    public init(position: Double, label: String) {
        self.position = position
        self.label = label
    }
}

/// What the drummer plays, as onset positions over a repeating cycle.
/// Rests are simply positions that aren't listed. With one mic, notes played
/// together (kick + hat) collapse into one onset position.
public struct Pattern: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Length of the repeating cycle in beats: 1 = per-beat pattern, 4 = one 4/4 bar.
    public var cycleBeats: Int
    /// Sorted, unique, each in [0, cycleBeats).
    public var notes: [PatternNote]

    public init(id: String, name: String, cycleBeats: Int, notes: [PatternNote]) {
        self.id = id
        self.name = name
        self.cycleBeats = cycleBeats
        self.notes = notes
    }

    public var notesPerCycle: Int { notes.count }

    public func validate(in timeSignature: TimeSignature = .fourFour) throws {
        guard cycleBeats > 0 else { throw PatternError.invalidCycle }
        guard !notes.isEmpty else { throw PatternError.empty }
        let bpb = timeSignature.beatsPerBar
        guard bpb % cycleBeats == 0 || cycleBeats % bpb == 0 else { throw PatternError.polymetric }
        var previous: Double?
        for note in notes {
            guard note.position.isFinite, note.position >= 0, note.position < Double(cycleBeats) else {
                throw PatternError.outOfRange
            }
            if let p = previous {
                if abs(note.position - p) < 1e-9 { throw PatternError.duplicate }
                if note.position < p { throw PatternError.unsorted }
            }
            previous = note.position
        }
    }
}

public enum PatternError: Error, Hashable, Sendable {
    case invalidCycle, empty, outOfRange, duplicate, unsorted, polymetric
}

public enum PatternPresets {
    public static let quarters = Pattern(id: "quarters", name: "Quarters", cycleBeats: 1,
                                         notes: [PatternNote(position: 0, label: "1")])
    public static let eighths = Pattern(id: "eighths", name: "Eighths", cycleBeats: 1,
                                        notes: [PatternNote(position: 0, label: "1"), PatternNote(position: 0.5, label: "&")])
    public static let triplets = Pattern(id: "triplets", name: "Triplets", cycleBeats: 1,
                                         notes: [PatternNote(position: 0, label: "1"),
                                                 PatternNote(position: 1.0 / 3, label: "trip"),
                                                 PatternNote(position: 2.0 / 3, label: "let")])
    public static let sixteenths = Pattern(id: "sixteenths", name: "Sixteenths", cycleBeats: 1,
                                           notes: [PatternNote(position: 0, label: "1"), PatternNote(position: 0.25, label: "e"),
                                                   PatternNote(position: 0.5, label: "&"), PatternNote(position: 0.75, label: "a")])

    /// Swung eighths. `ratio` is long:short: 1 = straight, 1.5 puts the "&" at 0.6, 2 = triplet swing.
    public static func swungEighths(ratio: Double) -> Pattern {
        Pattern(id: String(format: "swing-%.2f", ratio), name: "Swung eighths", cycleBeats: 1,
                notes: [PatternNote(position: 0, label: "1"), PatternNote(position: ratio / (1 + ratio), label: "&")])
    }

    /// Kick + snare onsets of a basic rock beat over one 4/4 bar (rests at 1& and 4&... see positions).
    public static let rockBasic = Pattern(id: "rock-basic", name: "Basic rock", cycleBeats: 4,
                                          notes: [PatternNote(position: 0, label: "1"), PatternNote(position: 1, label: "2"),
                                                  PatternNote(position: 2, label: "3"), PatternNote(position: 2.5, label: "3&"),
                                                  PatternNote(position: 3, label: "4")])

    public static let all: [Pattern] = [quarters, eighths, triplets, sixteenths, swungEighths(ratio: 2), rockBasic]

    /// Resolves a pattern id, including "swing-<ratio>" ids.
    public static func pattern(id: String) -> Pattern? {
        if let p = all.first(where: { $0.id == id }) { return p }
        if id.hasPrefix("swing-"), let r = Double(id.dropFirst("swing-".count)), r > 0, r.isFinite {
            return swungEighths(ratio: r)
        }
        return nil
    }
}

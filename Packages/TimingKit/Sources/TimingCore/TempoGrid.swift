/// Shared time base. All times are session samples (Double) at `sampleRate`.
/// Sample 0 is when the click player starts; `originSample` is beat 0, the
/// first scored downbeat (the count-in uses negative beats).
public struct TimeSignature: Codable, Hashable, Sendable {
    public var beatsPerBar: Int
    public var beatUnit: Int
    public init(beatsPerBar: Int = 4, beatUnit: Int = 4) {
        self.beatsPerBar = beatsPerBar
        self.beatUnit = beatUnit
    }
    public static let fourFour = TimeSignature()
}

public struct TempoGrid: Codable, Hashable, Sendable {
    public var bpm: Double
    public var sampleRate: Double
    public var originSample: Int64
    public var timeSignature: TimeSignature

    public init(bpm: Double, sampleRate: Double, originSample: Int64 = 0, timeSignature: TimeSignature = .fourFour) {
        self.bpm = bpm
        self.sampleRate = sampleRate
        self.originSample = originSample
        self.timeSignature = timeSignature
    }

    public var samplesPerBeat: Double { sampleRate * 60 / bpm }

    /// Computed directly from the beat index; never accumulate.
    public func time(ofBeat beat: Double) -> Double { Double(originSample) + beat * samplesPerBeat }
    public func beat(atTime t: Double) -> Double { (t - Double(originSample)) / samplesPerBeat }
    public func ms(samples: Double) -> Double { samples / sampleRate * 1000 }
    public func samples(ms: Double) -> Double { ms / 1000 * sampleRate }
}

import SessionKit
import TimingCore

/// Maps the host clock to the session's beat position, offset by the output
/// latency so the visuals line up with what the drummer hears.
struct BeatClock {
    let live: LiveSession

    /// Beat position at a host time. Negative during the count-in; beat 0 is
    /// the first scored downbeat.
    func beat(atHost host: UInt64) -> Double {
        let seconds = HostClock.seconds(from: live.startHostTime, to: host, ticksPerSecond: live.hostTicksPerSecond)
        let sample = seconds * live.grid.sampleRate - live.outputLatencySamples
        return live.grid.beat(atTime: sample)
    }

    var beatMs: Double { 60_000 / live.grid.bpm }

    /// Beats before the first count-in click have no pulse.
    func hasStarted(beat: Double) -> Bool { beat >= -Double(live.countInBeats) }

    func isCountIn(beat: Double) -> Bool { hasStarted(beat: beat) && beat < 0 }

    func isAudible(beat: Double) -> Bool {
        let b = Int(beat.rounded(.down))
        return b < 0 || live.isAudible(b)
    }

    func isDownbeat(beat: Double) -> Bool {
        let bpb = live.grid.timeSignature.beatsPerBar
        let b = Int(beat.rounded(.down))
        return ((b % bpb) + bpb) % bpb == 0
    }
}

import Foundation

/// Maps input-node frame positions onto the session timeline.
///
/// Session sample 0 is host time `startHostTime` (when the click player
/// starts). Each input block carries its first frame's sample time and host
/// time. Host time is converted to session samples either at the nominal
/// rate, or — once the engine feeds player render timestamps through
/// `ingestOutputTimestamp` — through a fit of the output clock, so a small
/// hardware-vs-host rate mismatch can't accumulate.
///
/// Clock models:
/// - `.shared` (built-in speaker/mic, wired): input and output run on one
///   hardware clock, so `session = inputFrame + K` exactly. K is the running
///   mean over every block, so host-time jitter averages out without bound
///   and the slope can't wander. Use whenever the route allows.
/// - `.independent` (e.g. Bluetooth output with the built-in mic): a
///   least-squares line `host = a + b·frame` over the most recent blocks.
///
/// A jump in sample time, or host time disagreeing with the model by more than
/// `maxHostErrorSeconds`, is a discontinuity: the model restarts and
/// `discontinuityCount` increases.
public struct TimelineMapper: Sendable {
    public enum ClockModel: Sendable { case shared, independent }

    public let startHostTime: UInt64
    public let ticksPerSecond: Double
    public let sampleRate: Double
    public let clockModel: ClockModel
    public var window: Int
    public var maxHostErrorSeconds: Double
    public private(set) var discontinuityCount = 0

    // Independent model: points relative to an anchor for precision.
    private var anchorFrame: Double = 0
    private var anchorHost: UInt64 = 0
    private var xs: [Double] = []
    private var ys: [Double] = []
    private var next = 0
    private var fitA: Double = 0   // host ticks relative to anchorHost at anchorFrame
    private var fitB: Double       // ticks per frame
    // Shared model: K = session − frame, running mean.
    private var kSum: Double = 0
    private var kCount: Double = 0
    private var kAnchor: Double = 0
    // Output clock: host ticks (rel. start) = c + d·sessionSample.
    private var outN = 0.0, outSx = 0.0, outSy = 0.0, outSxx = 0.0, outSxy = 0.0
    private var outC: Double = 0
    private var outD: Double

    private var expectedNextFrame: Double?
    private var hasAnchor = false

    public init(startHostTime: UInt64, ticksPerSecond: Double, sampleRate: Double, clockModel: ClockModel = .independent,
                window: Int = 256, maxHostErrorSeconds: Double = 0.002) {
        self.startHostTime = startHostTime
        self.ticksPerSecond = ticksPerSecond
        self.sampleRate = sampleRate
        self.clockModel = clockModel
        self.window = window
        self.maxHostErrorSeconds = maxHostErrorSeconds
        fitB = ticksPerSecond / sampleRate
        outD = ticksPerSecond / sampleRate
        xs.reserveCapacity(window)
        ys.reserveCapacity(window)
    }

    // MARK: Output clock

    /// A (session sample, host time) pair for the output, e.g. from
    /// `playerTime(forNodeTime: lastRenderTime)`. Optional.
    public mutating func ingestOutputTimestamp(sessionSample s: Double, hostTime: UInt64) {
        let y = Double(Int64(bitPattern: hostTime &- startHostTime))
        outN += 1; outSx += s; outSy += y; outSxx += s * s; outSxy += s * y
        if outN >= 2 {
            let den = outN * outSxx - outSx * outSx
            if den > 0 {
                outD = (outN * outSxy - outSx * outSy) / den
                outC = (outSy - outD * outSx) / outN
            }
        } else {
            outC = y - outD * s
        }
    }

    private func sessionSample(forRelativeHostTicks t: Double) -> Double { (t - outC) / outD }
    private func relativeHostTicks(forSessionSample s: Double) -> Double { outC + outD * s }

    // MARK: Input blocks

    /// Adds a block. Returns true if it was a discontinuity (the model restarted).
    @discardableResult
    public mutating func ingest(_ block: BlockMeta) -> Bool {
        let hostRel = Double(Int64(bitPattern: block.hostTime &- startHostTime))
        var discontinuity = false
        if hasAnchor {
            if let e = expectedNextFrame, abs(block.inputSampleTime - e) > 1 {
                discontinuity = true
            } else if pointCount >= 4 {
                let predicted = sessionSample(forInputFrame: block.inputSampleTime)
                let observed = sessionSample(forRelativeHostTicks: hostRel)
                if abs(observed - predicted) / sampleRate > maxHostErrorSeconds { discontinuity = true }
            }
        }
        if !hasAnchor || discontinuity {
            if discontinuity { discontinuityCount += 1 }
            anchorFrame = block.inputSampleTime
            anchorHost = block.hostTime
            xs.removeAll(keepingCapacity: true)
            ys.removeAll(keepingCapacity: true)
            next = 0
            fitA = 0
            fitB = ticksPerSecond / sampleRate
            kSum = 0; kCount = 0
            kAnchor = sessionSample(forRelativeHostTicks: hostRel) - block.inputSampleTime
            hasAnchor = true
        }
        switch clockModel {
        case .shared:
            kSum += sessionSample(forRelativeHostTicks: hostRel) - block.inputSampleTime - kAnchor
            kCount += 1
        case .independent:
            let x = block.inputSampleTime - anchorFrame
            let y = Double(Int64(bitPattern: block.hostTime &- anchorHost))
            if xs.count < window { xs.append(x); ys.append(y) } else { xs[next] = x; ys[next] = y; next = (next + 1) % window }
            refit()
        }
        expectedNextFrame = block.inputSampleTime + Double(block.frames)
        return discontinuity
    }

    private var pointCount: Int { clockModel == .shared ? Int(kCount) : xs.count }

    private mutating func refit() {
        let n = Double(xs.count)
        guard xs.count >= 2 else { fitA = ys.first ?? 0; return }
        var mx = 0.0, my = 0.0
        for i in xs.indices { mx += xs[i]; my += ys[i] }
        mx /= n; my /= n
        var sxx = 0.0, sxy = 0.0
        for i in xs.indices { let dx = xs[i] - mx; sxx += dx * dx; sxy += dx * (ys[i] - my) }
        if sxx > 0 { fitB = sxy / sxx }
        fitA = my - fitB * mx
    }

    /// Session sample for a (fractional) input frame position.
    public func sessionSample(forInputFrame f: Double) -> Double {
        switch clockModel {
        case .shared:
            return f + kAnchor + (kCount > 0 ? kSum / kCount : 0)
        case .independent:
            let anchorRel = Double(Int64(bitPattern: anchorHost &- startHostTime))
            return sessionSample(forRelativeHostTicks: anchorRel + fitA + fitB * (f - anchorFrame))
        }
    }

    /// Inverse mapping: input frame for a session sample.
    public func inputFrame(forSessionSample s: Double) -> Double {
        switch clockModel {
        case .shared:
            return s - kAnchor - (kCount > 0 ? kSum / kCount : 0)
        case .independent:
            let anchorRel = Double(Int64(bitPattern: anchorHost &- startHostTime))
            return anchorFrame + (relativeHostTicks(forSessionSample: s) - anchorRel - fitA) / fitB
        }
    }

    public var isReady: Bool { hasAnchor }
}

import XCTest
@testable import AudioCore

final class DSPTests: XCTestCase {
    let fs = 48_000.0

    /// Measured steady-state gain of a sine through the filter, in dB.
    func measuredGainDb(_ f: Biquad, frequency: Double) -> Double {
        var filt = f
        let n = Int(fs * 0.25)
        var eIn = 0.0, eOut = 0.0
        for i in 0..<n {
            let x = Float(sin(2 * Double.pi * frequency * Double(i) / fs))
            let y = filt.process(x)
            if i > n / 2 { eIn += Double(x * x); eOut += Double(y * y) }   // RMS, not sampled peaks
        }
        return 10 * log10(eOut / eIn)
    }

    func testFilterResponsesMatchAnalytic() {
        let cases: [(Biquad, [Double])] = [
            (.highPass(frequency: 120, sampleRate: fs), [40, 120, 1000, 5000]),
            (.lowPass(frequency: 2000, sampleRate: fs), [200, 2000, 8000]),
            (.bandPass(frequency: 2500, q: 3, sampleRate: fs), [1000, 2500, 6000]),
            (.notch(frequency: 2500, q: 3, sampleRate: fs), [1000, 2000, 4000]),
        ]
        for (f, freqs) in cases {
            for fr in freqs {
                let analytic = 20 * log10(f.magnitude(at: fr, sampleRate: fs))
                XCTAssertEqual(measuredGainDb(f, frequency: fr), analytic, accuracy: 0.5, "at \(fr) Hz")
            }
        }
        let hp = Biquad.highPass(frequency: 120, sampleRate: fs)
        XCTAssertEqual(20 * log10(hp.magnitude(at: 120, sampleRate: fs)), -3.01, accuracy: 0.05)
        XCTAssertEqual(20 * log10(hp.magnitude(at: 1000, sampleRate: fs)), 0, accuracy: 0.1)
        let notch = Biquad.notch(frequency: 2500, q: 3, sampleRate: fs)
        XCTAssertLessThan(20 * log10(notch.magnitude(at: 2500, sampleRate: fs)), -60)
    }

    func testRobustStats() {
        let x: [Double] = [1, 2, 3, 4, 100]
        XCTAssertEqual(RobustStats.median(x), 3)
        XCTAssertEqual(RobustStats.mad(x), 1)
        XCTAssertEqual(RobustStats.robustSigma(x)!, 1.4826, accuracy: 1e-9)
        XCTAssertEqual(RobustStats.trimmedMean(x, fraction: 0.2)!, 3, accuracy: 1e-9)
        XCTAssertEqual(RobustStats.median([4, 1, 3, 2]), 2.5)
        XCTAssertEqual(RobustStats.standardDeviation([2, 4, 4, 4, 5, 5, 7, 9])!, 2.138, accuracy: 1e-3)
        XCTAssertNil(RobustStats.median([]))
    }

    func testRollingQuantileMatchesBatch() {
        var rng = SplitMix64(seed: 3)
        var rq = RollingQuantile(capacity: 50)
        var window: [Double] = []
        for _ in 0..<500 {
            let v = rng.nextGaussian()
            rq.push(v)
            window.append(v)
            if window.count > 50 { window.removeFirst() }
            XCTAssertEqual(rq.median!, RobustStats.median(window)!, accuracy: 1e-12)
        }
    }

    func testEnvelopeAndMovingRMS() {
        var env = EnvelopeFollower(attackSeconds: 0.0001, releaseSeconds: 0.01, sampleRate: fs)
        for _ in 0..<100 { _ = env.process(1) }
        XCTAssertGreaterThan(env.value, 0.99)
        for _ in 0..<480 { _ = env.process(0) }   // one time constant
        XCTAssertEqual(Double(env.value), exp(-1), accuracy: 0.02)
        var rms = MovingRMS(length: 24)
        var last: Float = 0
        for i in 0..<480 { last = rms.process(Float(sin(2 * Double.pi * 2000 * Double(i) / fs))) }
        XCTAssertEqual(Double(last), 1 / 2.0.squareRoot(), accuracy: 0.01)
    }
}

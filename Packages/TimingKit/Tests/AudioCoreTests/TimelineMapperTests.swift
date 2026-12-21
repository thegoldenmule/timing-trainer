import XCTest
@testable import AudioCore

final class TimelineMapperTests: XCTestCase {
    let fs = 48_000.0, tps = 1_000_000_000.0
    let t0: UInt64 = 5_000_000_000

    /// Host time of session sample s, with jitter.
    func host(_ s: Double, jitter: Double, rng: inout SplitMix64) -> UInt64 {
        UInt64(Double(t0) + (s / fs + jitter * rng.nextGaussian()) * tps)
    }

    func testJitterIsSmoothedBelow20Microseconds() {
        var m = TimelineMapper(startHostTime: t0, ticksPerSecond: tps, sampleRate: fs)
        var rng = SplitMix64(seed: 11)
        let inputStart = 9_000.0, sessionOffset = 1_234.5   // input frame 9000 ↔ session 1234.5
        var maxErr = 0.0
        for b in 0..<2000 {
            let f = inputStart + Double(b * 256)
            let s = sessionOffset + Double(b * 256)
            XCTAssertFalse(m.ingest(BlockMeta(inputSampleTime: f, hostTime: host(s, jitter: 50e-6, rng: &rng), frames: 256)))
            if b > 100 {
                let probe = f + 100
                let err = abs(m.sessionSample(forInputFrame: probe) - (s + 100)) / fs * 1000
                maxErr = max(maxErr, err)
                XCTAssertEqual(m.inputFrame(forSessionSample: m.sessionSample(forInputFrame: probe)), probe, accuracy: 1e-6)
            }
        }
        XCTAssertLessThan(maxErr, 0.02, "max mapping error \(maxErr) ms")
        XCTAssertEqual(m.discontinuityCount, 0)
    }

    func testDetectsSampleJumpAndHostJump() {
        var m = TimelineMapper(startHostTime: t0, ticksPerSecond: tps, sampleRate: fs)
        var rng = SplitMix64(seed: 2)
        var f = 0.0, s = 0.0
        for _ in 0..<50 { m.ingest(BlockMeta(inputSampleTime: f, hostTime: host(s, jitter: 0, rng: &rng), frames: 256)); f += 256; s += 256 }
        // Dropped block: input sample time skips 256 frames (session time moves on too).
        f += 256; s += 256
        XCTAssertTrue(m.ingest(BlockMeta(inputSampleTime: f, hostTime: host(s, jitter: 0, rng: &rng), frames: 256)))
        f += 256; s += 256
        for _ in 0..<20 { XCTAssertFalse(m.ingest(BlockMeta(inputSampleTime: f, hostTime: host(s, jitter: 0, rng: &rng), frames: 256))); f += 256; s += 256 }
        XCTAssertEqual(m.sessionSample(forInputFrame: f - 100), s - 100, accuracy: 0.01)
        // Host clock jumps by 5 ms with contiguous frames.
        s += 0.005 * fs
        XCTAssertTrue(m.ingest(BlockMeta(inputSampleTime: f, hostTime: host(s, jitter: 0, rng: &rng), frames: 256)))
        XCTAssertEqual(m.discontinuityCount, 2)
        XCTAssertEqual(m.sessionSample(forInputFrame: f), s, accuracy: 0.01)
    }

    func testSharedClockAveragesJitterAway() {
        var m = TimelineMapper(startHostTime: t0, ticksPerSecond: tps, sampleRate: fs, clockModel: .shared)
        var rng = SplitMix64(seed: 12)
        let inputStart = 50_000.0, sessionOffset = 777.25
        for b in 0..<2000 {
            let f = inputStart + Double(b * 1024), s = sessionOffset + Double(b * 1024)
            XCTAssertFalse(m.ingest(BlockMeta(inputSampleTime: f, hostTime: host(s, jitter: 50e-6, rng: &rng), frames: 1024)))
        }
        let err = abs(m.sessionSample(forInputFrame: inputStart + 10) - (sessionOffset + 10)) / fs * 1000
        XCTAssertLessThan(err, 0.003, "shared-clock offset error \(err) ms after 2000 blocks")
    }

    func testOutputClockFitRemovesRateMismatch() {
        // Audio clock 50 ppm fast relative to the host clock, over 10 minutes.
        let ppm = 50e-6, trueRate = fs * (1 + ppm)
        func hostAt(_ s: Double) -> UInt64 { UInt64(Double(t0) + s / trueRate * tps) }
        for useOutput in [false, true] {
            var m = TimelineMapper(startHostTime: t0, ticksPerSecond: tps, sampleRate: fs, clockModel: .shared)
            var s = 0.0
            while s < 600 * fs {
                m.ingest(BlockMeta(inputSampleTime: 9_000 + s, hostTime: hostAt(s), frames: 4800))
                if useOutput { m.ingestOutputTimestamp(sessionSample: s, hostTime: hostAt(s)) }
                s += 4800
            }
            let errMs = abs(m.sessionSample(forInputFrame: 9_000 + s) - s) / fs * 1000
            if useOutput { XCTAssertLessThan(errMs, 0.01) } else { XCTAssertGreaterThan(errMs, 10, "nominal rate drifts") }
        }
    }
}

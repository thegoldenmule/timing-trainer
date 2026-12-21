import XCTest
@testable import TimingCore

final class TempoGridTests: XCTestCase {
    func testNoAccumulatedDrift() {
        let g = TempoGrid(bpm: 137, sampleRate: 48_000, originSample: 1234)
        let t = g.time(ofBeat: 10_000)
        XCTAssertEqual(g.beat(atTime: t), 10_000, accuracy: 1e-9)
        XCTAssertEqual(t, 1234 + 10_000 * 48_000 * 60 / 137, accuracy: 1e-6)
    }

    func testAccuracyBands() {
        XCTAssertEqual(AccuracyBand(offsetMs: -9), .onBeat)
        XCTAssertEqual(AccuracyBand(offsetMs: 20), .slightlyOff)
        XCTAssertEqual(AccuracyBand(offsetMs: -40), .off)
        XCTAssertEqual(AccuracyBand(offsetMs: 80), .wayOff)
    }
}

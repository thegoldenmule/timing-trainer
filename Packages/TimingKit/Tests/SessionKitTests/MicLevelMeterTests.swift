import XCTest
@testable import SessionKit

final class MicLevelMeterTests: XCTestCase {
    func testBucketsPeaksAndWraps() {
        let m = MicLevelMeter(sampleRate: 1000, bucketSeconds: 0.01, capacity: 4)   // 10 frames per bucket
        var samples = [Float](repeating: 0.1, count: 60)
        samples[15] = -0.9                                  // bucket 1
        samples[52] = 2.0                                   // bucket 5, clamped to 1
        samples.withUnsafeBufferPointer { m.push($0) }
        XCTAssertEqual(m.snapshot(maxCount: 10), [0.1, 0.1, 0.1, 1.0])  // last 4 of 6 buckets
        XCTAssertEqual(m.snapshot(maxCount: 2), [0.1, 1.0])
    }

    func testMarksSourcesByInputFrame() {
        let m = MicLevelMeter(sampleRate: 1000, bucketSeconds: 0.01, capacity: 4)
        [Float](repeating: 0.1, count: 60).withUnsafeBufferPointer { m.push($0, startFrame: 500) }   // buckets 0-5, keeps 2-5
        m.mark(.click, atFrame: 525, frames: 14)   // buckets 2-3
        m.mark(.hit, atFrame: 531, frames: 5)      // bucket 3
        m.mark(.click, atFrame: 531, frames: 5)    // a hit wins
        m.mark(.click, atFrame: 400, frames: 20)   // long gone
        XCTAssertEqual(m.labelledSnapshot(maxCount: 9).map(\.source), [.click, .hit, .room, .room])
        XCTAssertEqual(m.labelledSnapshot(maxCount: 9).map(\.clickStart), [true, true, false, false])
    }

    func testPartialBucketCarriesOver() {
        let m = MicLevelMeter(sampleRate: 1000, bucketSeconds: 0.01, capacity: 8)
        [Float](repeating: 0.5, count: 7).withUnsafeBufferPointer { m.push($0) }
        XCTAssertTrue(m.snapshot(maxCount: 8).isEmpty)
        [Float](repeating: 0.2, count: 3).withUnsafeBufferPointer { m.push($0) }
        XCTAssertEqual(m.snapshot(maxCount: 8), [0.5])
    }
}

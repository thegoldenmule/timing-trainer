import XCTest
@testable import TimingCore

/// Hits recorded on a phone (seconds from beat 0, 120 BPM). In both sessions the
/// player paused for several beats and everything after that was thrown away.
final class PauseRecoveryTests: XCTestCase {
    private static let first: [Double] = [
        0.2676, 0.5674, 0.6336, 1.0614, 1.9762, 2.0452, 2.4715, 2.5702, 2.6629, 2.9843, 3.093,
        3.2909, 3.5516, 3.7059, 4.2047, 4.3201, 6.9781, 7.4801, 7.9812, 8.4205, 8.4933, 9.0153,
        9.518, 10.0159, 10.4978, 11.0111, 11.5091, 12.0024, 12.4948, 13.0039, 13.5032, 13.9971,
        14.4962, 15.0025, 15.5167, 16.0049, 16.4972, 17.0018, 17.4985, 18.0044, 18.5046, 19.0052,
        19.5165, 20.0033, 20.5018, 21.0147, 21.5113, 22.0192, 22.5193, 23.0014, 24.0, 24.0639,
        24.2005, 24.2663, 24.3334, 24.3976, 24.4548, 24.5308, 24.9999, 25.2296, 25.3256, 25.4529,
        25.549, 25.717, 25.7741, 25.8244, 25.9516, 26.4999, 27.0084, 27.5149, 28.0177, 28.4954,
        31.1164, 33.7549, 33.9867, 34.4901, 34.9792, 35.4814, 36.0014, 36.5019, 36.9868, 37.4758,
        37.9875, 38.5142, 39.0061, 39.4874, 40.0056, 40.4994, 41.0005, 41.5093, 42.0046, 42.4896,
        42.8222, 42.9993, 43.4974, 43.9918, 44.4855, 44.9935, 45.4918, 45.9832, 46.48, 46.9962,
        47.4643, 47.6848, 47.8209, 47.9784, 48.4774, 49.8908, 49.9688, 51.4503, 52.9801, 53.8395,
    ]
    private static let second: [Double] = [
        0.4894, 3.0947, 10.0006, 10.1399, 10.3107, 10.5005, 11.0005, 11.7989, 12.0003, 12.3356,
        12.4919, 12.5672, 12.6276, 12.6846, 12.7406, 19.5008, 19.8251, 20.5008, 21.0009, 21.4434,
        21.5009, 21.7195, 22.0011, 22.064, 22.5008, 22.6555, 23.0009, 23.5009, 27.9739, 28.4828,
        28.9916, 29.5067, 29.9973, 30.5075, 31.0076, 31.5025, 32.01, 32.5132, 32.9991, 33.4945,
        33.9904, 34.5098, 35.0099, 35.5153, 35.9998, 36.4719, 37.0031, 37.5233, 43.3374, 45.0008,
    ]

    func testPlayingAfterAPauseIsScored() {
        for (name, times, resumed) in [("first", Self.first, 68...95), ("second", Self.second, 59...72)] {
            let tl = makeTimeline()
            let hs = times.map { DetectedHit(time: tl.time(ofOrdinal: 0) + $0 * 48_000) }
            let r = AlignmentMatcher().match(hits: hs, timeline: tl, scoredRange: 0..<100)
            for n in resumed {
                XCTAssertEqual(r.offsetsByOrdinal[n] ?? .infinity, 0, accuracy: 40, "\(name) beat \(n)")
            }
            var live = LiveTracker(timeline: tl)
            let seen = Set(hs.compactMap { live.ingest($0)?.ordinal })
            XCTAssertTrue(seen.isSuperset(of: resumed), "\(name) live: \(Set(resumed).subtracting(seen).sorted())")
        }
    }

    /// Any length of pause, after steady or ragged playing.
    func testAnyPauseLength() {
        let tl = makeTimeline()
        for pause in [1, 4, 8, 16, 40, 120] {
            for sd in [5.0, 30] {
                var rng = TestRNG(state: UInt64(pause))
                let back = 60 + pause
                let hs = hits(tl, 0..<(back + 20)) { (60..<back).contains($0) ? nil : rng.gaussian(sd: sd) }
                let r = AlignmentMatcher().match(hits: hs, timeline: tl, scoredRange: 0..<(back + 20))
                XCTAssertEqual(r.offsetsByOrdinal.keys.filter { $0 >= back }.count, 20, "pause \(pause) sd \(sd)")
                XCTAssertEqual(r.missedOrdinals.count, pause, "pause \(pause) sd \(sd)")
            }
        }
    }
}

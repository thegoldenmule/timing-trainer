import XCTest
@testable import TimingCore

final class ClickScheduleTests: XCTestCase {
    let grid = TempoGrid(bpm: 120, sampleRate: 48_000, originSample: 96_000)

    func testStandardClicksEveryBeatWithAccents() {
        let s = ClickSchedule(grid: grid, mode: .standard)
        XCTAssertNil(s.endBeat)
        let clicks = s.clicks(fromBeat: -10, toBeat: 8)
        XCTAssertEqual(clicks.map(\.beat), Array(-4..<8))
        XCTAssertEqual(clicks.filter(\.accent).map(\.beat), [-4, 0, 4])
        XCTAssertEqual(clicks.first?.stageIndex, nil)
        XCTAssertEqual(clicks.last?.stageIndex, 0)
        XCTAssertNil(s.stageLabel(forBeat: 3))
    }

    func testClickSampleTimesAreRoundedGridTimes() {
        let g = TempoGrid(bpm: 137, sampleRate: 44_100, originSample: 50_000)
        let s = ClickSchedule(grid: g, mode: .standard)
        for c in s.clicks(fromBeat: 0, toBeat: 1000) {
            XCTAssertEqual(c.sampleTime, Int64(g.time(ofBeat: Double(c.beat)).rounded()))
        }
    }

    func testDefaultDropoutSilenceRunsUntilStopped() {
        let s = ClickSchedule(grid: grid, mode: .defaultDropout)
        XCTAssertNil(s.endBeat)
        XCTAssertNil(StageMap(mode: .defaultDropout).totalBars)
        XCTAssertTrue(s.clicks(fromBeat: 64, toBeat: 10_000).isEmpty)   // silence forever
        XCTAssertEqual(s.stageLabel(forBeat: 5_000), "STAGE 5 · SILENCE")
        XCTAssertNil(ExpectedTimeline(pattern: PatternPresets.quarters, clicks: s).endOrdinal)
    }

    func testDropoutAudibleBeatsPerStage() {
        let s = ClickSchedule(grid: grid, mode: .dropout24)
        XCTAssertEqual(s.endBeat, 96)
        let clicks = s.clicks(fromBeat: 0, toBeat: 1000)
        var perStage = [Int](repeating: 0, count: 5)
        for c in clicks { perStage[c.stageIndex!] += 1 }
        XCTAssertEqual(perStage, [16, 8, 4, 2, 0])
        XCTAssertFalse(s.isAudible(beat: 96))
        XCTAssertTrue(s.isAudible(beat: -1))
        XCTAssertEqual(s.stageLabel(forBeat: 40), "STAGE 3 · WHOLE NOTES")
        // everyTwoBars: bars 12 and 14 only.
        XCTAssertEqual(clicks.filter { $0.stageIndex == 3 }.map(\.beat), [48, 56])
        // halves: beats 0 and 2 of each bar.
        XCTAssertEqual(clicks.filter { $0.stageIndex == 1 }.prefix(4).map(\.beat), [16, 18, 20, 22])
    }

    func testStageMap() {
        let m = StageMap(mode: .dropout24)
        XCTAssertEqual(m.totalBars, 24)
        XCTAssertEqual(m.stageIndex(forBar: 0), 0)
        XCTAssertEqual(m.stageIndex(forBar: 4), 1)
        XCTAssertEqual(m.stageIndex(forBar: 23), 4)
        XCTAssertEqual(m.stageIndex(forBar: 99), 4)
        XCTAssertEqual(m.barInStage(13), 1)
        XCTAssertNil(StageMap(mode: .standard).totalBars)
    }
}

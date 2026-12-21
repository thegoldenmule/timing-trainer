import XCTest
@testable import TimingCore

final class ExpectedTimelineTests: XCTestCase {
    let grid = TempoGrid(bpm: 120, sampleRate: 48_000, originSample: 96_000)

    func timeline(_ p: Pattern, _ mode: SessionMode = .standard) -> ExpectedTimeline {
        ExpectedTimeline(pattern: p, clicks: ClickSchedule(grid: grid, mode: mode))
    }

    func testOrdinalToBeat() {
        XCTAssertEqual(timeline(PatternPresets.quarters).beat(ofOrdinal: 7), 7)
        let trip = timeline(PatternPresets.triplets)
        XCTAssertEqual(trip.beat(ofOrdinal: 4), 1 + 1.0 / 3, accuracy: 1e-12)
        XCTAssertEqual(trip.beat(ofOrdinal: -1), -1.0 / 3, accuracy: 1e-12)
        let rock = timeline(PatternPresets.rockBasic)
        XCTAssertEqual((0..<7).map { rock.beat(ofOrdinal: $0) }, [0, 1, 2, 2.5, 3, 4, 5])
        let n = rock.note(ordinal: 8)
        XCTAssertEqual(n.bar, 1)
        XCTAssertEqual(n.patternIndex, 3)
        XCTAssertFalse(n.onClick)
        XCTAssertTrue(rock.note(ordinal: 5).onClick)
    }

    func testNearestOrdinalAndNotes() {
        let tl = timeline(PatternPresets.eighths)
        let spb = grid.samplesPerBeat
        XCTAssertEqual(tl.nearestOrdinal(to: grid.time(ofBeat: 3.2)), 6)
        XCTAssertEqual(tl.nearestOrdinal(to: grid.time(ofBeat: 3.3)), 7)
        // Exact tie at a quarter of a beat goes to the earlier note.
        XCTAssertEqual(tl.nearestOrdinal(to: grid.time(ofBeat: 3.25)), 6)
        XCTAssertEqual(tl.notes(from: grid.time(ofBeat: 0), to: grid.time(ofBeat: 4)).count, 8)
        XCTAssertEqual(tl.gap(around: 3).prev, spb / 2, accuracy: 1e-9)
    }

    func testScoredRangeNeverCountsTheStopAsAMiss() {
        let tl = timeline(PatternPresets.quarters)
        // Stopped a quarter beat after beat 9: beat 9's window is still open.
        XCTAssertEqual(tl.scoredRange(stopTime: grid.time(ofBeat: 9.25)), 0..<9)
        XCTAssertEqual(tl.scoredRange(stopTime: grid.time(ofBeat: 9.5)), 0..<10)
        // Stopped during count-in.
        XCTAssertEqual(tl.scoredRange(stopTime: grid.time(ofBeat: -2)), 0..<0)
    }

    func testFadingEndOrdinal() {
        let tl = timeline(PatternPresets.quarters, .defaultFading)
        XCTAssertEqual(tl.endOrdinal, 96)
        XCTAssertEqual(tl.scoredRange(stopTime: grid.time(ofBeat: 200)), 0..<96)
        XCTAssertEqual(tl.note(ordinal: 90).stageIndex, 4)
        XCTAssertFalse(tl.note(ordinal: 90).onClick)
        XCTAssertEqual(timeline(PatternPresets.eighths, .defaultFading).endOrdinal, 192)
    }
}

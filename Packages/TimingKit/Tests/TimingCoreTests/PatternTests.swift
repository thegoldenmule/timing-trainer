import XCTest
@testable import TimingCore

final class PatternTests: XCTestCase {
    func testPresetsAreValid() throws {
        for p in PatternPresets.all { XCTAssertNoThrow(try p.validate(), p.id) }
    }

    func testValidationRejectsBadPatterns() {
        func notes(_ ps: [Double]) -> [PatternNote] { ps.map { PatternNote(position: $0, label: "") } }
        XCTAssertThrowsError(try Pattern(id: "e", name: "", cycleBeats: 1, notes: []).validate()) {
            XCTAssertEqual($0 as? PatternError, .empty)
        }
        XCTAssertThrowsError(try Pattern(id: "u", name: "", cycleBeats: 1, notes: notes([0.5, 0])).validate()) {
            XCTAssertEqual($0 as? PatternError, .unsorted)
        }
        XCTAssertThrowsError(try Pattern(id: "d", name: "", cycleBeats: 1, notes: notes([0, 0])).validate()) {
            XCTAssertEqual($0 as? PatternError, .duplicate)
        }
        XCTAssertThrowsError(try Pattern(id: "o", name: "", cycleBeats: 1, notes: notes([0, 1])).validate()) {
            XCTAssertEqual($0 as? PatternError, .outOfRange)
        }
        XCTAssertThrowsError(try Pattern(id: "p", name: "", cycleBeats: 3, notes: notes([0])).validate()) {
            XCTAssertEqual($0 as? PatternError, .polymetric)
        }
        XCTAssertNoThrow(try Pattern(id: "2bar", name: "", cycleBeats: 8, notes: notes([0, 7.5])).validate())
    }

    func testSwingPositions() {
        XCTAssertEqual(PatternPresets.swungEighths(ratio: 1).notes[1].position, 0.5, accuracy: 1e-12)
        XCTAssertEqual(PatternPresets.swungEighths(ratio: 1.5).notes[1].position, 0.6, accuracy: 1e-12)
        XCTAssertEqual(PatternPresets.swungEighths(ratio: 2).notes[1].position, 2.0 / 3, accuracy: 1e-12)
    }

    func testLookupById() {
        XCTAssertEqual(PatternPresets.pattern(id: "quarters"), PatternPresets.quarters)
        XCTAssertEqual(PatternPresets.pattern(id: "swing-1.50"), PatternPresets.swungEighths(ratio: 1.5))
        XCTAssertNil(PatternPresets.pattern(id: "nope"))
    }
}

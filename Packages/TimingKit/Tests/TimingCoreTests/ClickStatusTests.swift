import XCTest
@testable import TimingCore

final class ClickStatusTests: XCTestCase {
    private func heard(_ ms: Float, _ db: Float = 0) -> ClickCheck { ClickCheck(beat: 0, result: .heard, offsetMs: ms, gainDb: db) }
    private let missing = ClickCheck(beat: 0, result: .missing)
    private let masked = ClickCheck(beat: 0, result: .masked)

    func testStatus() {
        XCTAssertEqual(ClickStatus.from([]), .waiting)
        XCTAssertEqual(ClickStatus.from([masked, masked]), .waiting)
        XCTAssertEqual(ClickStatus.from([heard(0.5), masked, masked, masked]), .good(offsetMs: 0.5))
        XCTAssertEqual(ClickStatus.from([heard(0), heard(9), heard(0)]), .good(offsetMs: 0), "one odd reading")
        XCTAssertEqual(ClickStatus.from([heard(4), heard(4)]), .shifted(offsetMs: 4))
        XCTAssertEqual(ClickStatus.from([heard(0, 6)]), .louder)
        XCTAssertEqual(ClickStatus.from([heard(0, -6)]), .quieter)
        XCTAssertEqual(ClickStatus.from([heard(0), missing, missing]), .good(offsetMs: 0))
        XCTAssertEqual(ClickStatus.from([heard(0), missing, masked, missing, missing]), .notHeard)
    }

    /// Sessions saved before levels and click checks existed still load.
    func testOldRecordsDecode() throws {
        let old = Data(#"{"t":1.5,"onClick":false,"stage":0,"kind":2,"pos":0}"#.utf8)
        let r = try JSONDecoder().decode(HitRecord.self, from: old)
        XCTAssertNil(r.levelDb)
        XCTAssertEqual(r.kind, .extra)
    }
}

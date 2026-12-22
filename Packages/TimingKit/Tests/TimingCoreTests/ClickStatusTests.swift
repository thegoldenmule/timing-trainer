import XCTest
@testable import TimingCore

final class ClickStatusTests: XCTestCase {
    private let heard = ClickCheck(beat: 0, result: .heard, offsetMs: 0, gainDb: 0)
    private let missing = ClickCheck(beat: 0, result: .missing)
    private let masked = ClickCheck(beat: 0, result: .masked)

    func testStatus() {
        XCTAssertEqual(ClickStatus.from([]), .waiting)
        XCTAssertEqual(ClickStatus.from([masked, masked]), .waiting)
        XCTAssertEqual(ClickStatus.from([heard, masked, masked, masked]), .synced)
        XCTAssertEqual(ClickStatus.from([heard, missing, missing]), .synced)
        XCTAssertEqual(ClickStatus.from([heard, missing, masked, missing, missing]), .notHeard)
    }

    /// Sessions saved before levels and click checks existed still load.
    func testOldRecordsDecode() throws {
        let old = Data(#"{"t":1.5,"onClick":false,"stage":0,"kind":2,"pos":0}"#.utf8)
        let r = try JSONDecoder().decode(HitRecord.self, from: old)
        XCTAssertNil(r.levelDb)
        XCTAssertEqual(r.kind, .extra)
    }
}

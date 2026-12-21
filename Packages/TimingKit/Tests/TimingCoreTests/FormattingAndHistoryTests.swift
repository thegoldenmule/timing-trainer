import XCTest
@testable import TimingCore

final class OffsetFormatterTests: XCTestCase {
    func testSignedStrings() {
        XCTAssertEqual(OffsetFormatter.string(ms: -8.2), "\u{2212}8 ms")
        XCTAssertEqual(OffsetFormatter.string(ms: 12.4), "+12 ms")
        XCTAssertEqual(OffsetFormatter.string(ms: 0.3), "0 ms")
        XCTAssertEqual(OffsetFormatter.string(ms: -0.4), "0 ms")
        XCTAssertEqual(OffsetFormatter.string(ms: -3.25, decimals: 1, unit: false), "\u{2212}3.3")
        XCTAssertEqual(OffsetFormatter.string(ms: .nan), "—")
    }
}

final class SessionSummaryCodingTests: XCTestCase {
    func sample(date: Date = Date(timeIntervalSinceReferenceDate: 800_000_000), id: UUID = UUID()) -> SessionSummary {
        let tl = makeTimeline(mode: .defaultFading)
        let range = 0..<40
        let r = NearestMatcher().match(hits: hits(tl, range) { $0 == 7 ? nil : Double($0 % 5) - 2 }, timeline: tl, scoredRange: range)
        return Scorer.summarize(match: r, timeline: tl, meta: SessionMeta(id: id, date: date, durationSeconds: 22,
                                                                          latencyMs: 38.5, audioRoute: "Speaker"))
    }

    func testRoundTrip() throws {
        let s = sample()
        let decoded = try JSONDecoder().decode(SessionSummary.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(decoded, s)
    }

    /// Pins field names so stored history keeps loading.
    func testGoldenFixtureDecodes() throws {
        let json = """
        {"schemaVersion":1,"scoringVersion":1,"id":"5E2F1C6A-3B0B-4C55-9D7E-0D2E9A9F1A11","date":800000000,
         "mode":{"standard":{}},"bpm":100,"timeSignature":{"beatsPerBar":4,"beatUnit":4},"patternID":"quarters",
         "durationSeconds":31.5,"latencyMs":40,"audioRoute":"Speaker",
         "overall":{"count":2,"meanMs":-3,"sdMs":1.4,"medianMs":-3,"robustSdMs":1.5,"minMs":-4,"maxMs":-2},
         "counts":{"expected":3,"matched":2,"missed":1,"extra":0},"verdict":"lockedIn","consistencyScore":100,"isTight":false,
         "stages":[{"index":0,"kind":"continuous","bars":[0,0],"counts":{"expected":3,"matched":2,"missed":1,"extra":0},
                    "lostPulse":false,"reached":true}],
         "positions":[{"patternIndex":0,"label":"1","missed":1}],
         "hits":[{"t":0.01,"offsetMs":-4,"kind":0,"stage":0,"pos":0,"onClick":true},
                 {"t":0.6,"kind":1,"stage":0,"pos":0,"onClick":true}]}
        """
        let s = try JSONDecoder().decode(SessionSummary.self, from: Data(json.utf8))
        XCTAssertEqual(s.mode, .standard)
        XCTAssertEqual(s.verdict, .lockedIn)
        XCTAssertEqual(s.stages[0].bars, 0...0)
        XCTAssertEqual(s.hits[1].kind, .missed)
        XCTAssertNil(s.hits[1].offsetMs)
    }

    func testHistoryStore() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(directory: dir)
        XCTAssertEqual(try store.loadAll(), [])
        let older = sample(date: Date(timeIntervalSinceReferenceDate: 1_000))
        let newer = sample(date: Date(timeIntervalSinceReferenceDate: 2_000))
        try store.save(older)
        try store.save(newer)
        try Data("not json".utf8).write(to: dir.appendingPathComponent("corrupt.json"))
        try Data("x".utf8).write(to: dir.appendingPathComponent("notes.txt"))
        XCTAssertEqual(try store.loadAll().map(\.id), [newer.id, older.id])
        try store.delete(id: older.id)
        try store.delete(id: older.id)
        XCTAssertEqual(try store.loadAll().map(\.id), [newer.id])
    }
}

import XCTest
import TimingCore
@testable import SessionKit

final class HitRingBufferTests: XCTestCase {
    private func hit(_ i: Int, ms: Float = 0) -> LiveHit {
        LiveHit(hostTime: UInt64(i), offsetMs: ms, beatIndex: i, band: AccuracyBand(offsetMs: Double(ms)))
    }

    func testDrainReturnsNewHitsOldestFirst() {
        let b = HitRingBuffer(capacity: 8)
        XCTAssertEqual(b.drain(), [])
        XCTAssertNil(b.runningMeanMs)
        for i in 0..<3 { b.push(hit(i, ms: Float(i * 2))) }
        XCTAssertEqual(b.drain().map(\.beatIndex), [0, 1, 2])
        XCTAssertEqual(b.drain(), [])
        b.push(hit(3, ms: 6))
        XCTAssertEqual(b.drain().map(\.beatIndex), [3])
        XCTAssertEqual(b.hitCount, 4)
        XCTAssertEqual(b.runningMeanMs!, 3, accuracy: 1e-9)
    }

    func testWraparound() {
        let b = HitRingBuffer(capacity: 4)
        var seen: [Int] = []
        for i in 0..<23 {
            b.push(hit(i))
            if i % 3 == 2 { seen += b.drain().map(\.beatIndex) }
        }
        seen += b.drain().map(\.beatIndex)
        XCTAssertEqual(seen, Array(0..<23))
    }

    func testOverflowDropsOldest() {
        let b = HitRingBuffer(capacity: 4)
        for i in 0..<10 { b.push(hit(i, ms: 1)) }
        XCTAssertEqual(b.unreadCount, 4)
        XCTAssertEqual(b.drain().map(\.beatIndex), [6, 7, 8, 9])
        // Stats still count every hit.
        XCTAssertEqual(b.hitCount, 10)
        XCTAssertEqual(b.runningMeanMs!, 1, accuracy: 1e-9)
    }

    func testConcurrentWriterAndDrainer() {
        let b = HitRingBuffer(capacity: 64)
        let total = 20_000
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            for i in 0..<total { b.push(self.hit(i)) }
            done.signal()
        }
        var received: [Int] = []
        var writerDone = false
        while true {
            if !writerDone && done.wait(timeout: .now()) == .success { writerDone = true }
            received += b.drain().map(\.beatIndex)
            if writerDone && b.unreadCount == 0 { break }
        }
        XCTAssertEqual(b.hitCount, total)
        // Strictly increasing: never reordered or duplicated (some may be dropped on overflow).
        XCTAssertTrue(zip(received, received.dropFirst()).allSatisfy { $0 < $1 })
        XCTAssertEqual(received.last, total - 1)
    }
}

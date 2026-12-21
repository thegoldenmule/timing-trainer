import Foundation
import XCTest
@testable import AudioCore

final class InputRingTests: XCTestCase {
    func testTwoThreadStressNoLossOrReordering() {
        let ring = InputRing(capacityFrames: 8192, metaCapacity: 64)
        let total = 2_000_000
        let done = expectation(description: "consumer")
        var consumerError: String?
        var received = 0

        let consumer = Thread {
            let buf = UnsafeMutableBufferPointer<Float>.allocate(capacity: 8192)
            defer { buf.deallocate() }
            var expectedFrame = 0
            while expectedFrame < total {
                guard let meta = ring.readBlock(into: buf) else { continue }
                if Int(meta.inputSampleTime) != expectedFrame { consumerError = "meta frame \(meta.inputSampleTime) != \(expectedFrame)"; break }
                if meta.hostTime != UInt64(expectedFrame) * 10 { consumerError = "host time mismatch"; break }
                for i in 0..<meta.frames where buf[i] != Float((expectedFrame + i) % (1 << 24)) {
                    consumerError = "sample mismatch at \(expectedFrame + i)"; break
                }
                if consumerError != nil { break }
                expectedFrame += meta.frames
            }
            received = expectedFrame
            done.fulfill()
        }
        consumer.start()

        var rng = SplitMix64(seed: 7)
        var block = [Float](repeating: 0, count: 2048)
        var frame = 0
        while frame < total {
            let n = min(1 + Int(rng.nextUnit() * 2048), total - frame)
            for i in 0..<n { block[i] = Float((frame + i) % (1 << 24)) }
            // Retry while full (a real producer would drop and count an overrun).
            while !block.withUnsafeBufferPointer({ ring.write(frames: $0.baseAddress!, count: n, inputSampleTime: Double(frame), hostTime: UInt64(frame) * 10) }) {}
            frame += n
        }
        wait(for: [done], timeout: 60)
        XCTAssertNil(consumerError)
        XCTAssertEqual(received, total)
    }

    func testOverrunIsCountedAndDataStaysConsistent() {
        let ring = InputRing(capacityFrames: 1024, metaCapacity: 4)
        let block = [Float](repeating: 1, count: 300)
        XCTAssertTrue(ring.write(block, inputSampleTime: 0, hostTime: 0))
        XCTAssertTrue(ring.write(block, inputSampleTime: 300, hostTime: 0))
        XCTAssertTrue(ring.write(block, inputSampleTime: 600, hostTime: 0))
        XCTAssertFalse(ring.write(block, inputSampleTime: 900, hostTime: 0))   // no room for samples
        XCTAssertEqual(ring.overrunCount, 1)
        let buf = UnsafeMutableBufferPointer<Float>.allocate(capacity: 1024)
        defer { buf.deallocate() }
        XCTAssertEqual(ring.readBlock(into: buf)?.inputSampleTime, 0)
        XCTAssertTrue(ring.write(Array(repeating: 2, count: 10), inputSampleTime: 1200, hostTime: 0))
        XCTAssertTrue(ring.write(Array(repeating: 3, count: 10), inputSampleTime: 1210, hostTime: 0))  // 4 blocks queued
        XCTAssertFalse(ring.write(Array(repeating: 4, count: 10), inputSampleTime: 1220, hostTime: 0)) // meta ring full
        XCTAssertEqual(ring.overrunCount, 2)
        XCTAssertEqual(ring.readBlock(into: buf)?.inputSampleTime, 300)
        XCTAssertEqual(ring.readBlock(into: buf)?.inputSampleTime, 600)
        XCTAssertEqual(ring.readBlock(into: buf)?.inputSampleTime, 1200)
        XCTAssertEqual(buf[0], 2)
        XCTAssertEqual(ring.readBlock(into: buf)?.inputSampleTime, 1210)
        XCTAssertEqual(buf[9], 3)
        XCTAssertNil(ring.readBlock(into: buf))
    }
}

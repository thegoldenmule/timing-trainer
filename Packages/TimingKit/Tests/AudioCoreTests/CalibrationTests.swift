import XCTest
@testable import AudioCore

final class CalibrationTests: XCTestCase {
    func scene(_ r: Double, seed: UInt64 = 1) -> SimulatedAudioIO.Scene {
        var s = SimulatedAudioIO.Scene()
        s.roundTripSeconds = r
        s.seed = seed
        return s
    }

    func testLoopbackRecoversRoundTrip() throws {
        // R is measured as (detected onset − scheduled click). The detector's
        // onset definition adds a small constant delay (it cancels in sessions,
        // see EndToEndTests), so we check R_true + bias is stable across
        // latencies and seeds rather than equal to R_true exactly.
        var biases: [Double] = []
        for (i, r) in [0.012, 0.035, 0.180].enumerated() {
            let cal = try Sim.calibrate(scene(r, seed: UInt64(10 + i)))
            let biasMs = (cal.estimate.residualSeconds - r) * 1000
            biases.append(biasMs)
            print(String(format: "R_true %.0f ms → R %.3f ms (bias %.3f ms, spread %.3f ms, %d inliers)",
                         r * 1000, cal.estimate.residualSeconds * 1000, biasMs, cal.estimate.spreadMs, cal.estimate.inliers))
            XCTAssertGreaterThanOrEqual(cal.estimate.inliers, 11)
            XCTAssertLessThan(cal.estimate.spreadMs, 0.3)
            XCTAssertGreaterThan(biasMs, -0.3)
            XCTAssertLessThan(biasMs, 1.0)
        }
        XCTAssertLessThan(biases.max()! - biases.min()!, 0.3, "bias must not depend on latency")
    }

    func testDroppedClickAndOutlierAreRejected() throws {
        let fs = Sim.fs
        let r = 0.035
        let plan = LoopbackCalibrator().clickPlan(sampleRate: fs, seed: 1 &+ 17)
        // A stray sound 4 ms before click 5 would arrive (inside the fine window).
        let cal = try Sim.calibrate(scene(r), dropClick: 2, extraHitsAt: [Double(plan[5]) + (r - 0.004) * fs])
        XCTAssertEqual(cal.estimate.inliers, 10)
        XCTAssertEqual(cal.estimate.rejected, 1)
        XCTAssertEqual(cal.estimate.residualSeconds, r, accuracy: 0.001)
    }

    func testFailsWhenMicCannotHearClicks() {
        var s = scene(0.035)
        s.clickGainAtMic = 0
        XCTAssertThrowsError(try Sim.calibrate(s)) { e in
            guard case CalibrationError.tooFewClicks = e else { return XCTFail("\(e)") }
        }
    }

    func testTapAlongEstimatesAndAbsorbsTapperBias() throws {
        let fs = Sim.fs
        for bias in [0.0, -0.02] {
            var s = scene(0.150, seed: 5)
            s.clickGainAtMic = 0   // Bluetooth/headphones: mic can't hear the click
            let io = try Sim.makeIO(s)
            let cal = TapAlongCalibrator()
            let plan = cal.clickPlan(sampleRate: fs, startSample: Int64(0.5 * fs))
            io.schedule(plan.all.map { ScheduledClick(sessionSample: $0, sound: .normal, beat: 0) })
            var rng = SplitMix64(seed: 9)
            for c in plan.scored { io.addHit(atSessionSample: Double(c) + (bias + 0.006 * rng.nextGaussian()) * fs) }
            let p = Sim.pipeline(io, detector: EnergyOnsetDetector(sampleRate: fs))
            let onsets = Sim.run(io, p, until: plan.all.last! + Int64(fs))
            let est = try cal.estimate(scoredClicks: plan.scored, onsets: onsets.map(\.rawSessionSample), sampleRate: fs)
            print(String(format: "tap-along, tapper bias %.0f ms → R %.2f ms (true 150, spread %.2f)", bias * 1000, est.residualSeconds * 1000, est.spreadMs))
            XCTAssertEqual(est.residualSeconds, 0.150 + bias, accuracy: 0.006)
        }
    }

    func testLatencyEstimator() {
        let spk = AudioRouteInfo(outputPort: PortInfo(type: .builtInSpeaker, uid: "spk", name: "Speaker"),
                                 inputPort: PortInfo(type: .builtInMic, uid: "mic", name: "Mic"),
                                 sampleRate: 48_000, ioBufferDuration: 0.00533, reportedOutputLatency: 0.010, reportedInputLatency: 0.004)
        XCTAssertEqual(LatencyEstimator.deviceDelta(loopbackResidual: 0.030, speakerRoute: spk), 0.016, accuracy: 1e-12)
        XCTAssertEqual(LatencyEstimator.transfer(speakerResidual: 0.030, speakerOutputLatency: 0.010, newOutputLatency: 0.004), 0.024, accuracy: 1e-12)
        XCTAssertEqual(LatencyEstimator.reported(spk, deviceDelta: 0.016), 0.030, accuracy: 1e-12)
        XCTAssertEqual(LatencyEstimator.preferredMethod(for: spk), .loopback)
        var bt = spk
        bt.outputPort = PortInfo(type: .bluetoothA2DP, uid: "bt", name: "AirPods")
        XCTAssertEqual(LatencyEstimator.preferredMethod(for: bt), .earbudLoopback)
        var wired = spk
        wired.outputPort = PortInfo(type: .headphones, uid: "w", name: "Wired")
        XCTAssertEqual(LatencyEstimator.preferredMethod(for: wired), .transfer)
    }
}

final class CalibrationStoreTests: XCTestCase {
    let route = AudioRouteInfo(outputPort: PortInfo(type: .builtInSpeaker, uid: "spk", name: "Speaker"),
                               inputPort: PortInfo(type: .builtInMic, uid: "mic", name: "Mic"),
                               sampleRate: 48_000, ioBufferDuration: 0.00533, reportedOutputLatency: 0.010, reportedInputLatency: 0.004)

    func record(date: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> CalibrationRecord {
        CalibrationRecord(key: route.key, residualSeconds: 0.031, method: .loopback, confidence: .high, spreadMs: 0.1,
                          clicksUsed: 12, route: route, deviceModel: "iPhone16,1", osVersion: "18.2", date: date,
                          bleed: ClickBleedModel(bleedLevelDb: -50, bleedStrengthDb: 12))
    }

    func testJSONRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("calibrations.json")
        let store = JSONCalibrationStore(fileURL: url)
        XCTAssertNil(store.load(route.key))
        try store.save(record())
        store.deviceDelta = 0.017
        let reopened = JSONCalibrationStore(fileURL: url)
        XCTAssertEqual(reopened.load(route.key), record())
        XCTAssertEqual(reopened.deviceDelta, 0.017)
    }

    func testValidityRules() {
        let p = CalibrationPolicy()
        let r = record()
        let now = r.date.addingTimeInterval(3600)
        XCTAssertEqual(p.validity(of: r, for: route, osVersion: "18.2", now: now), .valid)
        var other = route; other.outputPort.uid = "x"
        XCTAssertEqual(p.validity(of: r, for: other, osVersion: "18.2", now: now), .invalid(.differentRoute))
        var lat = route; lat.reportedOutputLatency += 0.003
        XCTAssertEqual(p.validity(of: r, for: lat, osVersion: "18.2", now: now), .invalid(.reportedLatencyChanged))
        var buf = route; buf.ioBufferDuration = 0.0107
        XCTAssertEqual(p.validity(of: r, for: buf, osVersion: "18.2", now: now), .invalid(.bufferChanged))
        XCTAssertEqual(p.validity(of: r, for: route, osVersion: "18.3", now: now), .invalid(.osChanged))
        XCTAssertEqual(p.validity(of: r, for: route, osVersion: "18.2", now: r.date.addingTimeInterval(31 * 86_400)), .invalid(.tooOld))
        var bt = route; bt.outputPort = PortInfo(type: .bluetoothA2DP, uid: "bt", name: "AirPods")
        var btRecord = r; btRecord.key = bt.key
        XCTAssertEqual(p.validity(of: btRecord, for: bt, osVersion: "18.2", now: now, bluetoothConnectedSince: r.date.addingTimeInterval(60)),
                       .invalid(.bluetoothReconnected))
        XCTAssertEqual(p.validity(of: btRecord, for: bt, osVersion: "18.2", now: now, bluetoothConnectedSince: r.date.addingTimeInterval(-60)), .valid)
    }
}

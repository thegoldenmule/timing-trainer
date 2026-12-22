import Foundation
import Observation
import SessionKit
import TimingCore
import UIKit

/// The session lifecycle state machine. Owns the engine; views only read state
/// and call the intent methods.
@MainActor
@Observable
final class SessionController {
    private(set) var phase: Phase = .home
    private(set) var calibration: CalibrationStatus = .listening(progress: 0)
    /// Non-nil while `phase == .live`.
    private(set) var liveSession: LiveSession?
    private(set) var lastConfig: SessionConfig?
    /// Set when a session ended because of an interruption or route change.
    private(set) var endedReason: String?
    /// Bumped when Start is refused (e.g. too short), so Home can shake the button.
    private(set) var rejectCount = 0

    let engine: any SessionEngine
    /// Called with every completed session before the summary shows. AppModel
    /// uses it to save to history.
    @ObservationIgnored var onSessionCompleted: ((SessionSummary) -> Void)?
    @ObservationIgnored private var eventsTask: Task<Void, Never>?
    @ObservationIgnored private var pendingConfig: SessionConfig?
    @ObservationIgnored private var isStopping = false
    @ObservationIgnored private var calibrationTask: Task<Void, Never>?

    init(engine: any SessionEngine) {
        self.engine = engine
        listenForEvents()
    }

    // MARK: Intents

    /// Home → permission → (calibration) → live.
    func start(_ config: SessionConfig) async {
        guard phase == .home || phase == .permissionDenied else { return }
        endedReason = nil
        guard await engine.requestMicPermission() else {
            phase = .permissionDenied
            return
        }
        if engine.isCalibrated {
            await beginLive(config)
        } else {
            pendingConfig = config
            await runCalibration()
        }
    }

    /// Re-runs calibration (after a failure, or on request).
    func runCalibration() async {
        calibration = .listening(progress: 0)
        phase = .calibrating
        let previous = calibrationTask
        previous?.cancel()
        let task = Task {
            // Let a cancelled run release the audio engine first.
            await previous?.value
            await performCalibration()
        }
        calibrationTask = task
        await task.value
    }

    /// Runs inside `calibrationTask`. Once cancelled it must not touch any
    /// state: another run may own the screen by then.
    private func performCalibration() async {
        guard !Task.isCancelled else { return }
        let run = calibrationTask
        do {
            let result = try await engine.calibrate { [weak self] p in
                Task { @MainActor in self?.reportCalibrationProgress(p, from: run) }
            }
            try Task.checkCancellation()
            calibration = .succeeded(latencyMs: result.latencyMs)
            try await Task.sleep(for: .milliseconds(900))
            if let config = pendingConfig {
                pendingConfig = nil
                await beginLive(config)
            } else {
                phase = .home
            }
        } catch {
            guard !Task.isCancelled else { return }
            // No fallback: a failed calibration means try again or don't play.
            calibration = .failed(message: (error as? LocalizedError)?.errorDescription ?? "Couldn't hear the clicks")
        }
    }

    /// Progress arrives asynchronously, so drop it if its run is over.
    private func reportCalibrationProgress(_ p: Double, from run: Task<Void, Never>?) {
        guard run == calibrationTask, case .listening = calibration else { return }
        calibration = .listening(progress: p)
    }

    func cancelCalibration() {
        calibrationTask?.cancel()
        pendingConfig = nil
        phase = .home
    }

    /// The Stop button during a live session.
    func stop() async {
        guard phase == .live, !isStopping else { return }
        isStopping = true
        defer { isStopping = false }
        let outcome = await engine.stop()
        liveSession = nil
        UIApplication.shared.isIdleTimerDisabled = false
        switch outcome {
        case .completed(let summary):
            onSessionCompleted?(summary)
            phase = .summary(summary)
        case .tooShort:
            rejectCount += 1
            phase = .home
        }
    }

    func dismissSummary() {
        phase = .home
    }

    /// Re-check permission when returning from Settings.
    func recheckPermission() async {
        guard phase == .permissionDenied else { return }
        // The user may have gone back and started again while this waited.
        if await engine.requestMicPermission(), phase == .permissionDenied { phase = .home }
    }

    /// Back to Home from the mic-denied screen. Start asks for the mic again.
    func dismissPermissionDenied() {
        guard phase == .permissionDenied else { return }
        phase = .home
    }

    /// The app went to the background: no background audio, so end the session.
    func handleBackgrounded() async {
        if phase == .live {
            endedReason = "Session ended when the app left the screen"
            await stop()
        } else if phase == .calibrating {
            cancelCalibration()
        }
    }

    // MARK: Private

    private func beginLive(_ config: SessionConfig) async {
        do {
            let session = try await engine.start(config)
            if Task.isCancelled {
                // Calibration was abandoned while the session was starting.
                _ = await engine.stop()
                return
            }
            lastConfig = config
            liveSession = session
            UIApplication.shared.isIdleTimerDisabled = true
            phase = .live
        } catch {
            guard !Task.isCancelled else { return }
            endedReason = "Couldn't start audio"
            phase = .home
        }
    }

    private func listenForEvents() {
        let events = engine.events
        eventsTask = Task { [weak self] in
            for await event in events {
                await self?.handle(event)
            }
        }
    }

    private func handle(_ event: EngineEvent) async {
        switch event {
        case .finished:
            await stop()
        case .interrupted:
            endedReason = "Interrupted"
            await stop()
        case .routeChanged:
            if phase == .live {
                endedReason = "Audio output changed"
                await stop()
            }
        case .mediaServicesReset:
            endedReason = "Audio was reset"
            if phase == .live { await stop() } else { cancelCalibration() }
        case .failed(let message):
            endedReason = message
            if phase == .live { await stop() } else if phase == .calibrating {
                calibrationTask?.cancel()
                calibration = .failed(message: message)
            }
        }
    }
}

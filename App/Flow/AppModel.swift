import AudioIO
import Foundation
import Observation
import SessionKit

/// Root model: owns the session controller and which engine is in use.
@MainActor
@Observable
final class AppModel {
    let session: SessionController
    let history: HistoryStoreModel
    var showingHistory = false

    convenience init() {
        self.init(engine: EngineFactory.make(), history: HistoryStoreModel())
    }

    init(engine: any SessionEngine, history: HistoryStoreModel) {
        session = SessionController(engine: engine)
        self.history = history
        session.onSessionCompleted = { [weak history] summary in
            history?.save(summary)
        }
    }
}

/// Picks the engine: the simulated drummer in the simulator (or, in debug
/// builds, with the `-simulatedAudio` launch argument), the real audio engine
/// on a device.
enum EngineFactory {
    @MainActor
    static func make() -> any SessionEngine {
        #if targetEnvironment(simulator)
        return SimulatedSessionEngine()
        #else
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-simulatedAudio") {
            return SimulatedSessionEngine()
        }
        #endif
        return LiveAudioEngineFactory.make()
        #endif
    }
}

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

    init(engine: any SessionEngine = EngineFactory.make(),
         history: HistoryStoreModel = HistoryStoreModel()) {
        session = SessionController(engine: engine)
        self.history = history
        session.onSessionCompleted = { [weak history] summary in
            history?.save(summary)
        }
    }
}

/// Picks the engine. Until the real AVFoundation engine (AudioIO, Wave 3) and
/// `SimulatedSessionEngine` (SessionKit, Stream F) exist, everything uses the
/// in-app `PreviewSessionEngine`. Swap here; nothing else needs to change.
enum EngineFactory {
    @MainActor
    static func make() -> any SessionEngine {
        PreviewSessionEngine()
    }
}

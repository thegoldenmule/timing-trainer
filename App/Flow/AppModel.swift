import Foundation
import Observation
import SessionKit

/// Root model: owns the session controller and which engine is in use.
@MainActor
@Observable
final class AppModel {
    let session: SessionController
    var showingHistory = false

    init(engine: any SessionEngine = EngineFactory.make()) {
        session = SessionController(engine: engine)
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

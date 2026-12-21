import Foundation
import TimingCore

/// Top-level screens of the main flow. History is presented separately from Home.
enum Phase: Equatable {
    case home
    case permissionDenied
    case calibrating
    case live
    /// The scored session that just ended (already saved to history).
    case summary(SessionSummary)
}

enum CalibrationStatus: Equatable {
    case listening(progress: Double)
    case succeeded(latencyMs: Double)
    case failed(message: String)
}

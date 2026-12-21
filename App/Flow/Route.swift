import Foundation

/// Top-level screens of the main flow. History is presented separately from Home.
enum Phase: Equatable {
    case home
    case permissionDenied
    case calibrating
    case live
    case summary(SummaryRoute)
}

/// Identifies a finished session's summary. Becomes the TimingCore
/// `SessionSummary` (or its ID) when Stream A/G land.
struct SummaryRoute: Hashable, Identifiable {
    let id: String
}

enum CalibrationStatus: Equatable {
    case listening(progress: Double)
    case succeeded(latencyMs: Double)
    case failed(message: String)
}

@testable import TimingCore

extension SessionMode {
    /// The default step-down stages with a fixed 8-bar silence (24 bars), for
    /// tests that need a finite session. The app's default silence runs until
    /// the user stops.
    static let dropout24 = SessionMode.dropout(stages: [
        Stage(kind: .quarters, bars: 4), Stage(kind: .halves, bars: 4), Stage(kind: .wholes, bars: 4),
        Stage(kind: .everyTwoBars, bars: 4), Stage(kind: .silence, bars: 8),
    ])
}

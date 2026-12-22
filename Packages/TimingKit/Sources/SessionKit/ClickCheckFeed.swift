import Foundation
import TimingCore

/// Click checks for the live screen's click indicator, and the full list for
/// the saved session. Written off the real-time thread, read once per frame.
public final class ClickCheckFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var checks: [ClickCheck] = []
    private var lastHost: UInt64 = 0

    public init() {}

    /// `hostTime`: when the result came in, so the UI can flash it.
    public func push(_ check: ClickCheck, hostTime: UInt64) {
        lock.withLock {
            checks.append(check)
            lastHost = hostTime
        }
    }

    public var all: [ClickCheck] { lock.withLock { checks } }

    /// The newest check with the host time it arrived, and the overall status.
    public func snapshot() -> (latest: ClickCheck?, hostTime: UInt64, status: ClickStatus) {
        let (recent, host) = lock.withLock { (Array(checks.suffix(12)), lastHost) }
        return (recent.last, host, ClickStatus.from(recent))
    }
}

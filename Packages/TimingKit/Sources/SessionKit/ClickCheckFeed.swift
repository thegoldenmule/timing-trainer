import Foundation
import TimingCore

/// Click checks for the live screen's click indicator, and the full list for
/// the saved session. Written off the real-time thread, read once per frame.
public final class ClickCheckFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var checks: [ClickCheck] = []
    private var lastHost: UInt64 = 0
    private var relearnedHost: UInt64?

    public init() {}

    /// `hostTime`: when the result came in, so the UI can flash it.
    public func push(_ check: ClickCheck, hostTime: UInt64) {
        lock.withLock {
            checks.append(check)
            lastHost = hostTime
            if check.relearned == true { relearnedHost = hostTime }
        }
    }

    public var all: [ClickCheck] { lock.withLock { checks } }

    /// When the app last lined up to its click again; nil if it hasn't had to.
    public var lastRelearn: UInt64? { lock.withLock { relearnedHost } }

    /// The newest check with the host time it arrived, the
    /// overall status, and where the last heard click landed after lining up.
    public func snapshot() -> (latest: ClickCheck?, hostTime: UInt64, status: ClickStatus, offsetMs: Double) {
        let (recent, host) = lock.withLock { (Array(checks.suffix(12)), lastHost) }
        let offset = recent.last { $0.result == .heard }?.offsetMs ?? 0
        return (recent.last, host, ClickStatus.from(recent), Double(offset))
    }
}

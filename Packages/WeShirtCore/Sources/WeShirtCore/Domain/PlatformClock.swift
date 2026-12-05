import Foundation

/// Monotonic server clock projection immune to user wall-clock changes.
public struct PlatformClock: Equatable, Hashable, Sendable, Codable {
    public let serverNow: Date
    public let receivedUptime: TimeInterval

    public init(
        serverNow: Date,
        receivedUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        self.serverNow = serverNow
        self.receivedUptime = receivedUptime
    }

    /// Projects the current server time using monotonic system uptime elapsed since receipt.
    public func now(currentUptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Date {
        let elapsed = max(0, currentUptime - receivedUptime)
        return serverNow.addingTimeInterval(elapsed)
    }

    /// Computes monotonic elapsed seconds since the clock baseline.
    public func elapsedSinceReceipt(currentUptime: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval {
        max(0, currentUptime - receivedUptime)
    }

    /// Computes monotonic snapshot age in seconds without relying on wall clock differences.
    public func snapshotAgeSeconds(
        updatedAt: Date?,
        reportedAgeSeconds: Double? = nil,
        currentUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> Double? {
        let elapsed = elapsedSinceReceipt(currentUptime: currentUptime)
        if let reportedAgeSeconds {
            return max(0, reportedAgeSeconds + elapsed)
        }
        guard let updatedAt else { return nil }
        return max(0, now(currentUptime: currentUptime).timeIntervalSince(updatedAt))
    }

    /// Computes whole stale minutes for display banners (e.g. >= 3 minutes warning).
    public func staleMinutes(
        updatedAt: Date?,
        reportedAgeSeconds: Double? = nil,
        currentUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> Int? {
        guard let age = snapshotAgeSeconds(
            updatedAt: updatedAt,
            reportedAgeSeconds: reportedAgeSeconds,
            currentUptime: currentUptime
        ) else {
            return nil
        }
        return Int(age / 60.0)
    }

    /// Returns `serverNow - wallNow` at the given uptime for cross-checking legacy timestamps.
    public func wallClockOffset(
        wallNow: Date = Date(),
        currentUptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) -> TimeInterval {
        now(currentUptime: currentUptime).timeIntervalSince(wallNow)
    }
}

import CryptoKit
import Foundation

public struct CachedRoomSnapshot: Equatable, Sendable {
    public let snapshot: BoardSnapshot
    public let savedAt: Date
    public let bannerMessage: String

    public init(
        snapshot: BoardSnapshot,
        savedAt: Date,
        bannerMessage: String = PublicRoomCache.historicalBoardLoadingMessage
    ) {
        self.snapshot = snapshot
        self.savedAt = savedAt
        self.bannerMessage = bannerMessage
    }
}

/// Persists redacted public board snapshots for instant cold-start fast path.
/// Keyed by SHA-256(origin|building), capped at 512 KB per building, max 6 buildings, 30-min archive TTL.
public final class PublicRoomCache: @unchecked Sendable {
    public static let historicalBoardLoadingMessage = "正在显示历史数据，正在加载新数据中……"
    public static let maxEntryBytes = 512 * 1024
    public static let maxCachedBuildings = 6
    public static let archiveTTLSeconds: TimeInterval = 30 * 60

    private struct StoredEnvelope: Codable {
        let origin: String
        let dormBuilding: String
        let buildingName: String
        let machines: [MachineSnapshot]
        let updatedAt: Date?
        let serverNow: Date?
        let freshness: BoardFreshness
        let mapping: [String: String]
        let savedAt: Date
    }

    private let directoryURL: URL
    private let fileManager: FileManager
    private let lock = NSLock()

    public init(
        directoryURL: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager
        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.directoryURL = caches.appendingPathComponent("WeShirtPublicRoomCache", isDirectory: true)
        }
    }

    public static func cacheKey(origin: String, building: String) -> String {
        let normalizedOrigin = origin.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
        let normalizedBuilding = building.trimmingCharacters(in: .whitespacesAndNewlines)
        let input = "\(normalizedOrigin)|\(normalizedBuilding)"
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    public func save(
        snapshot: BoardSnapshot,
        origin: String,
        savedAt: Date = Date()
    ) -> Bool {
        lock.withLock {
            guard !snapshot.dormBuilding.isEmpty else { return false }
            let envelope = StoredEnvelope(
                origin: origin,
                dormBuilding: snapshot.dormBuilding,
                buildingName: snapshot.buildingName,
                machines: snapshot.machines,
                updatedAt: snapshot.updatedAt,
                serverNow: snapshot.serverNow,
                freshness: snapshot.freshness,
                mapping: snapshot.mapping,
                savedAt: savedAt
            )
            guard let data = try? WeShirtDateCoding.makeEncoder().encode(envelope),
                  data.count <= Self.maxEntryBytes else {
                return false
            }

            ensureDirectoryLocked()
            pruneExpiredLocked(now: savedAt)

            let fileURL = fileURLFor(origin: origin, building: snapshot.dormBuilding)
            do {
                try data.write(to: fileURL, options: [.atomic])
                excludeFromBackupLocked(fileURL)
                enforceBuildingLimitLocked()
                return true
            } catch {
                return false
            }
        }
    }

    public func load(
        building: String,
        origin: String,
        now: Date = Date()
    ) -> CachedRoomSnapshot? {
        lock.withLock {
            let fileURL = fileURLFor(origin: origin, building: building)
            guard let data = try? Data(contentsOf: fileURL) else {
                return nil
            }
            guard data.count <= Self.maxEntryBytes,
                  let envelope = try? WeShirtDateCoding.makeDecoder().decode(StoredEnvelope.self, from: data) else {
                try? fileManager.removeItem(at: fileURL)
                return nil
            }
            if now.timeIntervalSince(envelope.savedAt) > Self.archiveTTLSeconds {
                try? fileManager.removeItem(at: fileURL)
                return nil
            }
            guard envelope.dormBuilding == building else {
                return nil
            }

            let snapshot = BoardSnapshot(
                dormBuilding: envelope.dormBuilding,
                buildingName: envelope.buildingName,
                machines: envelope.machines,
                updatedAt: envelope.updatedAt,
                serverNow: envelope.serverNow,
                clock: nil,
                freshness: BoardFreshness(
                    serverNow: envelope.freshness.serverNow,
                    updatedAt: envelope.freshness.updatedAt,
                    ageSeconds: envelope.freshness.ageSeconds,
                    stale: true,
                    syncFailed: envelope.freshness.syncFailed,
                    eventId: envelope.freshness.eventId
                ),
                mapping: envelope.mapping,
                warning: Self.historicalBoardLoadingMessage
            )
            return CachedRoomSnapshot(
                snapshot: snapshot,
                savedAt: envelope.savedAt,
                bannerMessage: Self.historicalBoardLoadingMessage
            )
        }
    }

    public func cachedFileCount() -> Int {
        lock.withLock {
            listCacheFilesLocked().count
        }
    }

    public func pruneExpired(now: Date = Date()) {
        lock.withLock {
            pruneExpiredLocked(now: now)
        }
    }

    public func clearAll() {
        lock.withLock {
            for url in listCacheFilesLocked() {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    private func fileURLFor(origin: String, building: String) -> URL {
        directoryURL.appendingPathComponent("\(Self.cacheKey(origin: origin, building: building)).json")
    }

    private func ensureDirectoryLocked() {
        if !fileManager.fileExists(atPath: directoryURL.path) {
            try? fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }
        excludeFromBackupLocked(directoryURL)
    }

    private func excludeFromBackupLocked(_ url: URL) {
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }

    private func listCacheFilesLocked() -> [URL] {
        guard let items = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return items.filter { $0.pathExtension == "json" }
    }

    private func pruneExpiredLocked(now: Date) {
        let decoder = WeShirtDateCoding.makeDecoder()
        for url in listCacheFilesLocked() {
            guard let data = try? Data(contentsOf: url),
                  let env = try? decoder.decode(StoredEnvelope.self, from: data) else {
                try? fileManager.removeItem(at: url)
                continue
            }
            if now.timeIntervalSince(env.savedAt) > Self.archiveTTLSeconds {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    private func enforceBuildingLimitLocked() {
        let files = listCacheFilesLocked()
        guard files.count > Self.maxCachedBuildings else { return }
        let decoder = WeShirtDateCoding.makeDecoder()
        let dated: [(url: URL, savedAt: Date)] = files.map { url in
            if let data = try? Data(contentsOf: url),
               let env = try? decoder.decode(StoredEnvelope.self, from: data) {
                return (url, env.savedAt)
            }
            return (url, .distantPast)
        }
        let sorted = dated.sorted { $0.savedAt < $1.savedAt }
        let excess = sorted.count - Self.maxCachedBuildings
        for entry in sorted.prefix(excess) {
            try? fileManager.removeItem(at: entry.url)
        }
    }
}

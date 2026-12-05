import Foundation

public struct SavedLaundrySnapshot: Codable, Equatable, Sendable {
    public let origin: String
    public let userId: String
    public let sessionId: String
    public let syncedAt: Date
    public let tasks: [LaundryTask]

    public init(
        origin: String,
        userId: String,
        sessionId: String,
        syncedAt: Date,
        tasks: [LaundryTask]
    ) {
        self.origin = origin
        self.userId = userId
        self.sessionId = sessionId
        self.syncedAt = syncedAt
        self.tasks = tasks
    }
}

/// Offline task snapshot cache bound strictly to `(origin, userId, sessionId)`.
/// Caps at 60 tasks, expires after 14 days, rejects older `syncedAt` writes, and excludes files from iCloud backup.
public final class SavedLaundryStore: @unchecked Sendable {
    public static let maxTaskCount = 60
    public static let maxTTLSeconds: TimeInterval = 14 * 86_400

    private let fileURL: URL
    private let fileManager: FileManager
    private let lock = NSLock()

    public init(
        fileURL: URL? = nil,
        fileManager: FileManager = .default
    ) {
        self.fileManager = fileManager
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.fileURL = appSupport
                .appendingPathComponent("WeShirt", isDirectory: true)
                .appendingPathComponent("saved-laundry.json")
        }
    }

    @discardableResult
    public func save(
        tasks: [LaundryTask],
        origin: String,
        userId: String,
        sessionId: String,
        syncedAt: Date
    ) -> Bool {
        lock.withLock {
            let normOrigin = Self.normalizeOrigin(origin)
            guard !normOrigin.isEmpty, !userId.isEmpty, !sessionId.isEmpty else {
                return false
            }

            // Reject older syncedAt when updating the same session context.
            if let existing = readRawLocked(),
               existing.origin == normOrigin,
               existing.userId == userId,
               existing.sessionId == sessionId,
               syncedAt < existing.syncedAt {
                return false
            }

            let cappedTasks = Self.prioritizeAndCap(tasks, limit: Self.maxTaskCount)
            let snapshot = SavedLaundrySnapshot(
                origin: normOrigin,
                userId: userId,
                sessionId: sessionId,
                syncedAt: syncedAt,
                tasks: cappedTasks
            )

            guard let data = try? WeShirtDateCoding.makeEncoder().encode(snapshot) else {
                return false
            }
            let dir = fileURL.deletingLastPathComponent()
            if !fileManager.fileExists(atPath: dir.path) {
                try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            excludeFromBackupLocked(dir)

            do {
                try data.write(to: fileURL, options: [.atomic])
                excludeFromBackupLocked(fileURL)
                return true
            } catch {
                return false
            }
        }
    }

    public func load(
        origin: String,
        userId: String,
        sessionId: String,
        now: Date = Date()
    ) -> SavedLaundrySnapshot? {
        lock.withLock {
            guard let stored = readRawLocked() else {
                return nil
            }
            if now.timeIntervalSince(stored.syncedAt) > Self.maxTTLSeconds {
                try? fileManager.removeItem(at: fileURL)
                return nil
            }
            let normOrigin = Self.normalizeOrigin(origin)
            guard stored.origin == normOrigin,
                  stored.userId == userId,
                  stored.sessionId == sessionId else {
                return nil
            }
            return stored
        }
    }

    public func clearAll() {
        lock.withLock {
            try? fileManager.removeItem(at: fileURL)
        }
    }

    private func readRawLocked() -> SavedLaundrySnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? WeShirtDateCoding.makeDecoder().decode(SavedLaundrySnapshot.self, from: data)
    }

    private func excludeFromBackupLocked(_ url: URL) {
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }

    private static func normalizeOrigin(_ origin: String) -> String {
        origin.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
    }

    private static func prioritizeAndCap(_ tasks: [LaundryTask], limit: Int) -> [LaundryTask] {
        guard tasks.count > limit else { return tasks }
        let sorted = tasks.sorted { lhs, rhs in
            let lActive = !lhs.done && !lhs.archived && lhs.takeState != "taken"
            let rActive = !rhs.done && !rhs.archived && rhs.takeState != "taken"
            if lActive != rActive {
                return lActive
            }
            let lDate = lhs.createdAt ?? lhs.startAt ?? lhs.endAt ?? .distantPast
            let rDate = rhs.createdAt ?? rhs.startAt ?? rhs.endAt ?? .distantPast
            if lDate != rDate {
                return lDate > rDate
            }
            return lhs.id < rhs.id
        }
        return Array(sorted.prefix(limit))
    }
}

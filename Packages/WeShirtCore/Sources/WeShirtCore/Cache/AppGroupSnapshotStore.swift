import Foundation

public struct WidgetThemePreference: Codable, Equatable, Hashable, Sendable {
    public let appearance: WeShirtAppearance
    public let palette: WeShirtPalette
    public let highContrast: Bool

    public init(
        appearance: WeShirtAppearance = .system,
        palette: WeShirtPalette = .blue,
        highContrast: Bool = false
    ) {
        self.appearance = appearance
        self.palette = palette
        self.highContrast = highContrast
    }
}

/// Strictly redacted widget task payload. Contains ZERO credentials, user IDs, phone numbers, or user notes.
public struct WidgetRedactedTask: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let machineId: String
    public let machineName: String
    public let kind: MachineKind
    public let startAt: Date?
    public let finishAt: Date?
    public let completionConfirmed: Bool
    public let timingSource: TimingSource
    public let timeOffsetMinutes: Int
    public let done: Bool
    public let takeState: String

    public init(
        id: String,
        machineId: String,
        machineName: String,
        kind: MachineKind = .washer,
        startAt: Date? = nil,
        finishAt: Date? = nil,
        completionConfirmed: Bool = false,
        timingSource: TimingSource = .userReport,
        timeOffsetMinutes: Int = 0,
        done: Bool = false,
        takeState: String = "waiting"
    ) {
        self.id = id
        self.machineId = machineId
        self.machineName = machineName
        self.kind = kind
        self.startAt = startAt
        self.finishAt = finishAt
        self.completionConfirmed = completionConfirmed
        self.timingSource = timingSource
        self.timeOffsetMinutes = timeOffsetMinutes
        self.done = done
        self.takeState = takeState
    }

    public init(from task: LaundryTask) {
        self.id = task.id
        self.machineId = task.machineId
        self.machineName = task.machineName
        self.kind = task.kind
        self.startAt = task.startAt ?? task.createdAt
        self.finishAt = task.platformFinishAt ?? task.endAt
        self.completionConfirmed = task.completionConfirmed
        self.timingSource = task.timingSource
        self.timeOffsetMinutes = task.timeOffsetMinutes
        self.done = task.done
        self.takeState = task.takeState
    }

    public init(from snapshotTask: MobileWidgetSnapshotTask) {
        self.id = snapshotTask.id
        self.machineId = snapshotTask.machineId
        self.machineName = snapshotTask.machineName ?? "洗衣机"
        self.kind = snapshotTask.kind
        self.startAt = snapshotTask.startAt
        self.finishAt = snapshotTask.finishAt
        self.completionConfirmed = snapshotTask.completionConfirmed ?? (snapshotTask.status == "completed")
        self.timingSource = snapshotTask.timingSource ?? .upstream
        self.timeOffsetMinutes = snapshotTask.timeOffsetMinutes ?? 0
        self.done = snapshotTask.takeState == "taken"
        self.takeState = snapshotTask.takeState ?? "waiting"
    }

    public var isActiveForWidget: Bool {
        !done && takeState != "taken"
    }
}

public struct WidgetRedactedSnapshot: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let generatedAt: Date
    public let serverNow: Date?
    public let dormBuildingName: String
    public let theme: WidgetThemePreference
    public let tasks: [WidgetRedactedTask]

    public init(
        schemaVersion: Int = WidgetRedactedSnapshot.currentSchemaVersion,
        generatedAt: Date = Date(),
        serverNow: Date? = nil,
        dormBuildingName: String = "",
        theme: WidgetThemePreference = WidgetThemePreference(),
        tasks: [WidgetRedactedTask] = []
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.serverNow = serverNow
        self.dormBuildingName = dormBuildingName
        self.theme = theme
        self.tasks = tasks
    }

    /// Creates a strictly redacted snapshot from active tasks, dropping notes/userId/history.
    public static func redacted(
        from tasks: [LaundryTask],
        dormBuildingName: String,
        theme: WidgetThemePreference,
        serverNow: Date? = nil,
        generatedAt: Date = Date()
    ) -> WidgetRedactedSnapshot {
        let active = tasks
            .filter { !$0.done && !$0.archived && !$0.expired && $0.takeState != "taken" }
            .sorted { lhs, rhs in
                let lEnd = lhs.platformFinishAt ?? lhs.endAt ?? .distantFuture
                let rEnd = rhs.platformFinishAt ?? rhs.endAt ?? .distantFuture
                if lEnd != rEnd { return lEnd < rEnd }
                return lhs.id < rhs.id
            }
            .prefix(4)
            .map(WidgetRedactedTask.init(from:))

        return WidgetRedactedSnapshot(
            generatedAt: generatedAt,
            serverNow: serverNow,
            dormBuildingName: dormBuildingName,
            theme: theme,
            tasks: Array(active)
        )
    }
}

/// Shared App Group container (`group.com.laoke.weshirt`) strictly storing redacted widget snapshots.
/// Widgets read ONLY this store — never Keychain and never refresh tokens.
public final class AppGroupSnapshotStore: @unchecked Sendable {
    public static let appGroupIdentifier = "group.com.laoke.weshirt"
    public static let defaultSnapshotKey = "weshirt.widget.redacted_snapshot.v1"

    private let defaults: UserDefaults
    private let key: String
    private let lock = NSLock()

    public init(
        suiteName: String = AppGroupSnapshotStore.appGroupIdentifier,
        key: String = AppGroupSnapshotStore.defaultSnapshotKey
    ) {
        self.defaults = UserDefaults(suiteName: suiteName) ?? .standard
        self.key = key
    }

    public init(
        userDefaults: UserDefaults,
        key: String = AppGroupSnapshotStore.defaultSnapshotKey
    ) {
        self.defaults = userDefaults
        self.key = key
    }

    public func save(_ snapshot: WidgetRedactedSnapshot) throws {
        let data = try WeShirtDateCoding.makeEncoder().encode(snapshot)
        lock.withLock {
            defaults.set(data, forKey: key)
        }
    }

    public func load() -> WidgetRedactedSnapshot? {
        lock.withLock {
            guard let data = defaults.data(forKey: key) else { return nil }
            return try? WeShirtDateCoding.makeDecoder().decode(WidgetRedactedSnapshot.self, from: data)
        }
    }

    public func rawEncodedData() -> Data? {
        lock.withLock {
            defaults.data(forKey: key)
        }
    }

    /// Wipes the shared widget snapshot immediately on logout.
    public func clear() {
        lock.withLock {
            defaults.removeObject(forKey: key)
        }
    }
}

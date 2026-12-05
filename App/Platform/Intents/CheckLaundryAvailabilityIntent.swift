import AppIntents
import SwiftUI
import WeShirtCore

/// Siri / Shortcuts / Spotlight intent querying live (or cached fallback) laundry availability
/// without needing to open the app.
public struct CheckLaundryAvailabilityIntent: AppIntent {
    public static let title: LocalizedStringResource = "查询宿舍空闲洗衣机"
    public static let description = IntentDescription("查询指定或当前宿舍楼的空闲洗衣机和烘干机数量及最快可用设备。")
    public static let openAppWhenRun: Bool = false

    @Parameter(title: "宿舍楼代码")
    public var dormCode: String?

    @Parameter(title: "设备类型", default: .all)
    public var kind: LaundryMachineKindFilter

    public init() {
        self.dormCode = nil
        self.kind = .all
    }

    public init(dormCode: String? = nil, kind: LaundryMachineKindFilter = .all) {
        self.dormCode = dormCode
        self.kind = kind
    }

    public static var parameterSummary: some ParameterSummary {
        Summary("查询 \(\.$dormCode) 的空闲 \(\.$kind)")
    }

    public func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let client = WeShirtIntentRuntime.makePublicAPIClient()
        let cache = PublicRoomCache()
        let endpointOrigin = client.endpoint.originString

        var resolvedDorm = WeShirtIntentRuntime.resolveDefaultDormCode(explicit: dormCode)
        var buildingDisplayName: String?

        if resolvedDorm == nil {
            if let site = try? await client.fetchSiteConfig(),
               let first = site.enabledBuildings.first ?? site.buildings.first {
                resolvedDorm = first.code
                buildingDisplayName = first.name
            }
        }

        guard let dorm = resolvedDorm, !dorm.isEmpty else {
            let prompt = "还没有选择宿舍楼，请先打开 WeShirt 选择所在宿舍楼后再查询。"
            return .result(
                value: prompt,
                dialog: IntentDialog(stringLiteral: prompt),
                view: LaundryAvailabilitySnippetView(
                    buildingName: "未选择宿舍楼",
                    kindLabel: kind.displayName,
                    idleCount: 0,
                    runningCount: 0,
                    totalCount: 0,
                    fastestLine: "请先在 WeShirt 中选择宿舍楼",
                    fromCache: false
                )
            )
        }

        var snapshot: BoardSnapshot?
        var fromCache = false

        do {
            var live = try await client.fetchMachines(dorm: dorm)
            if let occupancy = try? await client.fetchOccupancy(dorm: dorm) {
                live = live.applyingOccupancy(occupancy)
            }
            cache.save(snapshot: live, origin: endpointOrigin)
            snapshot = live
        } catch {
            if let cached = cache.load(building: dorm, origin: endpointOrigin) {
                snapshot = cached.snapshot
                fromCache = true
            }
        }

        guard let board = snapshot else {
            let failureText = "暂时无法获取宿舍洗衣房数据，请稍后再试或打开 WeShirt 刷新。"
            return .result(
                value: failureText,
                dialog: IntentDialog(stringLiteral: failureText),
                view: LaundryAvailabilitySnippetView(
                    buildingName: buildingDisplayName ?? dorm,
                    kindLabel: kind.displayName,
                    idleCount: 0,
                    runningCount: 0,
                    totalCount: 0,
                    fastestLine: "网络请求失败，暂无本地缓存",
                    fromCache: false
                )
            )
        }

        let clock = board.clock ?? PlatformClock(serverNow: board.serverNow ?? Date())
        let now = clock.now()
        let filtered = board.machines.filter { kind.matches($0.kind) }
        let ordered = MachineOrdering.sortByAvailability(filtered, now: now)
        let idleMachines = ordered.filter { MachineOrdering.rank(of: $0, now: now) == .idle }
        let runningMachines = ordered.filter { MachineOrdering.rank(of: $0, now: now) == .running }

        let resolvedBuildingName: String = {
            if !board.buildingName.isEmpty { return board.buildingName }
            if let buildingDisplayName, !buildingDisplayName.isEmpty { return buildingDisplayName }
            return dorm
        }()

        let fastestLine: String
        let spoken: String
        let cacheSuffix = fromCache ? "（当前为本地缓存数据）" : ""

        if ordered.isEmpty {
            fastestLine = "当前范围暂无\(kind.displayName)"
            spoken = "\(resolvedBuildingName) 暂无可查询的\(kind.displayName)。\(cacheSuffix)"
        } else if let firstIdle = idleMachines.first {
            let name = firstIdle.displayName.isEmpty ? firstIdle.id : firstIdle.displayName
            fastestLine = "当前空闲：\(name)"
            spoken = "\(resolvedBuildingName) 目前有 \(idleMachines.count) 台空闲\(kind.displayName)，例如 \(name)。\(cacheSuffix)"
        } else if let earliest = runningMachines.first {
            let name = earliest.displayName.isEmpty ? earliest.id : earliest.displayName
            let status = MachineOrdering.boardStatus(of: earliest, now: now)
            let detail = status.detail ?? "即将完成，等待设备确认"
            fastestLine = "最快可用：\(name)（\(detail)）"
            spoken = "\(resolvedBuildingName) 目前暂无空闲\(kind.displayName)，最快的是 \(name)，\(detail)。\(cacheSuffix)"
        } else {
            let first = ordered[0]
            let name = first.displayName.isEmpty ? first.id : first.displayName
            let status = MachineOrdering.boardStatus(of: first, now: now)
            fastestLine = "\(name)：\(status.label)"
            spoken = "\(resolvedBuildingName) 目前暂无空闲\(kind.displayName)，共有 \(ordered.count) 台设备，请以现场为准。\(cacheSuffix)"
        }

        return .result(
            value: spoken,
            dialog: IntentDialog(stringLiteral: spoken),
            view: LaundryAvailabilitySnippetView(
                buildingName: resolvedBuildingName,
                kindLabel: kind.displayName,
                idleCount: idleMachines.count,
                runningCount: runningMachines.count,
                totalCount: ordered.count,
                fastestLine: fastestLine,
                fromCache: fromCache
            )
        )
    }
}

public struct LaundryAvailabilitySnippetView: View {
    public let buildingName: String
    public let kindLabel: String
    public let idleCount: Int
    public let runningCount: Int
    public let totalCount: Int
    public let fastestLine: String
    public let fromCache: Bool

    public nonisolated init(
        buildingName: String,
        kindLabel: String,
        idleCount: Int,
        runningCount: Int,
        totalCount: Int,
        fastestLine: String,
        fromCache: Bool
    ) {
        self.buildingName = buildingName
        self.kindLabel = kindLabel
        self.idleCount = idleCount
        self.runningCount = runningCount
        self.totalCount = totalCount
        self.fastestLine = fastestLine
        self.fromCache = fromCache
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(buildingName)
                        .font(.headline)
                    Text(kindLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(idleCount)")
                        .font(.title.weight(.bold).monospacedDigit())
                        .foregroundStyle(idleCount > 0 ? Color.green : Color.orange)
                    Text("台空闲")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            HStack(spacing: 14) {
                Label("总计 \(totalCount) 台", systemImage: "washer")
                Label("运行中 \(runningCount) 台", systemImage: "clock")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Text(fastestLine)
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)

            if fromCache {
                Text("正在显示历史缓存数据，请以机器现场为准。")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
        .padding(14)
    }
}

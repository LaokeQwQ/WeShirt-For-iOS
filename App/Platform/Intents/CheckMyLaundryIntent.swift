import AppIntents
import SwiftUI
import WeShirtCore

/// Siri / Shortcuts intent reporting active laundry task countdown & confirmation state.
/// Strictly adheres to zero-countdown semantics: never falsely claims finished until `completionConfirmed == true`.
public struct CheckMyLaundryIntent: AppIntent {
    public static let title: LocalizedStringResource = "查看我的洗衣进度"
    public static let description = IntentDescription("查看当前正在进行的洗衣或烘干任务剩余时间与完成状态。")
    public static let openAppWhenRun: Bool = false

    public init() {}

    public func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let (client, sessionStore) = await WeShirtIntentRuntime.makeAuthenticatedAPIClient()
        guard sessionStore.readSession() != nil else {
            let prompt = "你还没有登录 WeShirt，请先打开 WeShirt 使用钉钉登录后再查询洗衣进度。"
            return .result(
                value: prompt,
                dialog: IntentDialog(stringLiteral: prompt),
                view: MyLaundrySnippetView(
                    headline: "尚未登录",
                    items: [],
                    footer: "请先在 WeShirt 中使用钉钉登录。"
                )
            )
        }

        let response: TasksResponse
        do {
            response = try await client.fetchTasks()
        } catch let apiError as APIError {
            let msg = "查询洗衣进度失败：\(apiError.message)"
            return .result(
                value: msg,
                dialog: IntentDialog(stringLiteral: msg),
                view: MyLaundrySnippetView(
                    headline: "查询失败",
                    items: [],
                    footer: apiError.formattedDisplayText
                )
            )
        } catch {
            let msg = "暂时无法连接服务器，请稍后再试。"
            return .result(
                value: msg,
                dialog: IntentDialog(stringLiteral: msg),
                view: MyLaundrySnippetView(
                    headline: "网络异常",
                    items: [],
                    footer: msg
                )
            )
        }

        let clock = PlatformClock(serverNow: response.serverNow ?? Date())
        let now = clock.now()
        let records = TaskLifecycle.partition(response.tasks, now: now, retention: response.retention ?? TaskRetentionPolicy())

        guard !records.current.isEmpty else {
            let emptyText = "你目前没有进行中的洗衣或烘干任务。"
            return .result(
                value: emptyText,
                dialog: IntentDialog(stringLiteral: emptyText),
                view: MyLaundrySnippetView(
                    headline: "暂无进行中的任务",
                    items: [],
                    footer: "在洗衣房登记洗衣或烘干后，可直接向 Siri 询问进度。"
                )
            )
        }

        // Enrich with live board snapshot when a dorm is configured for best upstream timing accuracy.
        var machinesById: [String: MachineSnapshot] = [:]
        if let dorm = WeShirtIntentRuntime.resolveDefaultDormCode(explicit: nil),
           let board = try? await client.fetchMachines(dorm: dorm) {
            for m in board.machines {
                machinesById[m.id] = m
            }
        }

        let summaries: [MyLaundrySnippetItem] = records.current.prefix(3).map { task in
            let state = LaundryTiming.displayTask(task, machine: machinesById[task.machineId], now: now)
            let statusLine: String
            let spokenStatus: String
            if state.completionConfirmed {
                statusLine = "已完成，请及时取衣"
                spokenStatus = "已完成，请及时取衣"
            } else if state.awaitingConfirmation || (state.remainingMinutes ?? 1) <= 0 {
                statusLine = "即将完成，等待设备确认"
                spokenStatus = "即将完成，等待设备确认"
            } else if let mins = state.remainingMinutes {
                statusLine = "预计剩余 \(mins) 分钟"
                spokenStatus = "预计还剩 \(mins) 分钟"
            } else {
                statusLine = "剩余时间待同步"
                spokenStatus = "剩余时间待同步"
            }
            let machineName = task.machineName.isEmpty ? task.machineId : task.machineName
            return MyLaundrySnippetItem(
                id: task.id,
                machineName: machineName,
                kind: task.kind,
                statusLine: statusLine,
                spokenStatus: spokenStatus,
                confirmed: state.completionConfirmed
            )
        }

        let spokenParts = summaries.map { "\($0.machineName)\($0.spokenStatus)" }
        let spoken = "当前有 \(records.current.count) 项进行中的任务：\(spokenParts.joined(separator: "；"))。"

        return .result(
            value: spoken,
            dialog: IntentDialog(stringLiteral: spoken),
            view: MyLaundrySnippetView(
                headline: "进行中的任务（\(records.current.count)）",
                items: summaries,
                footer: "预计时间归零后仍需等待设备确认是否结束。"
            )
        )
    }
}

public struct MyLaundrySnippetItem: Identifiable, Sendable {
    public let id: String
    public let machineName: String
    public let kind: MachineKind
    public let statusLine: String
    public let spokenStatus: String
    public let confirmed: Bool

    public nonisolated init(
        id: String,
        machineName: String,
        kind: MachineKind,
        statusLine: String,
        spokenStatus: String,
        confirmed: Bool
    ) {
        self.id = id
        self.machineName = machineName
        self.kind = kind
        self.statusLine = statusLine
        self.spokenStatus = spokenStatus
        self.confirmed = confirmed
    }
}

public struct MyLaundrySnippetView: View {
    public let headline: String
    public let items: [MyLaundrySnippetItem]
    public let footer: String

    public nonisolated init(headline: String, items: [MyLaundrySnippetItem], footer: String) {
        self.headline = headline
        self.items = items
        self.footer = footer
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(headline)
                .font(.headline)

            if !items.isEmpty {
                Divider()
                ForEach(items) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.kind == .dryer ? "dryer" : "washer")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(item.confirmed ? Color.green : Color.accentColor)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.machineName)
                                .font(.subheadline.weight(.semibold))
                            Text(item.statusLine)
                                .font(.caption)
                                .foregroundStyle(item.confirmed ? Color.green : Color.secondary)
                        }
                        Spacer()
                    }
                }
            }

            if !footer.isEmpty {
                Text(footer)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
    }
}

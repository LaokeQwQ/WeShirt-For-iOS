import SwiftUI
import WeShirtCore

public struct FavoriteScheduleSheet: View {
    public let store: AppStore

    @Environment(\.dismiss) private var dismiss
    @State private var enabled = false
    @State private var selectedMachineIds: Set<String> = []
    @State private var windows: [FavoriteTimeWindow] = []
    @State private var queueNotices: [QueueNotice] = []
    @State private var loading = false
    @State private var saving = false
    @State private var statusMessage: String?
    @State private var errorState: APIError?

    private static let maxFavorites = 20
    private static let maxWindows = 3
    private static let weekdayLabels: [(Int, String)] = [
        (1, "一"), (2, "二"), (3, "三"), (4, "四"), (5, "五"), (6, "六"), (7, "日"),
    ]

    public init(store: AppStore) {
        self.store = store
    }

    private var availableMachines: [MachineSnapshot] {
        store.board?.machines ?? []
    }

    public var body: some View {
        NavigationStack {
            Form {
                if !queueNotices.isEmpty {
                    Section("预约与排队提醒") {
                        ForEach(queueNotices) { notice in
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(notice.title)
                                        .font(.subheadline.weight(.semibold))
                                    Text(notice.text)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if notice.readAt == nil {
                                    Button("已读") {
                                        Task { await acknowledgeNotice(notice.id) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }

                Section {
                    Toggle("空闲时段提醒", isOn: $enabled)
                    Text("按北京时间判断常洗时段（支持跨午夜）；空闲时每半小时提醒一次，单时段最多 3 次，已登记洗衣会自动停止。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("常洗时段提醒")
                }

                Section {
                    ForEach(Array(windows.enumerated()), id: \.offset) { index, window in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("时段 \(index + 1)")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Button("删除", role: .destructive) {
                                    windows.remove(at: index)
                                }
                                .font(.caption)
                            }
                            HStack(spacing: 12) {
                                timeTextField(label: "开始", value: Binding(
                                    get: { windows[index].start },
                                    set: { windows[index].start = $0 }
                                ))
                                Text("至")
                                    .foregroundStyle(.secondary)
                                timeTextField(label: "结束", value: Binding(
                                    get: { windows[index].end },
                                    set: { windows[index].end = $0 }
                                ))
                            }
                            HStack(spacing: 6) {
                                ForEach(Self.weekdayLabels, id: \.0) { day, label in
                                    let active = window.days.contains(day)
                                    Button(label) {
                                        toggleDay(day, windowIndex: index)
                                    }
                                    .font(.caption.weight(.medium))
                                    .frame(width: 30, height: 30)
                                    .background(active ? Color.accentColor : Color.secondary.opacity(0.14), in: Circle())
                                    .foregroundStyle(active ? .white : .primary)
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    if windows.count < Self.maxWindows {
                        Button {
                            windows.append(FavoriteTimeWindow(start: "19:00", end: "22:00", days: [1, 2, 3, 4, 5, 6, 7]))
                        } label: {
                            Label("添加提醒时段（最多 \(Self.maxWindows) 个）", systemImage: "plus.circle")
                        }
                    }
                } header: {
                    Text("提醒时段（\(windows.count) / \(Self.maxWindows)）")
                }

                Section {
                    if availableMachines.isEmpty {
                        Text("请先在「洗衣房」加载当前楼栋机器列表。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(availableMachines) { machine in
                            let selected = selectedMachineIds.contains(machine.id)
                            Button {
                                if selected {
                                    selectedMachineIds.remove(machine.id)
                                } else if selectedMachineIds.count < Self.maxFavorites {
                                    selectedMachineIds.insert(machine.id)
                                }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(machine.displayName)
                                            .foregroundStyle(.primary)
                                        Text(machine.kind == .dryer ? "烘干机" : "洗衣机")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: selected ? "star.fill" : "star")
                                        .foregroundStyle(selected ? WeShirtStatusColor.running : Color.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Text("常用机器（\(selectedMachineIds.count) / \(Self.maxFavorites)）")
                }

                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(.tint)
                    }
                }

                if let errorState {
                    Section {
                        WeShirtErrorBanner(message: errorState.message, statusCode: errorState.status, eventId: errorState.eventId)
                    }
                }
            }
            .navigationTitle("常用机器与预约提醒")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await savePreferences() }
                    } label: {
                        if saving {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("保存").fontWeight(.semibold)
                        }
                    }
                    .disabled(saving || loading)
                }
            }
            .task {
                await loadInitialData()
            }
        }
    }

    private func timeTextField(label: String, value: Binding<String>) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("HH:mm", text: value)
                .font(.subheadline.monospacedDigit())
                .textFieldStyle(.roundedBorder)
                .frame(width: 78)
        }
    }

    private func toggleDay(_ day: Int, windowIndex: Int) {
        var days = Set(windows[windowIndex].days)
        if days.contains(day) {
            if days.count > 1 { days.remove(day) }
        } else {
            days.insert(day)
        }
        windows[windowIndex].days = days.sorted()
    }

    private func loadInitialData() async {
        loading = true
        defer { loading = false }
        if let cached = store.favorites {
            enabled = cached.enabled
            selectedMachineIds = Set(cached.favorites)
            windows = cached.timeWindows
        }
        do {
            async let prefsTask = store.apiClient.fetchFavorites()
            async let noticesTask = store.apiClient.fetchQueueNotices()
            let (prefs, notices) = try await (prefsTask, noticesTask)
            enabled = prefs.enabled
            selectedMachineIds = Set(prefs.favorites)
            windows = prefs.timeWindows
            queueNotices = notices
        } catch let apiError as APIError {
            errorState = apiError
        } catch {
            errorState = APIError.local(code: "favorites_load_failed", message: error.localizedDescription)
        }
    }

    private func savePreferences() async {
        for window in windows {
            guard Self.isValidHHMM(window.start), Self.isValidHHMM(window.end) else {
                errorState = APIError.local(code: "bad_time_window", message: "时段格式需为 HH:mm（例如 19:00 至 22:30）。")
                return
            }
        }
        saving = true
        errorState = nil
        statusMessage = nil
        defer { saving = false }

        let payload = LaundryPreferences(
            enabled: enabled,
            favorites: Array(selectedMachineIds).sorted(),
            timeWindows: windows
        )
        do {
            try await store.updateFavorites(payload)
            statusMessage = "已保存常用机器与提醒时段设置。"
        } catch let apiError as APIError {
            errorState = apiError
        } catch {
            errorState = APIError.local(code: "favorites_save_failed", message: error.localizedDescription)
        }
    }

    private func acknowledgeNotice(_ id: String) async {
        do {
            try await store.apiClient.ackQueueNotice(id: id)
            queueNotices = try await store.apiClient.fetchQueueNotices()
            await store.refreshAccountAndTasks()
        } catch let apiError as APIError {
            errorState = apiError
        } catch {
            errorState = APIError.local(code: "notice_ack_failed", message: error.localizedDescription)
        }
    }

    private static func isValidHHMM(_ text: String) -> Bool {
        let parts = text.split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0]), let m = Int(parts[1]),
              (0...23).contains(h), (0...59).contains(m) else {
            return false
        }
        return parts[0].count == 2 && parts[1].count == 2
    }
}

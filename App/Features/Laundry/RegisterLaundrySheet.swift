import SwiftUI
import WeShirtCore

public struct RegisterLaundrySheet: View {
    private struct WasherPreset: Identifiable, Hashable {
        let id: String
        let title: String
        let minutes: Int
        let program: WashProgram?
    }

    private static let washerPresets: [WasherPreset] = [
        WasherPreset(id: "self_clean", title: "桶自洁 6 分钟", minutes: 6, program: .selfClean),
        WasherPreset(id: "std_30", title: "标准洗 30 分钟", minutes: 30, program: nil),
        WasherPreset(id: "strong_42", title: "加强洗 42 分钟", minutes: 42, program: nil),
        WasherPreset(id: "hot_50", title: "加强 40°C 50 分钟", minutes: 50, program: nil),
        WasherPreset(id: "hot_70", title: "加强 60°C 70 分钟", minutes: 70, program: nil),
    ]

    private static let dryerPresets: [Int] = [30, 40, 60]

    private struct ConfirmationSnapshot: Equatable {
        let machineId: String
        let followMachineTime: Bool
        let minutes: Int
        let program: WashProgram?
        let note: String
        let useDisinfectant: Bool
        let selfCleaned: Bool
    }

    public let store: AppStore
    public let machine: MachineSnapshot
    public var onRegistered: ((LaundryTask) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var followMachineTime: Bool
    @State private var selectedWasherPresetId: String? = "std_30"
    @State private var customMinutesText: String
    @State private var noteText = ""
    @State private var useDisinfectant = false
    @State private var selfCleaned = false
    @State private var pendingSnapshot: ConfirmationSnapshot?
    @State private var submitting = false
    @State private var errorState: APIError?
    @State private var validationMessage: String?

    public init(
        store: AppStore,
        machine: MachineSnapshot,
        onRegistered: ((LaundryTask) -> Void)? = nil
    ) {
        self.store = store
        self.machine = machine
        self.onRegistered = onRegistered
        let canFollow = TaskRegistrationValidator.machineTimingAvailable(machine)
        _followMachineTime = State(initialValue: canFollow)
        _customMinutesText = State(initialValue: machine.kind == .dryer ? "40" : "30")
    }

    private var isDryer: Bool { machine.kind == .dryer }
    private var canFollowMachineTime: Bool { TaskRegistrationValidator.machineTimingAvailable(machine) }
    private var minMinutes: Int { isDryer ? TaskRegistrationValidator.dryerMinMinutes : TaskRegistrationValidator.washerMinMinutes }
    private var maxMinutes: Int { TaskRegistrationValidator.maxMinutes }

    private var currentProgram: WashProgram? {
        guard !isDryer, !followMachineTime,
              selectedWasherPresetId == "self_clean",
              parsedMinutes == 6 else {
            return nil
        }
        return .selfClean
    }

    private var parsedMinutes: Int? {
        Int(customMinutesText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func buildSnapshot() -> ConfirmationSnapshot? {
        let trimmedNote = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedNote.count > TaskRegistrationValidator.maxNoteLength {
            validationMessage = "公开备注不能超过 \(TaskRegistrationValidator.maxNoteLength) 字。"
            return nil
        }
        let minutesValue: Int
        if followMachineTime {
            minutesValue = max(minMinutes, machine.remainingMinutes(now: store.clock.now()) ?? minMinutes)
        } else {
            guard let mins = parsedMinutes, mins >= minMinutes, mins <= maxMinutes else {
                validationMessage = "请输入 \(minMinutes) 到 \(maxMinutes) 之间的整数分钟。"
                return nil
            }
            minutesValue = mins
        }
        validationMessage = nil
        return ConfirmationSnapshot(
            machineId: machine.id,
            followMachineTime: followMachineTime,
            minutes: minutesValue,
            program: currentProgram,
            note: trimmedNote,
            useDisinfectant: useDisinfectant,
            selfCleaned: selfCleaned || currentProgram == .selfClean
        )
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("目标机器") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(machine.displayName)
                            .font(.headline)
                        if !machine.originalName.isEmpty && machine.originalName != machine.displayName {
                            Text("原设备名：\(machine.originalName)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let rem = machine.remainingMinutes(now: store.clock.now()), machine.state == .occupied {
                            Text(rem > 0 ? "设备当前剩余约 \(rem) 分钟" : "设备显示即将完成")
                                .font(.caption)
                                .foregroundStyle(.tint)
                        }
                    }
                }

                Section("计时方式与时长") {
                    if canFollowMachineTime {
                        Toggle("跟随设备剩余时间", isOn: $followMachineTime)
                    }

                    if !followMachineTime {
                        if isDryer {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(Self.dryerPresets, id: \.self) { mins in
                                        let selected = parsedMinutes == mins
                                        Button("\(mins) 分钟") {
                                            customMinutesText = String(mins)
                                        }
                                        .buttonStyle(.bordered)
                                        .tint(selected ? Color.accentColor : Color.secondary)
                                    }
                                }
                            }
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                                ForEach(Self.washerPresets) { preset in
                                    let selected = selectedWasherPresetId == preset.id && parsedMinutes == preset.minutes
                                    Button {
                                        selectedWasherPresetId = preset.id
                                        customMinutesText = String(preset.minutes)
                                        if preset.program == .selfClean {
                                            selfCleaned = true
                                        }
                                    } label: {
                                        Text(preset.title)
                                            .font(.caption.weight(.medium))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(selected ? Color.accentColor : Color.secondary)
                                }
                            }
                        }

                        HStack {
                            Text("自定义时长（\(minMinutes)–\(maxMinutes) 分钟）")
                                .font(.subheadline)
                            Spacer()
                            TextField("\(minMinutes)–\(maxMinutes)", text: $customMinutesText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 84)
                                .onChange(of: customMinutesText) { _, newValue in
                                    let digits = newValue.filter(\.isNumber)
                                    if digits != newValue {
                                        customMinutesText = digits
                                    }
                                    if Int(digits) != 6 && selectedWasherPresetId == "self_clean" {
                                        selectedWasherPresetId = nil
                                    }
                                }
                            Text("分钟")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("现场状态与公开备注") {
                    Toggle("已使用消毒剂", isOn: $useDisinfectant)
                    if !isDryer {
                        Toggle("已做过桶自洁", isOn: $selfCleaned)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("公开备注（选填，最多 200 字，仅显示在占用面板）", text: $noteText, axis: .vertical)
                            .lineLimit(2...4)
                        HStack {
                            Spacer()
                            Text("\(noteText.count) / \(TaskRegistrationValidator.maxNoteLength)")
                                .font(.caption2)
                                .foregroundStyle(noteText.count > TaskRegistrationValidator.maxNoteLength ? WeShirtStatusColor.fault : Color.secondary)
                        }
                    }
                }

                if let validationMessage {
                    Section {
                        Text(validationMessage)
                            .font(.footnote)
                            .foregroundStyle(WeShirtStatusColor.fault)
                    }
                }

                if let errorState {
                    Section {
                        WeShirtErrorBanner(
                            message: errorState.message,
                            statusCode: errorState.status,
                            eventId: errorState.eventId
                        ) {
                            self.errorState = nil
                        }
                    }
                }
            }
            .navigationTitle(isDryer ? "登记我的烘干" : "登记我的洗衣")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .disabled(submitting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        if let snap = buildSnapshot() {
                            pendingSnapshot = snap
                        }
                    } label: {
                        if submitting {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("提交登记")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(submitting)
                }
            }
            .confirmationDialog(
                "确认提交洗衣登记？",
                isPresented: Binding(
                    get: { pendingSnapshot != nil },
                    set: { if !$0 { pendingSnapshot = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("确认提交") {
                    guard let expected = pendingSnapshot else { return }
                    Task { await confirmAndSubmit(expected: expected) }
                }
                Button("返回修改", role: .cancel) { pendingSnapshot = nil }
            } message: {
                if let snap = pendingSnapshot {
                    let modeText = snap.followMachineTime ? "跟随设备剩余时间" : "\(snap.minutes) 分钟\(snap.program == .selfClean ? "（桶自洁）" : "")"
                    Text("机器：\(machine.displayName)\n时长：\(modeText)\n提交失败将保留当前草稿。")
                }
            }
        }
    }

    private func confirmAndSubmit(expected: ConfirmationSnapshot) async {
        // 二次确认防篡改：确认瞬间再拍一次表单快照，变化则退回重核
        guard let current = buildSnapshot(), current == expected else {
            pendingSnapshot = nil
            validationMessage = "登记信息刚发生变化，请重新核对后再提交。"
            return
        }
        submitting = true
        errorState = nil
        pendingSnapshot = nil
        defer { submitting = false }

        let payload = TaskRegistrationPayload(
            machineId: machine.id,
            kind: machine.kind,
            mode: current.followMachineTime ? "machine" : "duration",
            minutes: current.followMachineTime ? nil : current.minutes,
            endAt: nil,
            program: current.program,
            note: current.note,
            useDisinfectant: current.useDisinfectant,
            selfCleaned: current.selfCleaned
        )
        do {
            let task = try await store.registerLaundry(payload)
            onRegistered?(task)
            dismiss()
        } catch let apiError as APIError {
            errorState = apiError
        } catch {
            errorState = APIError.local(code: "register_failed", message: error.localizedDescription)
        }
    }
}

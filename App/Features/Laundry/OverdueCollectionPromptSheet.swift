import SwiftUI
import WeShirtCore

public struct OverdueCollectionPromptSheet: View {
    public let store: AppStore
    public let task: LaundryTask

    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var errorState: APIError?

    public init(store: AppStore, task: LaundryTask) {
        self.store = store
        self.task = task
    }

    private var overdueText: String {
        if let explicit = task.overdueMin, explicit > 0 {
            return "已超时约 \(explicit) 分钟"
        }
        if let endAt = task.platformFinishAt ?? task.endAt {
            let mins = max(1, Int(floor(store.clock.now().timeIntervalSince(endAt) / 60.0)))
            return "已超时约 \(mins) 分钟"
        }
        return "洗衣预计已结束"
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: "tshirt.fill")
                    .font(.system(size: 42))
                    .foregroundStyle(.tint)
                    .padding(.top, 12)

                Text("衣服取到了吗？")
                    .font(.title2.weight(.bold))

                VStack(spacing: 6) {
                    Text(task.machineName.isEmpty ? task.machineId : task.machineName)
                        .font(.headline)
                    Text(overdueText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("确认已取走后，系统会立刻释放机位占用并关闭灵动岛与小组件任务。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                }

                if let errorState {
                    WeShirtErrorBanner(message: errorState.message, statusCode: errorState.status, eventId: errorState.eventId)
                }

                VStack(spacing: 10) {
                    Button {
                        Task { await confirmPickedUp() }
                    } label: {
                        if busy {
                            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 6)
                        } else {
                            Text("已经取到了")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy)

                    Button("还没取，稍后再说") {
                        store.dismissOverduePrompt(for: task)
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                    .disabled(busy)
                }
                .padding(.top, 4)

                Spacer(minLength: 0)
            }
            .padding(24)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(busy)
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private func confirmPickedUp() async {
        busy = true
        errorState = nil
        defer { busy = false }
        do {
            try await store.confirmTakeTask(task)
            store.overduePromptTask = nil
            dismiss()
        } catch let apiError as APIError {
            errorState = apiError
        } catch {
            errorState = APIError.local(code: "overdue_take_failed", message: error.localizedDescription)
        }
    }
}

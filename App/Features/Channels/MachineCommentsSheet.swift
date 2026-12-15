import SwiftUI
import WeShirtCore

struct MachineCommentsSheet: View {
    let store: AppStore
    let machine: MachineSnapshot

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.weShirtTheme) private var theme

    private var targetChannelCode: String {
        if !machine.dormBuilding.isEmpty {
            return machine.dormBuilding
        }
        if let selected = store.selectedDorm, !selected.isEmpty {
            return selected
        }
        return "public"
    }

    var body: some View {
        NavigationStack {
            Group {
                if !store.isLoggedIn {
                    VStack(spacing: 16) {
                        Image(systemName: "bubble.left.and.text.bubble.right")
                            .font(.system(size: 40))
                            .foregroundStyle(theme.accent)
                        Text("登录后可查看和发表该机器的评论")
                            .font(.headline)
                        Text("评论内容仅同校登录后可见，支持回复、提及与图片视频附件。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        DingTalkLoginPrompt(store: store)
                            .padding(.horizontal, 24)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(WeShirtTheme.surfaceBackground(for: colorScheme))
                    .navigationTitle("\(machine.displayName) · 评论")
                    .navigationBarTitleDisplayMode(.inline)
                } else {
                    ChannelDetailView(
                        store: store,
                        channelCode: targetChannelCode,
                        channelTitle: "\(machine.displayName) · 评论",
                        permissions: ChannelPermissions(),
                        machineId: machine.id,
                        highlightMessageId: nil
                    )
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

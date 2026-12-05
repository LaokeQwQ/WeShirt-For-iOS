import SwiftUI
import WeShirtCore

@main
public struct WeShirtApp: App {
    @UIApplicationDelegateAdaptor(WeShirtAppDelegate.self) private var appDelegate
    @State private var store = AppStore()
    @Environment(\.scenePhase) private var scenePhase

    public init() {}

    public var body: some Scene {
        WindowGroup {
            rootContent
                .weShirtTheme(store.themeStore.theme)
                .task {
                    appDelegate.attach(store: store)
                    applyPendingIntentDestination()
                    await store.bootstrapOnLaunch()
                }
                .onOpenURL { url in
                    Task {
                        await store.handleIncomingURL(url)
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .weShirtOpenDestination)) { _ in
                    applyPendingIntentDestination()
                }
                .onReceive(NotificationCenter.default.publisher(for: .weShirtTasksDidChange)) { _ in
                    Task {
                        await store.refreshAll(force: true)
                    }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .active:
                        Task {
                            await store.handleSceneDidBecomeActive()
                        }
                    case .background:
                        store.handleSceneEnteredBackground()
                    default:
                        break
                    }
                }
                .sheet(item: $store.activeSplashAnnouncement) { announcement in
                    AnnouncementSplashSheet(store: store, announcement: announcement)
                }
                .sheet(item: $store.overduePromptTask) { task in
                    OverdueCollectionPromptSheet(store: store, task: task)
                }
                .sheet(item: inviteTicketBinding) { item in
                    FriendsAndPickupSheet(store: store, initialInviteTicket: item.ticket)
                }
        }
    }

    private func applyPendingIntentDestination() {
        guard let dest = WeShirtIntentNavigationBridge.shared.consumePendingDestination() else {
            return
        }
        store.selectedTab = dest.appTab
        if let mode = dest.preferredRoomViewMode {
            store.roomViewMode = mode
        }
    }

    private var inviteTicketBinding: Binding<AppInviteTicket?> {
        Binding(
            get: {
                guard let ticket = store.pendingInviteTicket, !ticket.isEmpty else { return nil }
                return AppInviteTicket(ticket: ticket)
            },
            set: { newValue in
                store.pendingInviteTicket = newValue?.ticket
            }
        )
    }

    @ViewBuilder
    private var rootContent: some View {
        ZStack(alignment: .top) {
            TabView(selection: $store.selectedTab) {
                RoomTabView(store: store)
                    .tabItem {
                        Label(AppTab.room.title, systemImage: AppTab.room.systemImage)
                    }
                    .tag(AppTab.room)

                LaundryTabView(store: store)
                    .tabItem {
                        Label(AppTab.laundry.title, systemImage: AppTab.laundry.systemImage)
                    }
                    .badge(store.hasUnreadQueueNotice ? "!" : nil)
                    .tag(AppTab.laundry)

                AssistantTabView(store: store)
                    .tabItem {
                        Label(AppTab.assistant.title, systemImage: AppTab.assistant.systemImage)
                    }
                    .tag(AppTab.assistant)

                ChannelsTabView(store: store)
                    .tabItem {
                        Label(AppTab.channels.title, systemImage: AppTab.channels.systemImage)
                    }
                    .badge(store.hasUnreadChannelMention ? "@" : nil)
                    .tag(AppTab.channels)

                SettingsTabView(store: store)
                    .tabItem {
                        Label(AppTab.settings.title, systemImage: AppTab.settings.systemImage)
                    }
                    .tag(AppTab.settings)
            }

            if let notice = store.deepLinkNotice, !notice.isEmpty {
                deepLinkToast(notice)
                    .padding(.top, 12)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .weShirtMotionAnimation(.easeInOut(duration: 0.2), value: store.deepLinkNotice)
    }

    private func deepLinkToast(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.tint)
            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                store.clearDeepLinkNotice()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .weShirtGlassCapsule(interactive: true)
        .accessibilityIdentifier("weshirt-deeplink-toast")
    }
}

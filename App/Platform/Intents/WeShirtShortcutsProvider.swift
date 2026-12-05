import AppIntents

/// Registers Chinese Siri, Shortcuts, Spotlight, and Action Button phrases for WeShirt.
/// Every phrase includes `\(.applicationName)` per Apple AppShortcuts validation rules.
public struct WeShirtShortcutsProvider: AppShortcutsProvider {
    public static var shortcutTileColor: ShortcutTileColor {
        .blue
    }

    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CheckLaundryAvailabilityIntent(),
            phrases: [
                "用 \(.applicationName) 查空闲洗衣机",
                "\(.applicationName) 有空洗衣机吗",
            ],
            shortTitle: "查空闲洗衣机",
            systemImageName: "washer"
        )

        AppShortcut(
            intent: CheckMyLaundryIntent(),
            phrases: [
                "用 \(.applicationName) 看我的洗衣进度",
                "\(.applicationName) 我的衣服洗完了吗",
            ],
            shortTitle: "看洗衣进度",
            systemImageName: "timer"
        )

        AppShortcut(
            intent: ConfirmPickupIntent(),
            phrases: [
                "用 \(.applicationName) 确认取衣",
            ],
            shortTitle: "确认取衣",
            systemImageName: "checkmark.circle"
        )

        AppShortcut(
            intent: OpenLaundryRoomIntent(),
            phrases: [
                "用 \(.applicationName) 打开洗衣房",
            ],
            shortTitle: "打开洗衣房",
            systemImageName: "building.2"
        )

        AppShortcut(
            intent: OpenAssistantIntent(),
            phrases: [
                "用 \(.applicationName) 打开洗衣助手",
            ],
            shortTitle: "打开洗衣助手",
            systemImageName: "sparkles"
        )

        AppShortcut(
            intent: OpenWeShirtTabIntent(),
            phrases: [
                "用 \(.applicationName) 打开 \(\.$destination)",
            ],
            shortTitle: "打开指定页面",
            systemImageName: "arrow.up.forward.app"
        )
    }
}

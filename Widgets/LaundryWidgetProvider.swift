import Foundation
import SwiftUI
import WeShirtCore
import WidgetKit

public struct LaundryWidgetEntry: TimelineEntry, Sendable {
    public let date: Date
    public let planned: WidgetPlannedEntry
    public let theme: WidgetThemePreference
    public let dormBuildingName: String

    public init(
        date: Date,
        planned: WidgetPlannedEntry,
        theme: WidgetThemePreference = WidgetThemePreference(),
        dormBuildingName: String = ""
    ) {
        self.date = date
        self.planned = planned
        self.theme = theme
        self.dormBuildingName = dormBuildingName
    }

    public static func placeholder(at now: Date = Date()) -> LaundryWidgetEntry {
        let sampleTask = WidgetRedactedTask(
            id: "preview",
            machineId: "m1",
            machineName: "1 号洗衣机",
            kind: .washer,
            startAt: now.addingTimeInterval(-18 * 60),
            finishAt: now.addingTimeInterval(14 * 60),
            completionConfirmed: false
        )
        let planned = WidgetPlannedEntry(
            date: now,
            mode: .running(remainingMinutes: 14),
            primaryTask: sampleTask,
            additionalTaskCount: 0,
            statusText: "预计剩余 14 分钟",
            progress: 0.56
        )
        return LaundryWidgetEntry(
            date: now,
            planned: planned,
            theme: WidgetThemePreference(appearance: .system, palette: .blue),
            dormBuildingName: "桂园"
        )
    }
}

/// Strictly read-only WidgetKit provider reading ONLY the redacted App Group snapshot.
/// Zero Keychain access and zero network requests inside the widget extension.
public struct LaundryWidgetProvider: TimelineProvider {
    public typealias Entry = LaundryWidgetEntry

    private let appGroupIdentifier: String

    public init() {
        if let configured = Bundle.main.infoDictionary?["WeShirtAppGroup"] as? String,
           !configured.isEmpty,
           !configured.contains("$(") {
            self.appGroupIdentifier = configured
        } else {
            self.appGroupIdentifier = AppGroupSnapshotStore.appGroupIdentifier
        }
    }

    public func placeholder(in context: Context) -> LaundryWidgetEntry {
        LaundryWidgetEntry.placeholder()
    }

    public func getSnapshot(in context: Context, completion: @escaping (LaundryWidgetEntry) -> Void) {
        if context.isPreview {
            completion(LaundryWidgetEntry.placeholder())
            return
        }
        let now = Date()
        let snapshot = AppGroupSnapshotStore(suiteName: appGroupIdentifier).load()
        let plan = WidgetTimelinePlanner.plan(snapshot: snapshot, now: now)
        let first = plan.entries.first ?? WidgetPlannedEntry(
            date: now,
            mode: .empty,
            primaryTask: nil,
            additionalTaskCount: 0,
            statusText: "暂无进行中的洗衣任务",
            progress: 0.0
        )
        completion(
            LaundryWidgetEntry(
                date: first.date,
                planned: first,
                theme: snapshot?.theme ?? WidgetThemePreference(),
                dormBuildingName: snapshot?.dormBuildingName ?? ""
            )
        )
    }

    public func getTimeline(in context: Context, completion: @escaping (Timeline<LaundryWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = AppGroupSnapshotStore(suiteName: appGroupIdentifier).load()
        let plan = WidgetTimelinePlanner.plan(snapshot: snapshot, now: now)
        let theme = snapshot?.theme ?? WidgetThemePreference()
        let building = snapshot?.dormBuildingName ?? ""

        let entries = plan.entries.map { planned in
            LaundryWidgetEntry(
                date: planned.date,
                planned: planned,
                theme: theme,
                dormBuildingName: building
            )
        }

        let policy: TimelineReloadPolicy
        switch plan.reloadPolicy {
        case .never:
            policy = .never
        case let .after(date):
            policy = .after(date)
        }

        completion(Timeline(entries: entries, policy: policy))
    }
}

// MARK: - Shared Widget Visual Helpers (Self-contained for WeShirtWidgets target)

enum WidgetVisualStyle {
    static func accentColor(for palette: WeShirtPalette) -> Color {
        switch palette {
        case .blue: return Color(red: 0x29 / 255.0, green: 0x65 / 255.0, blue: 0xD9 / 255.0)
        case .green: return Color(red: 0x28 / 255.0, green: 0x76 / 255.0, blue: 0x5D / 255.0)
        case .purple: return Color(red: 0x74 / 255.0, green: 0x52 / 255.0, blue: 0xB0 / 255.0)
        case .system: return .accentColor
        }
    }

    static func statusColor(for mode: WidgetEntryMode, palette: WeShirtPalette) -> Color {
        switch mode {
        case .empty:
            return Color(red: 0x6B / 255.0, green: 0x72 / 255.0, blue: 0x80 / 255.0)
        case .running:
            return accentColor(for: palette)
        case .awaitingConfirmation:
            return Color(red: 0xE2 / 255.0, green: 0xBD / 255.0, blue: 0x68 / 255.0)
        case .readyForPickup:
            return Color(red: 0x22 / 255.0, green: 0xC5 / 255.0, blue: 0x5E / 255.0)
        case .unverified:
            return Color(red: 0xF9 / 255.0, green: 0x73 / 255.0, blue: 0x16 / 255.0)
        }
    }

    static func preferredColorScheme(for appearance: WeShirtAppearance) -> ColorScheme? {
        switch appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    static func widgetBackground(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0x16 / 255.0, green: 0x1B / 255.0, blue: 0x22 / 255.0)
            : Color(red: 0xF8 / 255.0, green: 0xFA / 255.0, blue: 0xFC / 255.0)
    }

    static func shortHeadline(for planned: WidgetPlannedEntry) -> String {
        switch planned.mode {
        case .empty:
            return "空闲"
        case let .running(remaining):
            return "\(remaining) 分钟"
        case .awaitingConfirmation:
            return "即将完成"
        case .readyForPickup:
            return "请取衣"
        case .unverified:
            return "待同步"
        }
    }
}

/// Static 2D front-loading washer / dryer glyph for Home Screen widgets.
struct StaticWasherGlyphView: View {
    let kind: MachineKind
    let ringColor: Color
    let progress: Double
    let isIdle: Bool

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let xOff = (size.width - side) / 2
            let yOff = (size.height - side) / 2
            let bodyRect = CGRect(x: xOff + side * 0.08, y: yOff + side * 0.06, width: side * 0.84, height: side * 0.88)
            let bodyPath = Path(roundedRect: bodyRect, cornerRadius: side * 0.16)

            context.fill(bodyPath, with: .color(ringColor.opacity(isIdle ? 0.10 : 0.14)))
            context.stroke(bodyPath, with: .color(ringColor.opacity(isIdle ? 0.35 : 0.55)), lineWidth: max(1.5, side * 0.032))

            // Top control panel separator
            let panelY = bodyRect.minY + bodyRect.height * 0.24
            var sep = Path()
            sep.move(to: CGPoint(x: bodyRect.minX + side * 0.04, y: panelY))
            sep.addLine(to: CGPoint(x: bodyRect.maxX - side * 0.04, y: panelY))
            context.stroke(sep, with: .color(ringColor.opacity(0.32)), lineWidth: max(1.0, side * 0.02))

            // Control drawer + indicator dots
            let drawerRect = CGRect(
                x: bodyRect.minX + bodyRect.width * 0.12,
                y: bodyRect.minY + bodyRect.height * 0.08,
                width: bodyRect.width * 0.26,
                height: bodyRect.height * 0.08
            )
            context.fill(Path(roundedRect: drawerRect, cornerRadius: side * 0.02), with: .color(ringColor.opacity(0.45)))

            let knobSize = side * 0.075
            let knobRect = CGRect(
                x: bodyRect.maxX - bodyRect.width * 0.22 - knobSize / 2,
                y: bodyRect.minY + bodyRect.height * 0.12 - knobSize / 2,
                width: knobSize,
                height: knobSize
            )
            context.fill(Path(ellipseIn: knobRect), with: .color(ringColor))

            // Drum door outer ring (colored state ring)
            let drumDiameter = side * 0.46
            let drumCenter = CGPoint(x: bodyRect.midX, y: panelY + (bodyRect.maxY - panelY) * 0.52)
            let drumRect = CGRect(
                x: drumCenter.x - drumDiameter / 2,
                y: drumCenter.y - drumDiameter / 2,
                width: drumDiameter,
                height: drumDiameter
            )
            context.fill(Path(ellipseIn: drumRect), with: .color(ringColor.opacity(isIdle ? 0.06 : 0.12)))
            context.stroke(Path(ellipseIn: drumRect), with: .color(ringColor), lineWidth: max(2.0, side * 0.055))

            // Inner water/heat wave arc when active
            if !isIdle {
                let innerR = drumDiameter * 0.34
                var arc = Path()
                let sweep = max(0.12, min(1.0, progress)) * 360.0
                arc.addArc(
                    center: drumCenter,
                    radius: innerR,
                    startAngle: .degrees(-90),
                    endAngle: .degrees(-90 + sweep),
                    clockwise: false
                )
                context.stroke(
                    arc,
                    with: .color(kind == .dryer ? Color.orange : ringColor),
                    style: StrokeStyle(lineWidth: max(1.8, side * 0.045), lineCap: .round)
                )
            }
        }
    }
}

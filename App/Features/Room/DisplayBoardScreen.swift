import SwiftUI
import UIKit
import WeShirtCore

/// Fullscreen kiosk display board for the selected dormitory building.
/// Updates its clock every second using the monotonic server clock and keeps the screen awake while visible.
struct DisplayBoardScreen: View {
    let store: AppStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var previousIdleTimerDisabled = false

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private var buildingName: String {
        let name = store.currentBuildingName
        return name.isEmpty ? "当前宿舍楼" : name
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { _ in
            let clock = store.board?.clock ?? store.clock
            let now = clock.now()
            let machines = store.board?.machines ?? []
            let summary = summarize(machines: machines, now: now)
            let floors = groupedFloors(machines: machines, now: now)
            let staleMinutes = clock.staleMinutes(
                updatedAt: store.board?.updatedAt,
                reportedAgeSeconds: store.board?.freshness.ageSeconds
            )

            GeometryReader { proxy in
                let wide = proxy.size.width >= 600
                let columns = [GridItem(.adaptive(minimum: wide ? 210 : 150), spacing: 12)]

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        // Header clock + exit
                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(Self.clockFormatter.string(from: now))
                                    .font(.system(size: wide ? 48 : 34, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                Text(buildingName)
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Button("返回列表") {
                                dismiss()
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("display-board-close")
                        }

                        // Giant idle hero
                        VStack(spacing: 4) {
                            Text(store.board?.updatedAt == nil && machines.isEmpty ? "—" : "\(summary.idle)")
                                .font(.system(size: wide ? 124 : 92, weight: .black, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(Color(hex: 0x22A55B))
                            Text("台空闲")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)

                        // 4 summary cards
                        HStack(spacing: 8) {
                            summaryTile(label: "总台数", count: machines.count, tint: .primary, wide: wide)
                            summaryTile(label: "空闲", count: summary.idle, tint: WeShirtStatusColor.idle, wide: wide)
                            summaryTile(label: "使用中", count: summary.occupied, tint: WeShirtStatusColor.running, wide: wide)
                            summaryTile(label: "故障", count: summary.faulty, tint: WeShirtStatusColor.fault, wide: wide)
                        }

                        if let staleMinutes, staleMinutes >= 3 {
                            HStack(spacing: 10) {
                                Image(systemName: "clock.badge.exclamationmark")
                                    .font(.title3)
                                Text("数据已 \(formatStaleDuration(staleMinutes)) 未更新，请以现场为准")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(WeShirtTheme.staleBannerForeground(for: colorScheme))
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                WeShirtTheme.staleBannerBackground(for: colorScheme),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                            )
                        }

                        if machines.isEmpty {
                            Text("这栋楼暂无机器数据")
                                .font(.title3.weight(.medium))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 28)
                        } else {
                            ForEach(floors, id: \.code) { floor in
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(floor.title)
                                        .font(.title3.weight(.bold))
                                        .padding(.top, 6)

                                    LazyVGrid(columns: columns, spacing: 12) {
                                        ForEach(floor.machines) { machine in
                                            DisplayBoardMachineCard(machine: machine, now: now, wide: wide)
                                        }
                                    }
                                }
                            }
                        }

                        if let updatedAt = store.board?.updatedAt {
                            Text("最近更新 \(Self.clockFormatter.string(from: updatedAt)) · 预计时间归零仍需设备确认")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.top, 8)
                        }
                    }
                    .padding(wide ? 28 : 16)
                }
                .background(WeShirtTheme.surfaceBackground(for: colorScheme))
            }
        }
        .onAppear {
            previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onChange(of: scenePhase) { _, phase in
            UIApplication.shared.isIdleTimerDisabled = (phase == .active) ? true : previousIdleTimerDisabled
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
        }
        .accessibilityIdentifier("display-board")
    }

    private func summaryTile(label: String, count: Int, tint: Color, wide: Bool) -> some View {
        VStack(spacing: 4) {
            Text("\(count)")
                .font(.system(size: wide ? 30 : 24, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 4)
        .background(
            WeShirtTheme.cardBackground(for: colorScheme),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
        )
    }

    private struct BoardSummary {
        let idle: Int
        let occupied: Int
        let faulty: Int
    }

    private func summarize(machines: [MachineSnapshot], now: Date) -> BoardSummary {
        var idle = 0
        var occupied = 0
        var faulty = 0
        for m in machines {
            switch MachineOrdering.rank(of: m, now: now) {
            case .idle: idle += 1
            case .running, .finishingOrUncollected: occupied += 1
            case .faulty: faulty += 1
            case .unknown: break
            }
        }
        return BoardSummary(idle: idle, occupied: occupied, faulty: faulty)
    }

    private struct FloorSection {
        let code: String
        let title: String
        let machines: [MachineSnapshot]
    }

    private func groupedFloors(machines: [MachineSnapshot], now: Date) -> [FloorSection] {
        let grouped = Dictionary(grouping: machines) { machine -> String in
            if !machine.floorCode.isEmpty { return machine.floorCode }
            if !machine.floorName.isEmpty { return machine.floorName }
            return "unassigned"
        }
        return grouped
            .sorted { lhs, rhs in
                let lo = floorOrder(lhs.key)
                let ro = floorOrder(rhs.key)
                if lo != ro { return lo < ro }
                return lhs.key < rhs.key
            }
            .map { code, list in
                let firstNamed = list.first(where: { !$0.floorName.isEmpty })?.floorName
                let title: String
                if let firstNamed {
                    title = firstNamed
                } else if code == "unassigned" {
                    title = "未分层"
                } else if code.contains("楼") || code.contains("层") {
                    title = code
                } else {
                    title = "\(code) 层"
                }
                return FloorSection(
                    code: code,
                    title: title,
                    machines: MachineOrdering.sortByAvailability(list, now: now)
                )
            }
    }

    private func floorOrder(_ code: String) -> Int {
        let digits = code.components(separatedBy: CharacterSet(charactersIn: "-0123456789").inverted).joined()
        guard let value = Int(digits) else { return Int.max }
        if code.uppercased().hasPrefix("B") && value > 0 {
            return -value
        }
        return value
    }

    private func formatStaleDuration(_ minutes: Int) -> String {
        if minutes < 60 {
            return "\(minutes) 分钟"
        }
        let hours = minutes / 60
        let rem = minutes % 60
        return rem == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rem) 分钟"
    }
}

private struct DisplayBoardMachineCard: View {
    let machine: MachineSnapshot
    let now: Date
    let wide: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let status = MachineOrdering.boardStatus(of: machine, now: now)
        let palette = cardPalette(for: status.rank)
        let title = !machine.displayName.isEmpty
            ? machine.displayName
            : (machine.slot.isEmpty ? "未命名机器" : "\(machine.slot) 号机")
        let kindLabel: String = {
            switch machine.kind {
            case .dryer: return "烘干机"
            case .washer: return "洗衣机"
            case .other: return "设备"
            }
        }()

        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: wide ? 24 : 20, weight: .bold))
                .lineLimit(2)
            Text(kindLabel)
                .font(.caption.weight(.semibold))
                .opacity(0.85)
            Spacer(minLength: 4)
            Text(status.label)
                .font(.system(size: wide ? 22 : 18, weight: .bold))
            if let detail = status.detail {
                Text(detail)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
            }
        }
        .foregroundStyle(palette.foreground)
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: wide ? 168 : 148, alignment: .topLeading)
        .background(palette.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("display-machine:\(machine.id)")
    }

    private func cardPalette(for rank: MachineOrdering.AvailabilityRank) -> (background: Color, foreground: Color) {
        switch rank {
        case .idle:
            return (Color(hex: 0x86EFAC), Color(hex: 0x052E16))
        case .running:
            return (Color(hex: 0xFDE68A), Color(hex: 0x451A03))
        case .finishingOrUncollected:
            return (Color(hex: 0xFDBA74), Color(hex: 0x431407))
        case .faulty:
            return (Color(hex: 0xFCA5A5), Color(hex: 0x450A0A))
        case .unknown:
            return (WeShirtTheme.cardBackground(for: colorScheme), .secondary)
        }
    }
}

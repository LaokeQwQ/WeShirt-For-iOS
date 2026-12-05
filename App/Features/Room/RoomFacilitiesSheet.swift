import SwiftUI
import WeShirtRoomCore

/// Facility usage rules sheet for the Guiyuan laundry room (water heater, washer, dryer).
/// Matches Android v0.1.12 updated copy (no drip tray wording).
struct RoomFacilitiesSheet: View {
    @State private var selectedFacility: RoomFacilityKind
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    init(initialFacility: RoomFacilityKind = .boiler) {
        self._selectedFacility = State(initialValue: initialFacility)
    }

    private var titleText: String {
        switch selectedFacility {
        case .boiler:
            return "开水机使用须知"
        case .washerNotice:
            return "洗衣机使用须知"
        case .dryerNotice:
            return "烘干机使用须知"
        }
    }

    private var rules: [String] {
        switch selectedFacility {
        case .boiler:
            return [
                "先把水杯放稳，再刷卡接水。",
                "水温很高，接水时小心蒸汽和飞溅。",
                "接好后记得关水，给下一位留个方便。",
            ]
        case .washerNotice:
            return [
                "先在这台机器上登记，再按启动。",
                "洗完及时取衣，疑似未取状态需要现场确认。",
                "故障先看现场，再在机器上留言。",
                "地面有水先拖干，再开始下一筒。",
            ]
        case .dryerNotice:
            return [
                "衣物先脱水，再放进烘干机。",
                "到时及时取出，避免回潮。",
                "滤网有毛絮就清掉。",
                "烘干中途开门，先等滚筒停稳。",
            ]
        }
    }

    private func tabLabel(for kind: RoomFacilityKind) -> String {
        switch kind {
        case .boiler: return "开水机"
        case .washerNotice: return "洗衣机"
        case .dryerNotice: return "烘干机"
        }
    }

    private func tabIcon(for kind: RoomFacilityKind) -> String {
        switch kind {
        case .boiler: return "mug"
        case .washerNotice: return "washer"
        case .dryerNotice: return "dryer"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("设施类型", selection: $selectedFacility) {
                        ForEach(RoomFacilityKind.allCases, id: \.self) { kind in
                            Text(tabLabel(for: kind)).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            Image(systemName: tabIcon(for: selectedFacility))
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.tint)
                            Text(titleText)
                                .font(.headline)
                        }

                        Divider()

                        ForEach(Array(rules.enumerated()), id: \.offset) { index, rule in
                            HStack(alignment: .top, spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.tint)
                                    .frame(width: 22, height: 22)
                                    .background(Color.accentColor.opacity(0.14), in: Circle())
                                Text(rule)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        WeShirtTheme.cardBackground(for: colorScheme),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
                    )

                    Text("说明：桂园洗衣房实景中点击左墙告示牌或门口开水机也可直接打开对应须知。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .background(WeShirtTheme.surfaceBackground(for: colorScheme))
            .navigationTitle("设施信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("知道了") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("room-facilities-sheet")
    }
}

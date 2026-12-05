import SwiftUI
import WeShirtCore
import WeShirtRoomCore
import WeShirtRoomMetal

/// Tab 1: Laundry Room — supports native Metal 3D room (Guiyuan bound / Liuyuan preview),
/// 2D fastest-available list/card board, fullscreen display board, building picker, and half-sheet machine details.
struct RoomTabView: View {
    let store: AppStore

    @State private var controller = RoomSceneController()
    @State private var selectedMachine: MachineSnapshot?
    @State private var sheetDetent: PresentationDetent = .medium
    @State private var activeFacility: RoomFacilityKind?
    @State private var showBuildingPicker = false
    @State private var showDisplayBoard = false

    @State private var onlyFavorites3D = false
    @State private var boardFilterKind: BoardKindFilter = .all
    @State private var onlyFavorites2D = false
    @State private var selectedFloorCode: String?
    @State private var memoCache = RoomMemoCache()

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.weShirtTheme) private var theme

    private enum BoardKindFilter: String, CaseIterable {
        case all = "全部"
        case washer = "洗衣"
        case dryer = "烘干"
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm"
        return f
    }()

    private var currentBuildingCode: String {
        store.selectedDorm ?? store.board?.dormBuilding ?? ""
    }

    private var currentBuildingName: String {
        let name = store.currentBuildingName
        return name.isEmpty ? "选择楼栋" : name
    }

    private var activeScene: RoomSceneKind? {
        RoomSceneKind.forBuilding(currentBuildingCode)
    }

    private var performanceMode: RoomPerformanceMode {
        switch store.themeStore.roomQuality {
        case .auto: return .auto
        case .high: return .high
        case .smooth: return .smooth
        case .battery: return .battery
        }
    }

    private var favoriteSet: Set<String> {
        Set(store.favorites?.favorites ?? [])
    }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 5.0)) { _ in
                let clock = store.board?.clock ?? store.clock
                let now = clock.now()
                let machines = store.board?.machines ?? []
                let scene = activeScene
                let isPreview = scene?.isPreviewOnly == true
                let projection: WebRoomProjection = {
                    guard let scene else {
                        return WebRoomProjection(machines: [], hasBoundMachines: false)
                    }
                    return memoCache.projection(
                        scene: scene,
                        machines: machines,
                        queues: store.queues,
                        now: now
                    )
                }()
                let sceneAvailable = scene != nil && (isPreview || projection.hasBoundMachines)
                let showing3D = sceneAvailable && store.roomViewMode == .room3D && !controller.rendererUnavailable
                let isRenderingActive = showing3D
                    && scenePhase == .active
                    && store.selectedTab == .room
                    && !showDisplayBoard
                    && activeFacility == nil
                    && !showBuildingPicker

                GeometryReader { proxy in
                    let compactHeight = proxy.size.height < 480
                    ScrollView {
                        VStack(alignment: .leading, spacing: compactHeight ? 10 : 12) {
                            topBrandHeader
                                .padding(.horizontal, 16)
                                .padding(.top, 4)

                            roomDataNotices
                                .padding(.horizontal, 16)

                            if sceneAvailable {
                                roomModeSegmentedControl(showing3D: showing3D)
                                    .padding(.horizontal, 16)
                            }

                            if showing3D, let scene {
                                threeDRoomSection(
                                    scene: scene,
                                    isPreview: isPreview,
                                    projection: projection,
                                    allMachines: machines,
                                    isRenderingActive: isRenderingActive,
                                    viewportHeight: computeViewportHeight(
                                        containerHeight: proxy.size.height,
                                        compact: compactHeight,
                                        isPreview: isPreview
                                    ),
                                    compact: compactHeight
                                )
                            } else {
                                twoDMachineBoardSection(
                                    machines: machines,
                                    now: now,
                                    clock: clock,
                                    showFallbackBar: controller.rendererUnavailable && sceneAvailable
                                )
                            }
                        }
                        .padding(.bottom, 24)
                    }
                    .refreshable {
                        await store.refreshAll(force: true)
                    }
                    .background(WeShirtTheme.surfaceBackground(for: colorScheme))
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .onAppear {
            wireControllerCallbacks()
            consumePendingFocusIfNeeded()
        }
        .onChange(of: store.selectedDorm) { _, _ in
            controller.clearSelection()
            selectedFloorCode = nil
            onlyFavorites3D = false
            onlyFavorites2D = false
            if activeScene == nil {
                store.roomViewMode = .list
            }
        }
        .onChange(of: store.pendingMachineFocusId) { _, _ in
            consumePendingFocusIfNeeded()
        }
        .sheet(item: $selectedMachine, onDismiss: {
            controller.clearSelection()
        }) { machine in
            MachineDetailHalfSheet(
                store: store,
                machine: machine,
                onDismiss: {
                    selectedMachine = nil
                }
            )
            .weShirtHalfSheet(selectedDetent: $sheetDetent, allowBackgroundInteraction: true)
        }
        .sheet(item: $activeFacility) { facility in
            RoomFacilitiesSheet(initialFacility: facility)
        }
        .sheet(isPresented: $showBuildingPicker) {
            buildingPickerSheet
        }
        .fullScreenCover(isPresented: $showDisplayBoard) {
            DisplayBoardScreen(store: store)
        }
    }

    // MARK: - Top Brand Header (No manual refresh button!)

    private var topBrandHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("WeShirt")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.primary)
                Text("把等衣的时间，留给生活")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                showBuildingPicker = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "building.2")
                        .font(.caption.weight(.semibold))
                    Text(currentBuildingName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .weShirtGlassCapsule(interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("room-building-picker-button")

            Button {
                showDisplayBoard = true
            } label: {
                Image(systemName: "tv")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .weShirtGlassCapsule(interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("全屏大屏看板")
            .accessibilityIdentifier("room-display-board-button")
        }
    }

    // MARK: - Notices

    @ViewBuilder
    private var roomDataNotices: some View {
        if store.boardFromCache {
            HistoricalBoardBanner()
        }

        if let errorText = store.boardError, !errorText.isEmpty {
            let parsed = parseErrorBanner(
                errorText,
                fallbackStatus: store.boardErrorStatusCode,
                fallbackEventId: store.lastErrorEventId
            )
            WeShirtErrorBanner(
                message: parsed.message,
                statusCode: parsed.statusCode,
                eventId: parsed.eventId,
                retryAction: {
                    Task { await store.refreshAll(force: true) }
                }
            )
        } else if let warning = store.board?.warning,
                  !warning.isEmpty,
                  warning != PublicRoomCache.historicalBoardLoadingMessage {
            let parsed = parseErrorBanner(
                warning,
                fallbackStatus: store.board?.freshness.syncFailed == true ? 503 : 0,
                fallbackEventId: store.board?.freshness.eventId ?? store.lastErrorEventId
            )
            WeShirtErrorBanner(
                message: parsed.message,
                statusCode: parsed.statusCode,
                eventId: parsed.eventId,
                retryAction: {
                    Task { await store.refreshAll(force: true) }
                }
            )
        }
    }

    // MARK: - 3D / List Switch

    private func roomModeSegmentedControl(showing3D: Bool) -> some View {
        let selectionBinding = Binding<RoomViewMode>(
            get: { showing3D ? .room3D : .list },
            set: { next in
                if next == .room3D {
                    controller.retry3D()
                }
                store.roomViewMode = next
            }
        )
        return Picker("视图模式", selection: selectionBinding) {
            Text("3D 洗衣房").tag(RoomViewMode.room3D)
            Text("机器列表").tag(RoomViewMode.list)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("room-view-mode")
    }

    // MARK: - 3D Laundry Room Section

    @ViewBuilder
    private func threeDRoomSection(
        scene: RoomSceneKind,
        isPreview: Bool,
        projection: WebRoomProjection,
        allMachines: [MachineSnapshot],
        isRenderingActive: Bool,
        viewportHeight: CGFloat,
        compact: Bool
    ) -> some View {
        let filteredBoardMachines = allMachines.filter { !onlyFavorites3D || favoriteSet.contains($0.id) }
        let shortcutMachines = onlyFavorites3D
            ? projection.machines.filter { favoriteSet.contains($0.id) }
            : projection.machines

        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            if !isPreview {
                let idleCount = filteredBoardMachines.count { $0.state == .idle && !$0.suspectedUncollected }
                HStack(spacing: 8) {
                    Button {
                        onlyFavorites3D.toggle()
                    } label: {
                        Label("常用", systemImage: onlyFavorites3D ? "star.fill" : "star")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(
                                onlyFavorites3D ? theme.accentSoftSurface : WeShirtTheme.cardBackground(for: colorScheme),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(onlyFavorites3D ? theme.accent : WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 0.75)
                            )
                            .foregroundStyle(onlyFavorites3D ? theme.accent : .primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("常用机器")
                    .accessibilityIdentifier("room-favorites-button")

                    Button {
                        activeFacility = .boiler
                    } label: {
                        Label("设施", systemImage: "info.circle")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(
                                WeShirtTheme.cardBackground(for: colorScheme),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 0.75)
                            )
                            .foregroundStyle(.primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("设施信息")
                    .accessibilityIdentifier("room-facilities-button")

                    Spacer(minLength: 4)

                    HStack(spacing: 5) {
                        Circle()
                            .fill(idleCount > 0 ? WeShirtStatusColor.idle : WeShirtStatusColor.running)
                            .frame(width: 6, height: 6)
                        Text("\(filteredBoardMachines.count) 台 · \(idleCount) 空闲")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 11)
                    .frame(height: 34)
                    .background(WeShirtTheme.cardBackground(for: colorScheme), in: Capsule())
                    .overlay(Capsule().strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 0.75))
                }
                .padding(.horizontal, 16)
            }

            // Metal 3D Viewport with Liquid Glass overlays
            ZStack {
                LaundryRoomMetalViewRepresentable(
                    scene: scene,
                    machines: projection.machines,
                    performanceMode: performanceMode,
                    isRenderingActive: isRenderingActive,
                    controller: controller
                )
                .id(scene)

                // Top-right independent overview reset button
                VStack {
                    HStack {
                        Spacer()
                        WeShirtGlassContainer {
                            Button {
                                controller.resetOverviewCamera()
                            } label: {
                                Label("返回房间全景", systemImage: "arrow.counterclockwise")
                                    .labelStyle(.iconOnly)
                                    .font(.subheadline.weight(.semibold))
                                    .frame(width: 38, height: 38)
                                    .foregroundStyle(.primary)
                                    .weShirtGlassCapsule(interactive: true)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("返回房间全景")
                            .accessibilityIdentifier("room-reset-overview-button")
                        }
                    }
                    Spacer()
                }
                .padding(12)

                // Bottom-left status legend capsule
                VStack {
                    Spacer()
                    HStack {
                        WeShirtGlassContainer {
                            HStack(spacing: 10) {
                                if isPreview {
                                    Text("机位尚未绑定")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                } else {
                                    legendItem("空闲", color: WeShirtStatusColor.idle)
                                    legendItem("使用中", color: WeShirtStatusColor.running)
                                    legendItem("疑似未取", color: WeShirtStatusColor.attention)
                                    legendItem("故障", color: WeShirtStatusColor.fault)
                                }
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .weShirtGlassCapsule()
                        }
                        Spacer()
                    }
                }
                .padding(12)

                // Top-center 3s auto-downgrade / info toast
                if let toast = controller.toastMessage {
                    VStack {
                        Text(toast)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .weShirtGlassCapsule()
                            .transition(.opacity.combined(with: .move(edge: .top)))
                            .accessibilityIdentifier("room-quality-toast")
                        Spacer()
                    }
                    .padding(.top, 14)
                    .padding(.horizontal, 58)
                }

                // Empty overlay for Guiyuan when no machines match
                if !isPreview && filteredBoardMachines.isEmpty {
                    Text(onlyFavorites3D ? "还没有收藏机器" : "当前楼栋暂无机器数据")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .weShirtGlassRoundedCard(cornerRadius: 16)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: viewportHeight)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 0.75)
            )
            .padding(.horizontal, 12)
            .weShirtMotionAnimation(.easeInOut(duration: 0.22), value: controller.toastMessage)
            .accessibilityIdentifier("native-room-scene")

            // Slim single-row floating capsule dock in grouped physical order: D1, 1, 2, 3, 4, D2, 7, 6, 5
            if !isPreview {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(shortcutMachines, id: \.id) { roomMachine in
                            quickSlotButton(roomMachine, allMachines: allMachines)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 2)
                }
                .frame(height: 38)
                .accessibilityIdentifier("room-machine-shortcuts")
            }
        }
    }

    private func legendItem(_ label: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.primary)
        }
    }

    private func quickSlotButton(_ roomMachine: RoomMachine, allMachines: [MachineSnapshot]) -> some View {
        let bound = !roomMachine.id.hasPrefix("unbound:")
        let selected = controller.selectedMachineId == roomMachine.id
        let statusColor = roomStateColor(roomMachine.state)
        let typeTag = roomMachine.isDryer ? "烘干" : "洗衣"
        let statusLabel = roomStateLabel(roomMachine.state, bound: bound)

        return Button {
            guard bound, let matched = allMachines.first(where: { $0.id == roomMachine.id }) else {
                controller.showToast("该机位尚未绑定设备，请在机器列表选择")
                return
            }
            controller.focusMachine(id: matched.id)
            sheetDetent = .medium
            selectedMachine = matched
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(selected ? Color.white : statusColor)
                    .frame(width: 6, height: 6)
                Text(typeTag)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(selected ? Color.white.opacity(0.9) : .secondary)
                    .lineLimit(1)
                Text(roomMachine.slot)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background(
                selected ? theme.accent : WeShirtTheme.cardBackground(for: colorScheme),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(selected ? theme.accent : WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 0.75)
            )
            .foregroundStyle(selected ? .white : .primary)
        }
        .buttonStyle(.plain)
        .disabled(!bound)
        .opacity(bound ? 1.0 : 0.45)
        .accessibilityLabel("\(roomMachine.slot) 号\(roomMachine.isDryer ? "烘干机" : "洗衣机")，\(statusLabel)")
        .accessibilityIdentifier("room-slot:\(roomMachine.slot)")
    }

    private func roomStateLabel(_ state: RoomMachineState, bound: Bool) -> String {
        switch state {
        case .idle: return "空闲"
        case .running, .finishing: return "使用中"
        case .awaitingPickup: return "疑似未取"
        case .review: return "待复核"
        case .fault: return "故障"
        case .unknown: return bound ? "状态待更新" : "未绑定"
        }
    }

    private func roomStateColor(_ state: RoomMachineState) -> Color {
        switch state {
        case .idle: return WeShirtStatusColor.idle
        case .running: return WeShirtStatusColor.running
        case .finishing: return WeShirtStatusColor.finishing
        case .review, .awaitingPickup: return WeShirtStatusColor.attention
        case .fault: return WeShirtStatusColor.fault
        case .unknown: return WeShirtStatusColor.unknown
        }
    }

    private func computeViewportHeight(containerHeight: CGFloat, compact: Bool, isPreview: Bool) -> CGFloat {
        if compact {
            return max(180, containerHeight - 156)
        }
        let chromeReserve: CGFloat = isPreview ? 156 : 216
        return max(340, min(620, containerHeight - chromeReserve))
    }

    // MARK: - 2D Machine Board Section

    @ViewBuilder
    private func twoDMachineBoardSection(
        machines: [MachineSnapshot],
        now: Date,
        clock: PlatformClock,
        showFallbackBar: Bool
    ) -> some View {
        let ordered = memoCache.orderedMachines(machines: machines, now: now)
        let floors = uniqueFloors(from: machines)
        let effectiveFloor = floors.contains(where: { $0.code == selectedFloorCode }) ? selectedFloorCode : nil
        let visible = ordered.filter { machine in
            let matchesFloor = effectiveFloor == nil || machine.floorCode == effectiveFloor
            let matchesKind: Bool = {
                switch boardFilterKind {
                case .all: return true
                case .washer: return machine.kind == .washer
                case .dryer: return machine.kind == .dryer
                }
            }()
            let matchesFav = !onlyFavorites2D || favoriteSet.contains(machine.id)
            return matchesFloor && matchesKind && matchesFav
        }
        let groups: [(kind: MachineKind, title: String, items: [MachineSnapshot])] = [
            (.washer, "洗衣机", visible.filter { $0.kind == .washer }),
            (.dryer, "烘干机", visible.filter { $0.kind == .dryer }),
            (.other, "其他设备", visible.filter { $0.kind == .other }),
        ].filter { !$0.items.isEmpty }

        let idleTotal = machines.count { $0.state == .idle && !$0.suspectedUncollected }
        let occupiedTotal = machines.count {
            $0.state == .occupied || $0.state == .abnormal || ($0.state == .idle && $0.suspectedUncollected)
        }
        let faultyTotal = machines.count { $0.state == .faulty }
        let staleMinutes = clock.staleMinutes(
            updatedAt: store.board?.updatedAt,
            reportedAgeSeconds: store.board?.freshness.ageSeconds
        )

        VStack(alignment: .leading, spacing: 12) {
            if showFallbackBar {
                HStack {
                    Text("已切换机器列表")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("重试 3D") {
                        controller.retry3D()
                        store.roomViewMode = .room3D
                    }
                    .font(.footnote.weight(.semibold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    WeShirtTheme.cardBackground(for: colorScheme),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .padding(.horizontal, 16)
                .accessibilityIdentifier("room-3d-fallback-bar")
            }

            // Summary strip
            HStack(spacing: 8) {
                boardSummaryPill(label: "本楼机器", count: machines.count, tint: .primary)
                boardSummaryPill(label: "空闲", count: idleTotal, tint: WeShirtStatusColor.idle)
                boardSummaryPill(label: "占用", count: occupiedTotal, tint: WeShirtStatusColor.running)
                boardSummaryPill(label: "故障", count: faultyTotal, tint: WeShirtStatusColor.fault)
            }
            .padding(.horizontal, 16)

            // Updated timestamp & stale notice
            VStack(alignment: .leading, spacing: 2) {
                if let updatedAt = store.board?.updatedAt {
                    Text("更新于 \(Self.timeFormatter.string(from: updatedAt))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("更新时间待确认")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let staleMinutes, staleMinutes >= 3 {
                    Text("平台状态已有 \(formatStaleMinutes(staleMinutes)) 未更新，请以现场为准")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)

            // Header + List/Cards toggle
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("最快可用")
                        .font(.headline)
                    Text("空闲优先 · 按预计结束排序")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 4) {
                    layoutToggleButton(mode: .list, icon: "list.bullet", label: "列表视图")
                    layoutToggleButton(mode: .cards, icon: "square.grid.2x2", label: "卡片视图")
                }
            }
            .padding(.horizontal, 16)

            // Filter chips (All / Washer / Dryer / Favorites)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(BoardKindFilter.allCases, id: \.self) { kind in
                        filterChip(
                            title: kind.rawValue,
                            selected: boardFilterKind == kind
                        ) {
                            boardFilterKind = kind
                        }
                    }
                    filterChip(
                        title: "常用",
                        systemImage: onlyFavorites2D ? "star.fill" : "star",
                        selected: onlyFavorites2D
                    ) {
                        onlyFavorites2D.toggle()
                    }
                }
                .padding(.horizontal, 16)
            }

            // Floor filter chips when floors exist
            if floors.count > 1 || floors.contains(where: { !$0.code.isEmpty }) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip(title: "本楼全部", selected: effectiveFloor == nil) {
                            selectedFloorCode = nil
                        }
                        ForEach(floors, id: \.code) { floor in
                            filterChip(title: floor.name, selected: effectiveFloor == floor.code) {
                                selectedFloorCode = floor.code
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            if visible.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(onlyFavorites2D ? "暂无常用机器" : emptyTitleForFilter(boardFilterKind))
                        .font(.headline)
                    Text(onlyFavorites2D
                         ? "当前分类没有收藏的机器，可先在机器详情中收藏。"
                         : "当前范围没有这类设备，可切换分类或检查楼栋选择。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    WeShirtTheme.cardBackground(for: colorScheme),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .padding(.horizontal, 16)
            } else {
                ForEach(groups, id: \.kind) { group in
                    let availableCount = group.items.count { $0.state == .idle && !$0.suspectedUncollected }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Text(group.title)
                                .font(.subheadline.weight(.bold))
                            Text("\(group.items.count) 台 · \(availableCount) 台空闲")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16)

                        if store.listLayoutMode == .cards {
                            let columns = [GridItem(.adaptive(minimum: 158), spacing: 10)]
                            LazyVGrid(columns: columns, spacing: 10) {
                                ForEach(group.items) { machine in
                                    machineBoardCard(machine: machine, now: now, compactCard: true)
                                }
                            }
                            .padding(.horizontal, 16)
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(group.items) { machine in
                                    machineBoardCard(machine: machine, now: now, compactCard: false)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("machine-board")
    }

    private func boardSummaryPill(label: String, count: Int, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(count)")
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
            WeShirtTheme.cardBackground(for: colorScheme),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
        )
    }

    private func layoutToggleButton(mode: MachineListLayoutMode, icon: String, label: String) -> some View {
        let active = store.listLayoutMode == mode
        return Button {
            store.listLayoutMode = mode
        } label: {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(active ? theme.accent : .secondary)
                .frame(width: 38, height: 38)
                .background(
                    active ? theme.accentSoftSurface : Color.clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func filterChip(title: String, systemImage: String? = nil, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.caption.weight(.semibold))
                }
                Text(title)
                    .font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                selected ? theme.accentSoftSurface : WeShirtTheme.cardBackground(for: colorScheme),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(selected ? theme.accent : WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
            )
            .foregroundStyle(selected ? theme.accent : .primary)
        }
        .buttonStyle(.plain)
    }

    private func machineBoardCard(machine: MachineSnapshot, now: Date, compactCard: Bool) -> some View {
        let status = MachineOrdering.boardStatus(of: machine, now: now)
        let isFavorite = favoriteSet.contains(machine.id)
        let statusColor = rankColor(status.rank)
        let kindIcon = machine.kind == .dryer ? "dryer" : "washer"
        let kindLabel = machine.kind == .dryer ? "烘干" : (machine.kind == .washer ? "洗衣" : "其他设备")
        let subtitleParts = [kindLabel, machine.floorName.isEmpty ? machine.floorCode : machine.floorName]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

        return Button {
            sheetDetent = .medium
            selectedMachine = machine
        } label: {
            VStack(alignment: .leading, spacing: compactCard ? 8 : 10) {
                if compactCard {
                    HStack {
                        HStack(spacing: 4) {
                            Image(systemName: kindIcon)
                                .font(.caption)
                            Text(machine.slot.isEmpty ? "—" : machine.slot)
                                .font(.subheadline.weight(.bold).monospacedDigit())
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(theme.accentSoftSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(theme.accent)

                        Spacer()
                        if isFavorite {
                            Image(systemName: "star.fill")
                                .font(.caption)
                                .foregroundStyle(theme.accent)
                        }
                    }

                    Text(machine.displayName.isEmpty ? "未命名设备" : machine.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    if !subtitleParts.isEmpty {
                        Text(subtitleParts)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    HStack(spacing: 12) {
                        VStack(spacing: 3) {
                            Text(machine.slot.isEmpty ? "—" : machine.slot)
                                .font(.title3.weight(.bold).monospacedDigit())
                                .lineLimit(1)
                            Image(systemName: kindIcon)
                                .font(.caption)
                        }
                        .frame(width: 50, height: 54)
                        .background(theme.accentSoftSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundStyle(theme.accent)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(machine.displayName.isEmpty ? "未命名设备" : machine.displayName)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            if !subtitleParts.isEmpty {
                                Text(subtitleParts)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer(minLength: 6)

                        Image(systemName: isFavorite ? "star.fill" : "chevron.right")
                            .font(isFavorite ? .body : .footnote.weight(.semibold))
                            .foregroundStyle(isFavorite ? theme.accent : .secondary)
                    }
                }

                // Status badge + countdown detail
                if compactCard {
                    VStack(alignment: .leading, spacing: 4) {
                        statusPill(status.label, color: statusColor)
                        if let detail = status.detail {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                } else {
                    HStack(spacing: 8) {
                        statusPill(status.label, color: statusColor)
                        if let detail = status.detail {
                            Text(detail)
                                .font(.subheadline.weight(status.rank == .running ? .semibold : .regular))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                }

                if !machine.originalName.isEmpty && machine.originalName != machine.displayName {
                    Text("原名：\(machine.originalName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                let careTags = [
                    machine.useDisinfectant ? "已用消毒液" : nil,
                    machine.selfCleaned ? "已自清洁" : nil,
                ].compactMap { $0 }
                if !careTags.isEmpty {
                    Text(careTags.joined(separator: " · "))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(theme.accent)
                }

                if !machine.note.isEmpty {
                    Text("备注：\(machine.note)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                if !machine.health.label.isEmpty {
                    Text(machine.health.label)
                        .font(.caption)
                        .foregroundStyle(status.rank == .faulty ? WeShirtStatusColor.fault : .secondary)
                        .lineLimit(2)
                }
            }
            .padding(compactCard ? 12 : 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                WeShirtTheme.cardBackground(for: colorScheme),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("machine:\(machine.id)")
    }

    private func statusPill(_ label: String, color: Color) -> some View {
        Text(label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
    }

    private func rankColor(_ rank: MachineOrdering.AvailabilityRank) -> Color {
        switch rank {
        case .idle: return WeShirtStatusColor.idle
        case .running: return WeShirtStatusColor.running
        case .finishingOrUncollected: return WeShirtStatusColor.attention
        case .faulty: return WeShirtStatusColor.fault
        case .unknown: return WeShirtStatusColor.unknown
        }
    }

    // MARK: - Building Picker Sheet

    private var buildingPickerSheet: some View {
        let buildings = store.site?.enabledBuildings ?? store.site?.buildings ?? []
        return NavigationStack {
            List {
                if buildings.isEmpty {
                    Text("暂无可选宿舍楼，请稍后下拉刷新。")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(buildings) { building in
                        let selected = building.code == currentBuildingCode
                        Button {
                            showBuildingPicker = false
                            Task {
                                await store.selectDorm(building.code, persistToProfile: false)
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(building.name.isEmpty ? building.code : building.name)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    if let scene = RoomSceneKind.forBuilding(building.code) {
                                        Text(scene.isPreviewOnly ? "支持 3D 洗衣房预览" : "支持 3D 洗衣房实景")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(theme.accent)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("选择宿舍楼")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showBuildingPicker = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Helpers

    private func wireControllerCallbacks() {
        controller.onMachineTapped = { machineId in
            guard let matched = store.board?.machines.first(where: { $0.id == machineId }) else {
                controller.showToast("该机位尚未绑定设备，请在机器列表选择")
                return
            }
            sheetDetent = .medium
            selectedMachine = matched
        }
        controller.onFacilityTapped = { facility in
            activeFacility = facility
        }
    }

    private func consumePendingFocusIfNeeded() {
        guard let targetId = store.pendingMachineFocusId, !targetId.isEmpty else { return }
        store.pendingMachineFocusId = nil
        if let matched = store.board?.machines.first(where: { $0.id == targetId }) {
            controller.focusMachine(id: matched.id)
            sheetDetent = .medium
            selectedMachine = matched
        }
    }

    private func uniqueFloors(from machines: [MachineSnapshot]) -> [(code: String, name: String)] {
        var seen = Set<String>()
        var result: [(code: String, name: String)] = []
        for m in machines where seen.insert(m.floorCode).inserted {
            let name = !m.floorName.isEmpty ? m.floorName : (!m.floorCode.isEmpty ? m.floorCode : "其他位置")
            result.append((m.floorCode, name))
        }
        return result
    }

    private func emptyTitleForFilter(_ filter: BoardKindFilter) -> String {
        switch filter {
        case .washer: return "暂无洗衣机"
        case .dryer: return "暂无烘干机"
        case .all: return "暂无机器数据"
        }
    }

    private func formatStaleMinutes(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = minutes / 60
        let rem = minutes % 60
        return rem == 0 ? "\(hours) 小时" : "\(hours) 小时 \(rem) 分钟"
    }

    private func parseErrorBanner(
        _ raw: String,
        fallbackStatus: Int = 0,
        fallbackEventId: String?
    ) -> (message: String, statusCode: Int, eventId: String) {
        let lines = raw.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let message = lines.first ?? raw
        var statusCode = fallbackStatus
        var eventId = fallbackEventId ?? ""
        for line in lines {
            if let range = line.range(of: "状态码 ") {
                let tail = line[range.upperBound...]
                let digits = tail.prefix { $0.isNumber }
                if let parsed = Int(digits) { statusCode = parsed }
            }
            if let range = line.range(of: "事件 ") {
                let tail = line[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                if !tail.isEmpty { eventId = tail }
            }
        }
        if eventId.isEmpty {
            eventId = APIError.generateClientEventId()
        }
        return (message, statusCode, eventId)
    }
}

extension RoomFacilityKind: @retroactive Identifiable {
    public var id: String { rawValue }
}

/// Lightweight main-actor memoization cache avoiding redundant 3D projections & 2D sorts on SwiftUI layout passes.
@MainActor
private final class RoomMemoCache {
    private var lastScene: RoomSceneKind?
    private var lastMachines: [MachineSnapshot] = []
    private var lastQueues: [QueueEntry] = []
    private var lastProjectionBucket: Int64 = .min
    private var cachedProjection = WebRoomProjection(machines: [], hasBoundMachines: false)

    private var lastOrderedMachinesInput: [MachineSnapshot] = []
    private var lastOrderedBucket: Int64 = .min
    private var cachedOrderedMachines: [MachineSnapshot] = []

    func projection(
        scene: RoomSceneKind,
        machines: [MachineSnapshot],
        queues: [QueueEntry],
        now: Date
    ) -> WebRoomProjection {
        let bucket = Int64(now.timeIntervalSince1970 / 15.0)
        if lastScene == scene && lastProjectionBucket == bucket && lastMachines == machines && lastQueues == queues {
            return cachedProjection
        }
        lastScene = scene
        lastProjectionBucket = bucket
        lastMachines = machines
        lastQueues = queues
        cachedProjection = RoomSceneController.project(scene: scene, machines: machines, queues: queues, now: now)
        return cachedProjection
    }

    func orderedMachines(machines: [MachineSnapshot], now: Date) -> [MachineSnapshot] {
        let bucket = Int64(now.timeIntervalSince1970 / 15.0)
        if lastOrderedBucket == bucket && lastOrderedMachinesInput == machines {
            return cachedOrderedMachines
        }
        lastOrderedBucket = bucket
        lastOrderedMachinesInput = machines
        cachedOrderedMachines = MachineOrdering.sortByAvailability(machines, now: now)
        return cachedOrderedMachines
    }
}

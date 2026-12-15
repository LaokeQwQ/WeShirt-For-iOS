import PhotosUI
import SwiftUI
import UIKit
import WeShirtCore

/// Half-sheet machine detail view presented above the 3D close-up (`.medium` default, `.large` expandable)
/// with fixed header + scrollable actions + fixed bottom primary CTA「登记我的洗衣 / 烘干」.
struct MachineDetailHalfSheet: View {
    let store: AppStore
    let machine: MachineSnapshot
    let onDismiss: () -> Void

    @State private var showRegisterSheet = false
    @State private var showCommentsSheet = false
    @State private var showContactSheet = false

    @State private var feedbackExpanded = false
    @State private var feedbackType: MachineFeedbackType = .name
    @State private var feedbackDetail = ""
    @State private var feedbackReceipt: String?

    @State private var moreActionsExpanded = false
    @State private var selectedQueueDuration: Int = 30

    @State private var actionBusy = false
    @State private var actionFeedback: String?
    @State private var actionError: APIError?
    @State private var pendingConfirmation: PendingActionConfirmation?

    // 3-strike proof form state (<= 140 KB JPEG each)
    @State private var showProofForm = false
    @State private var confirmNoEmptyBucket = false
    @State private var occupiedPhotoItem: PhotosPickerItem?
    @State private var aroundPhotoItem: PhotosPickerItem?
    @State private var occupiedPhotoDataURL: String = ""
    @State private var occupiedPreviewImage: UIImage?
    @State private var aroundPhotoDataURL: String = ""
    @State private var aroundPreviewImage: UIImage?
    @State private var compressingPhoto = false
    @State private var revealedProof: UrgeRevealReceipt?
    @State private var revealFullPhone = false
    @State private var screenCaptured = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.weShirtTheme) private var theme

    private static let queueTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm"
        return f
    }()

    /// Always resolves the newest snapshot for this machine while preserving the initial value as fallback.
    private var liveMachine: MachineSnapshot {
        store.board?.machines.first(where: { $0.id == machine.id }) ?? machine
    }

    private var isFavorite: Bool {
        store.favorites?.favorites.contains(liveMachine.id) == true
    }

    private var currentBuilding: String {
        store.selectedDorm ?? liveMachine.dormBuilding
    }

    private var machineQueues: [QueueEntry] {
        store.queues.filter { $0.machineId == liveMachine.id }
    }

    private var myQueueEntry: QueueEntry? {
        machineQueues.first(where: \.mine)
    }

    private var hasAnyQueueEntry: Bool {
        store.queues.contains(where: \.mine)
    }

    private var isOtherOccupant: Bool {
        guard let myId = store.profile?.id, !myId.isEmpty else { return false }
        return !liveMachine.occupantId.isEmpty && liveMachine.occupantId != myId
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5.0)) { _ in
            let now = (store.board?.clock ?? store.clock).now()
            let current = liveMachine
            let status = MachineOrdering.boardStatus(of: current, now: now)

            VStack(spacing: 0) {
                fixedHeader(machine: current, status: status)
                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        statusAndNoticesSection(machine: current, status: status)
                        socialEntrySection(machine: current)
                        if store.authReady {
                            machineFeedbackSection(machine: current)
                            moreActionsSection(machine: current)
                        }
                    }
                    .padding(16)
                }

                Divider()
                fixedBottomCTA(machine: current)
            }
            .background(WeShirtTheme.surfaceBackground(for: colorScheme))
        }
        .onAppear {
            selectedQueueDuration = liveMachine.kind == .dryer ? 60 : 30
            screenCaptured = isAnyScreenCaptured()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            screenCaptured = isAnyScreenCaptured()
        }
        .onChange(of: occupiedPhotoItem) { _, item in
            guard let item else { return }
            Task { await loadAndCompressProofPhoto(item: item, isOccupied: true) }
        }
        .onChange(of: aroundPhotoItem) { _, item in
            guard let item else { return }
            Task { await loadAndCompressProofPhoto(item: item, isOccupied: false) }
        }
        .alert(
            pendingConfirmation?.title ?? "",
            isPresented: Binding(
                get: { pendingConfirmation != nil },
                set: { if !$0 { pendingConfirmation = nil } }
            ),
            presenting: pendingConfirmation
        ) { confirmation in
            Button("取消", role: .cancel) {
                pendingConfirmation = nil
            }
            Button(confirmation.confirmButtonTitle, role: confirmation.isDestructive ? .destructive : nil) {
                pendingConfirmation = nil
                Task { await executeConfirmedAction(confirmation) }
            }
        } message: { confirmation in
            Text(confirmation.message)
        }
        .sheet(isPresented: $showRegisterSheet) {
            RegisterLaundrySheet(store: store, machine: liveMachine)
        }
        .sheet(isPresented: $showCommentsSheet) {
            MachineCommentsSheet(store: store, machine: liveMachine)
        }
        .sheet(isPresented: $showContactSheet) {
            ContactOccupierSheet(store: store, machine: liveMachine)
        }
        .sheet(item: $revealedProof) { receipt in
            proofReceiptSheet(receipt)
        }
        .accessibilityIdentifier("machine-detail-half-sheet")
    }

    // MARK: - Fixed Header

    private func fixedHeader(machine: MachineSnapshot, status: MachineBoardStatus) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(machine.displayName.isEmpty ? "未命名设备" : machine.displayName)
                    .font(.title3.weight(.bold))
                    .lineLimit(2)

                if !machine.originalName.isEmpty && machine.originalName != machine.displayName {
                    Text("原名：\(machine.originalName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                HStack(spacing: 8) {
                    Text(status.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(rankColor(status.rank))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(rankColor(status.rank).opacity(0.15), in: Capsule())

                    if !machine.floorName.isEmpty {
                        Text(machine.floorName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 8)

            Button {
                requestFavoriteToggle(machine: machine)
            } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.title3)
                    .foregroundStyle(isFavorite ? theme.accent : .secondary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .disabled(!store.authReady || actionBusy)
            .accessibilityLabel(isFavorite ? "取消收藏机器" : "收藏机器")
            .accessibilityIdentifier("machine-sheet-favorite")

            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭机器面板")
            .accessibilityIdentifier("machine-sheet-close")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    // MARK: - Status, Remarks & Auth Restoring

    @ViewBuilder
    private func statusAndNoticesSection(machine: MachineSnapshot, status: MachineBoardStatus) -> some View {
        if !store.isLoggedIn && (store.isLoggingIn || store.authError != nil) {
            DingTalkLoginPrompt(store: store)
        }

        if let err = actionError {
            WeShirtErrorBanner(
                message: err.message,
                statusCode: err.status,
                eventId: err.eventId
            )
        }

        if let feedback = actionFeedback, !feedback.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(WeShirtStatusColor.idle)
                Text(feedback)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WeShirtStatusColor.idle.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }

        VStack(alignment: .leading, spacing: 8) {
            if let detail = status.detail {
                Text(detail)
                    .font(.headline)
                    .foregroundStyle(.primary)
            }
            Text("设备状态以现场为准；预计时间归零后仍需确认是否结束。")
                .font(.caption)
                .foregroundStyle(.secondary)

            if !machine.note.isEmpty {
                Text("公开备注：\(machine.note)")
                    .font(.subheadline)
                    .foregroundStyle(.primary)
            }

            let careItems = [
                machine.useDisinfectant ? "已使用消毒液" : nil,
                machine.selfCleaned ? "已做自清洁" : nil,
            ].compactMap { $0 }
            if !careItems.isEmpty {
                HStack(spacing: 8) {
                    ForEach(careItems, id: \.self) { tag in
                        Text(tag)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(theme.accentSoftSurface, in: Capsule())
                    }
                }
            }

            if !machine.health.label.isEmpty {
                Text(machine.health.label)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(WeShirtStatusColor.fault)
            }

            if machine.suspectedUncollected {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                    Text("疑似未取衣 · 请先确认现场情况")
                        .font(.footnote.weight(.semibold))
                }
                .foregroundStyle(WeShirtStatusColor.attention)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WeShirtStatusColor.attention.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if !store.authReady {
                VStack(alignment: .leading, spacing: 6) {
                    Text(store.sessionRestoring ? "账号正在后台恢复，机器状态可正常查看。" : "账号暂未恢复，机器状态可正常查看。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if store.authError != nil {
                        Button("重试恢复账号") {
                            Task { await store.refreshAll(force: true) }
                        }
                        .font(.caption.weight(.semibold))
                        .disabled(store.sessionRestoring)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            WeShirtTheme.cardBackground(for: colorScheme),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
        )
    }

    // MARK: - Machine Comments & Contact Occupier

    private func socialEntrySection(machine: MachineSnapshot) -> some View {
        VStack(spacing: 10) {
            Button {
                requireLoginThen { showCommentsSheet = true }
            } label: {
                Label("查看这台机器的留言", systemImage: "bubble.left.and.bubble.right")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
            }
            .buttonStyle(.bordered)
            .disabled(!store.authReady)
            .accessibilityIdentifier("machine-sheet-comments")

            if store.authReady && isOtherOccupant {
                Button {
                    requireLoginThen { showContactSheet = true }
                } label: {
                    Label("联系使用者", systemImage: "person.wave.2")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                }
                .buttonStyle(.bordered)
                .disabled(actionBusy)
                .accessibilityIdentifier("machine-sheet-contact")
            }
        }
    }

    // MARK: - Collapsible Machine Info Feedback (<= 300 chars + Double Confirm)

    private func machineFeedbackSection(machine: MachineSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                requireLoginThen { feedbackExpanded.toggle() }
            } label: {
                HStack {
                    Text(feedbackExpanded ? "收起机器信息反馈" : "机器名称 / 位置 / 状态有误？")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Image(systemName: feedbackExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    WeShirtTheme.cardBackground(for: colorScheme),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(actionBusy)

            if feedbackExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        ForEach(MachineFeedbackType.allCases, id: \.self) { kind in
                            let selected = feedbackType == kind
                            Button(kind.label) {
                                feedbackType = kind
                            }
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(selected ? theme.accentSoftSurface : Color.clear, in: Capsule())
                            .overlay(Capsule().strokeBorder(selected ? theme.accent : WeShirtTheme.cardBorder(for: colorScheme)))
                            .foregroundStyle(selected ? theme.accent : .primary)
                            .buttonStyle(.plain)
                            .disabled(actionBusy)
                        }
                    }

                    TextField("具体情况（最多 300 字）", text: $feedbackDetail, axis: .vertical)
                        .lineLimit(3...6)
                        .textFieldStyle(.roundedBorder)
                        .disabled(actionBusy)
                        .onChange(of: feedbackDetail) { _, newValue in
                            if newValue.count > 300 {
                                feedbackDetail = String(newValue.prefix(300))
                            }
                        }

                    Text("\(feedbackDetail.count) / 300 · 交由管理员核实，不直接改变机器状态")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    if let receipt = feedbackReceipt, !receipt.isEmpty {
                        Text(receipt)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(theme.accent)
                    }

                    Button("提交反馈") {
                        let trimmed = feedbackDetail.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        let frozen = makeSnapshot(machine)
                        pendingConfirmation = PendingActionConfirmation(
                            snapshot: frozen,
                            kind: .machineFeedback(type: feedbackType, detail: trimmed),
                            title: "确认提交机器反馈",
                            message: "\(machine.displayName)\n\(trimmed)",
                            confirmButtonTitle: "确认提交",
                            isDestructive: false
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
                    .disabled(feedbackDetail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || actionBusy)
                }
                .padding(14)
                .background(
                    WeShirtTheme.cardBackground(for: colorScheme),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
        }
    }

    // MARK: - Queue, Urge, 3-Strike Proof, Fault Recovery, Dryer Stuck

    private func moreActionsSection(machine: MachineSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                moreActionsExpanded.toggle()
            } label: {
                HStack {
                    Text(moreActionsExpanded ? "收起排队与现场反馈" : "排队预约与现场反馈")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Image(systemName: moreActionsExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    WeShirtTheme.cardBackground(for: colorScheme),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(WeShirtTheme.cardBorder(for: colorScheme), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("machine-more-actions")

            if moreActionsExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    // Urge occupier (when abnormal or suspected uncollected)
                    if isOtherOccupant && (machine.state == .abnormal || machine.suspectedUncollected) {
                        Button("提醒登记人取衣") {
                            requireLoginThen {
                                pendingConfirmation = PendingActionConfirmation(
                                    snapshot: makeSnapshot(machine),
                                    kind: .urge,
                                    title: "确认提醒取衣",
                                    message: "\(machine.displayName)\n请先现场确认程序已结束且衣物仍在。每台机器 5 分钟最多提醒一次。",
                                    confirmButtonTitle: "确认",
                                    isDestructive: false
                                )
                            }
                        }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                        .disabled(actionBusy)
                    }

                    // 3-strike proof form
                    if showProofForm && isOtherOccupant {
                        proofFormCard(machine: machine)
                    }

                    // Fault recovery report
                    if machine.state == .faulty {
                        Text("机器显示故障，现场确认恢复后才能提交恢复报告。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("现场已恢复正常") {
                            requireLoginThen {
                                pendingConfirmation = PendingActionConfirmation(
                                    snapshot: makeSnapshot(machine),
                                    kind: .faultRecover,
                                    title: "确认上报已恢复",
                                    message: "\(machine.displayName)\n我已在现场检查，机器恢复正常。此次仅记录恢复报告，不代表机器已空闲。",
                                    confirmButtonTitle: "确认",
                                    isDestructive: false
                                )
                            }
                        }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                        .disabled(actionBusy)
                    }

                    // Dryer stuck report (30m cooldown)
                    if machine.kind == .dryer && !machine.occupantId.isEmpty && (machine.state == .occupied || machine.state == .abnormal) {
                        Button("烘干疑似跳闸 · 现场反馈") {
                            requireLoginThen {
                                pendingConfirmation = PendingActionConfirmation(
                                    snapshot: makeSnapshot(machine),
                                    kind: .dryerStuck,
                                    title: "确认烘干现场异常",
                                    message: "\(machine.displayName)\n请先检查机器，确认剩余时间长时间不变，疑似跳闸或断电。此报告会尝试通知登记人；30 分钟内不重复发送。",
                                    confirmButtonTitle: "确认",
                                    isDestructive: false
                                )
                            }
                        }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                        .disabled(actionBusy)

                        Text("页面不会因倒计时或网络延迟自动发出跳闸通知。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Divider()

                    // Queue section
                    Text("排队预约")
                        .font(.headline)

                    if let mine = myQueueEntry {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("我的排位 · 第 \(mine.position) 位")
                                .font(.subheadline.weight(.semibold))
                            Text("预计 \(formatQueueTime(mine.startAt)) 可使用")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Button("取消这台机器的预约", role: .destructive) {
                                requireLoginThen {
                                    pendingConfirmation = PendingActionConfirmation(
                                        snapshot: makeSnapshot(machine),
                                        kind: .cancelQueue(queueId: mine.id),
                                        title: "确认取消预约",
                                        message: "\(machine.displayName)\n取消后将释放你的排队位置。",
                                        confirmButtonTitle: "确认取消",
                                        isDestructive: true
                                    )
                                }
                            }
                            .buttonStyle(.bordered)
                            .frame(maxWidth: .infinity)
                            .disabled(actionBusy)
                        }
                    } else {
                        let durations: [Int] = machine.kind == .dryer
                            ? Array(stride(from: 10, through: 180, by: 10))
                            : [30, 42, 50, 70]
                        VStack(alignment: .leading, spacing: 8) {
                            Text("预计使用时长")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(durations, id: \.self) { mins in
                                        let selected = selectedQueueDuration == mins
                                        Button("\(mins) 分钟") {
                                            selectedQueueDuration = mins
                                        }
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(selected ? theme.accentSoftSurface : Color.clear, in: Capsule())
                                        .overlay(Capsule().strokeBorder(selected ? theme.accent : WeShirtTheme.cardBorder(for: colorScheme)))
                                        .foregroundStyle(selected ? theme.accent : .primary)
                                        .buttonStyle(.plain)
                                        .disabled(actionBusy)
                                    }
                                }
                            }

                            Button("等这台 · 加入排队") {
                                requireLoginThen {
                                    pendingConfirmation = PendingActionConfirmation(
                                        snapshot: makeSnapshot(machine),
                                        kind: .joinQueue(durationMin: selectedQueueDuration),
                                        title: "确认加入预约",
                                        message: "\(machine.displayName)\n预计使用 \(selectedQueueDuration) 分钟；排队按当前机器剩余时间和前方队列估算，实际以上游与现场为准。",
                                        confirmButtonTitle: "确认加入",
                                        isDestructive: false
                                    )
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .frame(maxWidth: .infinity)
                            .disabled(actionBusy || machine.state == .faulty)
                        }
                    }

                    if machineQueues.isEmpty {
                        Text("目前无人排队")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(machineQueues) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(entry.position). \(entry.mine ? "我" : (entry.nick.isEmpty ? "等待者" : entry.nick)) · \(entry.durationMin) 分钟")
                                    .font(.caption.weight(.semibold))
                                Text("预计 \(formatQueueTime(entry.startAt)) 开始 · 等待约 \(max(0, entry.waitMin)) 分钟")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    if machineQueues.contains(where: \.uncertain) {
                        Text("设备结束时间暂不明确，队列已按完整周期保守估算。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Text("结束前约 3 分钟和设备确认结束时提醒；预计时间归零不代表已经结束。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(
                    WeShirtTheme.cardBackground(for: colorScheme),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
        }
    }

    // MARK: - 3-Strike Double-Photo Proof Form (<= 140 KB JPEG each)

    private func proofFormCard(machine: MachineSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("已累计提醒 3 次 · 查看手机号需现场凭证")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(WeShirtStatusColor.attention)

            Toggle(isOn: $confirmNoEmptyBucket) {
                Text("我确认机器周围没有可放衣物的空桶")
                    .font(.footnote)
            }
            .disabled(actionBusy || compressingPhoto)

            proofPhotoRow(
                title: "衣物占用照（拍到桶内衣物）",
                selection: $occupiedPhotoItem,
                preview: occupiedPreviewImage,
                onRemove: {
                    occupiedPhotoItem = nil
                    occupiedPhotoDataURL = ""
                    occupiedPreviewImage = nil
                }
            )

            proofPhotoRow(
                title: "机器周围照（拍清周围无空桶）",
                selection: $aroundPhotoItem,
                preview: aroundPreviewImage,
                onRemove: {
                    aroundPhotoItem = nil
                    aroundPhotoDataURL = ""
                    aroundPreviewImage = nil
                }
            )

            if compressingPhoto {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在压缩现场照片（每张不超过 140 KB）…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text("提交后将记录你的账号、现场确认和两张照片，用于纠纷追溯，并尝试通知相关人员。")
                .font(.caption2)
                .foregroundStyle(.secondary)

            Button("提交凭证并查看手机号") {
                pendingConfirmation = PendingActionConfirmation(
                    snapshot: makeSnapshot(machine),
                    kind: .submitProof(
                        photoOccupied: occupiedPhotoDataURL,
                        photoAround: aroundPhotoDataURL
                    ),
                    title: "确认提交现场凭证",
                    message: "\(machine.displayName)\n已确认周围无空桶，并准备提交衣物占用和机器周围共两张照片。此次申请会留档。",
                    confirmButtonTitle: "确认提交",
                    isDestructive: false
                )
            }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity)
            .disabled(
                actionBusy
                || compressingPhoto
                || !confirmNoEmptyBucket
                || occupiedPhotoDataURL.isEmpty
                || aroundPhotoDataURL.isEmpty
            )

            Button("关闭凭证填写") {
                showProofForm = false
            }
            .font(.footnote)
            .disabled(actionBusy || compressingPhoto)
        }
        .padding(12)
        .background(WeShirtStatusColor.attention.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(WeShirtStatusColor.attention.opacity(0.28), lineWidth: 1)
        )
    }

    private func proofPhotoRow(
        title: String,
        selection: Binding<PhotosPickerItem?>,
        preview: UIImage?,
        onRemove: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                Spacer()
                PhotosPicker(selection: selection, matching: .images, photoLibrary: .shared()) {
                    Label(preview == nil ? "选择照片" : "重新选择", systemImage: "photo")
                        .font(.caption.weight(.semibold))
                }
                .disabled(actionBusy || compressingPhoto)
            }
            if let preview {
                Image(uiImage: preview)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Button("移除此照片", role: .destructive, action: onRemove)
                    .font(.caption)
                    .disabled(actionBusy || compressingPhoto)
            }
        }
    }

    // MARK: - Privacy-Protected Proof Receipt Sheet

    private func proofReceiptSheet(_ receipt: UrgeRevealReceipt) -> some View {
        NavigationStack {
            ZStack {
                VStack(alignment: .leading, spacing: 14) {
                    if receipt.phone.isEmpty {
                        Text("对方未留手机号，可以在机器留言或联系使用者中核对。")
                            .font(.body)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("对方手机号")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack {
                                Text(revealFullPhone ? receipt.phone : maskPhone(receipt.phone))
                                    .font(.title3.weight(.bold).monospacedDigit())
                                Spacer()
                                Button(revealFullPhone ? "隐藏号码" : "显示完整号码") {
                                    revealFullPhone.toggle()
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.bordered)
                            }
                        }
                    }

                    Divider()

                    Text("凭证编号：\(receipt.auditId.isEmpty ? "待查询" : receipt.auditId)")
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)

                    Text(receipt.adminNotified ? "服务端确认已发出相关通知。" : "未确认相关通知送达，申请记录已经保存。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Spacer()
                }
                .padding(20)
                .blur(radius: screenCaptured ? 18 : 0)

                if screenCaptured {
                    VStack(spacing: 10) {
                        Image(systemName: "eye.slash.fill")
                            .font(.largeTitle)
                        Text("检测到录屏或投屏，已自动隐藏手机号")
                            .font(.headline)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                    .weShirtGlassRoundedCard(cornerRadius: 18)
                }
            }
            .navigationTitle("凭证已留档")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("隐藏并关闭") {
                        revealFullPhone = false
                        revealedProof = nil
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - Fixed Bottom CTA

    private func fixedBottomCTA(machine: MachineSnapshot) -> some View {
        Button {
            requireLoginThen { showRegisterSheet = true }
        } label: {
            Text("登记我的\(machine.kind == .dryer ? "烘干" : "洗衣")")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!store.authReady || actionBusy || machine.state == .faulty)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityIdentifier("machine-sheet-register")
    }

    // MARK: - Action Execution & Frozen Snapshot Validation

    private func requireLoginThen(_ block: @escaping () -> Void) {
        if store.profile == nil {
            Task { await store.startDingTalkLogin() }
            return
        }
        block()
    }

    private func requestFavoriteToggle(machine: MachineSnapshot) {
        requireLoginThen {
            pendingConfirmation = PendingActionConfirmation(
                snapshot: makeSnapshot(machine),
                kind: .toggleFavorite,
                title: isFavorite ? "取消收藏机器？" : "收藏这台机器？",
                message: machine.displayName,
                confirmButtonTitle: "确认",
                isDestructive: false
            )
        }
    }

    private func makeSnapshot(_ machine: MachineSnapshot) -> FrozenActionTarget {
        FrozenActionTarget(
            userId: store.profile?.id,
            building: currentBuilding,
            machine: machine
        )
    }

    private func validateSnapshot(_ frozen: FrozenActionTarget) throws {
        guard store.authReady,
              let uid = frozen.userId,
              uid == store.profile?.id,
              frozen.building == currentBuilding,
              store.board?.machines.contains(where: { $0.id == frozen.machine.id && $0 == frozen.machine }) == true else {
            throw APIError.local(
                code: "machine_changed",
                message: "机器或登记人已变化，请重新核对后确认",
                status: 409
            )
        }
    }

    private func executeConfirmedAction(_ confirmation: PendingActionConfirmation) async {
        guard !actionBusy else { return }
        actionBusy = true
        actionError = nil
        actionFeedback = nil
        defer { actionBusy = false }

        do {
            try validateSnapshot(confirmation.snapshot)
            let machineId = confirmation.snapshot.machine.id
            let encodedId = machineId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? machineId

            switch confirmation.kind {
            case .toggleFavorite:
                try await store.toggleFavorite(machineId: machineId)
                actionFeedback = "常用机器已更新"

            case let .machineFeedback(type, detail):
                struct Payload: Encodable, Sendable { let type: String; let detail: String }
                struct Response: Decodable, Sendable { let ok: Bool?; let duplicate: Bool? }
                let resp: Response = try await store.apiClient.sendJSON(
                    method: .post,
                    path: "/api/machines/\(encodedId)/feedback",
                    body: Payload(type: type.rawValue, detail: detail),
                    options: RequestOptions(authMode: .bearer)
                )
                feedbackReceipt = resp.duplicate == true
                    ? "这条反馈已在处理中，无需重复提交。"
                    : "反馈已提交，等待管理员核实。"
                feedbackDetail = ""

            case .urge:
                struct Payload: Encodable, Sendable { let machineId: String }
                struct Response: Decodable, Sendable {
                    let ok: Bool?
                    let count: Int?
                    let dmSent: Bool?
                    let needProof: Bool?
                }
                let resp: Response = try await store.apiClient.sendJSON(
                    method: .post,
                    path: "/api/urge",
                    body: Payload(machineId: machineId),
                    options: RequestOptions(authMode: .bearer)
                )
                guard resp.ok == true else {
                    throw APIError.local(code: "invalid_result", message: "服务端未确认操作结果，请刷新后核对", status: 502)
                }
                let count = resp.count ?? 1
                let dmText = resp.dmSent == true
                    ? "钉钉私信已送达"
                    : "未确认钉钉私信送达，对方可能未绑定或关闭了提醒"
                actionFeedback = "取衣提醒已记录 · 累计 \(count) 次\n\(dmText)"
                if resp.needProof == true {
                    showProofForm = true
                }

            case let .submitProof(photoOccupied, photoAround):
                guard confirmNoEmptyBucket,
                      photoOccupied == occupiedPhotoDataURL,
                      photoAround == aroundPhotoDataURL else {
                    throw APIError.local(code: "proof_changed", message: "凭证内容已改变，请重新确认", status: 409)
                }
                let json = try await store.apiClient.submitUrgeReveal(
                    UrgeRevealRequest(
                        machineId: machineId,
                        confirmEmpty: true,
                        photoOccupied: photoOccupied,
                        photoAround: photoAround
                    )
                )
                guard json["ok"]?.boolValue == true else {
                    throw APIError.local(code: "invalid_result", message: "服务端未确认操作结果，请刷新后核对", status: 502)
                }
                occupiedPhotoItem = nil
                aroundPhotoItem = nil
                occupiedPhotoDataURL = ""
                aroundPhotoDataURL = ""
                occupiedPreviewImage = nil
                aroundPreviewImage = nil
                confirmNoEmptyBucket = false
                showProofForm = false
                revealFullPhone = false
                revealedProof = UrgeRevealReceipt(
                    phone: json["phone"]?.stringValue ?? "",
                    auditId: json["auditId"]?.stringValue ?? "",
                    adminNotified: json["adminNotified"]?.boolValue == true
                )

            case .faultRecover:
                let resp = try await store.apiClient.recoverMachineFault(machineId: machineId)
                guard resp.ok == true else {
                    throw APIError.local(code: "invalid_result", message: "服务端未确认操作结果，请刷新后核对", status: 502)
                }
                actionFeedback = "恢复报告已提交，请核对机器最新状态"

            case .dryerStuck:
                struct Payload: Encodable, Sendable { let machineId: String }
                struct Response: Decodable, Sendable { let ok: Bool?; let skipped: Bool?; let dmSent: Bool? }
                let resp: Response = try await store.apiClient.sendJSON(
                    method: .post,
                    path: "/api/dryer/stuck",
                    body: Payload(machineId: machineId),
                    options: RequestOptions(authMode: .bearer)
                )
                guard resp.ok == true else {
                    throw APIError.local(code: "invalid_result", message: "服务端未确认操作结果，请刷新后核对", status: 502)
                }
                if resp.skipped == true {
                    actionFeedback = "此机器最近 30 分钟内已提醒过，本次未重复发送"
                } else if resp.dmSent == true {
                    actionFeedback = "现场异常已记录，钉钉私信已送达登记人"
                } else {
                    actionFeedback = "现场异常已记录，未确认钉钉私信送达"
                }

            case let .joinQueue(durationMin):
                if hasAnyQueueEntry {
                    throw APIError.local(code: "queue_changed", message: "你已有预约，请先核对当前队列", status: 409)
                }
                struct Payload: Encodable, Sendable { let machineId: String; let dorm: String; let durationMin: Int }
                struct QueueEntryRef: Decodable, Sendable { let machineId: String? }
                struct Response: Decodable, Sendable { let entry: QueueEntryRef? }
                let resp: Response = try await store.apiClient.sendJSON(
                    method: .post,
                    path: "/api/queue",
                    body: Payload(machineId: machineId, dorm: confirmation.snapshot.building, durationMin: durationMin),
                    options: RequestOptions(authMode: .bearer)
                )
                guard resp.entry?.machineId == machineId else {
                    throw APIError.local(code: "invalid_result", message: "预约结果未确认，请刷新队列后核对", status: 502)
                }
                actionFeedback = "已加入预约，预计时间会随机器和队列状态更新"

            case let .cancelQueue(queueId):
                guard machineQueues.contains(where: { $0.mine && $0.id == queueId }) else {
                    throw APIError.local(code: "queue_changed", message: "预约已变化，请重新核对", status: 409)
                }
                struct Response: Decodable, Sendable { let ok: Bool?; let removed: Int? }
                let resp: Response = try await store.apiClient.sendJSON(
                    method: .delete,
                    path: "/api/queue",
                    queryItems: [URLQueryItem(name: "machineId", value: machineId)],
                    options: RequestOptions(authMode: .bearer)
                )
                guard resp.ok == true else {
                    throw APIError.local(code: "invalid_result", message: "服务端未确认操作结果，请刷新后核对", status: 502)
                }
                actionFeedback = (resp.removed ?? 0) > 0 ? "此机器的预约已取消" : "此机器当前已无我的预约"
            }

            await store.refreshAll(force: true)
        } catch let apiErr as APIError {
            actionError = apiErr
        } catch {
            actionError = APIError.local(code: "action_failed", message: error.localizedDescription)
        }
    }

    // MARK: - Proof Photo Compression (<= 140 KB JPEG, <= 1200 px)

    private func loadAndCompressProofPhoto(item: PhotosPickerItem, isOccupied: Bool) async {
        compressingPhoto = true
        actionError = nil
        defer { compressingPhoto = false }

        do {
            guard let rawData = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: rawData) else {
                throw APIError.local(code: "photo_read_failed", message: "无法读取所选照片，请重新选择")
            }
            guard let jpeg = compressJPEG(image: image, maxBytes: 140_000, maxDimension: 1200) else {
                throw APIError.local(code: "photo_too_large", message: "照片压缩后仍超过 140 KB 限制，请重新拍摄或裁剪")
            }
            let dataURL = "data:image/jpeg;base64," + jpeg.base64EncodedString()
            guard dataURL.count <= 220_000 else {
                throw APIError.local(code: "photo_too_large", message: "照片超出凭证大小限制")
            }
            let preview = UIImage(data: jpeg)
            if isOccupied {
                occupiedPhotoDataURL = dataURL
                occupiedPreviewImage = preview
            } else {
                aroundPhotoDataURL = dataURL
                aroundPreviewImage = preview
            }
        } catch let apiErr as APIError {
            actionError = apiErr
        } catch {
            actionError = APIError.local(code: "photo_error", message: "照片处理失败，请重新选择")
        }
    }

    private func compressJPEG(image: UIImage, maxBytes: Int, maxDimension: CGFloat) -> Data? {
        var currentMaxSide = maxDimension
        for _ in 0..<5 {
            let resized = resizeIfNeeded(image: image, maxSide: currentMaxSide)
            var quality: CGFloat = 0.82
            while quality >= 0.25 {
                if let data = resized.jpegData(compressionQuality: quality), data.count <= maxBytes {
                    return data
                }
                quality -= 0.12
            }
            currentMaxSide *= 0.78
        }
        return nil
    }

    private func resizeIfNeeded(image: UIImage, maxSide: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxSide, longest > 0 else { return image }
        let ratio = maxSide / longest
        let target = CGSize(width: max(1, (size.width * ratio).rounded()), height: max(1, (size.height * ratio).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    // MARK: - Helpers

    private func isAnyScreenCaptured() -> Bool {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.screen.isCaptured }
            .contains(true)
    }

    private func formatQueueTime(_ date: Date?) -> String {
        guard let date else { return "待确认" }
        return Self.queueTimeFormatter.string(from: date)
    }

    private func maskPhone(_ phone: String) -> String {
        let trimmed = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 7 else { return trimmed }
        let prefix = trimmed.prefix(3)
        let suffix = trimmed.suffix(4)
        return "\(prefix)****\(suffix)"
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
}

private struct FrozenActionTarget: Equatable {
    let userId: String?
    let building: String
    let machine: MachineSnapshot
}

private struct PendingActionConfirmation: Identifiable {
    enum Kind {
        case toggleFavorite
        case machineFeedback(type: MachineFeedbackType, detail: String)
        case urge
        case submitProof(photoOccupied: String, photoAround: String)
        case faultRecover
        case dryerStuck
        case joinQueue(durationMin: Int)
        case cancelQueue(queueId: String)
    }

    let id = UUID()
    let snapshot: FrozenActionTarget
    let kind: Kind
    let title: String
    let message: String
    let confirmButtonTitle: String
    let isDestructive: Bool
}

private struct UrgeRevealReceipt: Identifiable {
    let id = UUID()
    let phone: String
    let auditId: String
    let adminNotified: Bool
}

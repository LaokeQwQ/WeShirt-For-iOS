import PhotosUI
import SwiftUI
import UIKit
import WeShirtCore

struct AssistantTabView: View {
    let store: AppStore

    @State private var vm = AssistantViewModel()
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showCameraSheet = false
    @State private var showClearHistoryConfirm = false
    @State private var greetingAppeared = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.weShirtTheme) private var theme

    private var userGreetingName: String {
        let nick = store.profile?.nick.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return nick.isEmpty ? "同学" : nick
    }

    var body: some View {
        NavigationStack {
            Group {
                if !store.isLoggedIn {
                    loggedOutView
                } else {
                    chatWorkspace
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 8) {
                        AssistantRobotAvatar(size: 30)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("洗衣助手")
                                .font(.headline)
                            if let building = vm.status?.buildingName, !building.isEmpty {
                                Text(building)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if store.isLoggedIn {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            Task { await vm.loadHistory(using: store) }
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                        }
                        .disabled(vm.isLoadingHistory || vm.isStreaming)
                        .accessibilityLabel("加载历史记录")

                        Button {
                            vm.startNewConversation()
                        } label: {
                            Image(systemName: "square.and.pencil")
                        }
                        .disabled(vm.isStreaming)
                        .accessibilityLabel("新建对话")

                        Menu {
                            Button {
                                Task { await vm.loadStatus(using: store) }
                            } label: {
                                Label("刷新助手状态", systemImage: "arrow.clockwise")
                            }
                            Button(role: .destructive) {
                                showClearHistoryConfirm = true
                            } label: {
                                Label("清空历史记录", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityLabel("更多操作")
                    }
                }
            }
            .task(id: store.isLoggedIn) {
                if store.isLoggedIn {
                    await vm.loadStatus(using: store)
                }
            }
            .onDisappear {
                vm.cancelVoiceRecording()
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task { await handleSelectedPhoto(newItem) }
            }
            .sheet(isPresented: $showCameraSheet) {
                CameraCaptureView(
                    kind: .photo,
                    onPhoto: { image in
                        handleCapturedImage(image)
                    }
                )
                .ignoresSafeArea()
            }
            .alert("清空 AI 助手历史记录？", isPresented: $showClearHistoryConfirm) {
                Button("取消", role: .cancel) {}
                Button("确认清空", role: .destructive) {
                    Task { await vm.clearHistory(using: store) }
                }
            } message: {
                Text("清空后将删除服务端保留的 14 天内对话记录，个人偏好记忆不受影响。")
            }
        }
    }

    // MARK: - Logged Out State

    private var loggedOutView: some View {
        VStack(spacing: 18) {
            AssistantRobotAvatar(size: 72)
            VStack(spacing: 6) {
                Text("登录后即可使用 AI 洗衣助手")
                    .font(.title3.weight(.semibold))
                Text("可实时查询本楼空闲机位、核对自己的洗衣进度，并支持拍照分析与实时语音提问。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            Button {
                Task { await store.startDingTalkLogin() }
            } label: {
                HStack(spacing: 8) {
                    if store.isLoggingIn {
                        ProgressView().tint(.white).controlSize(.small)
                    }
                    Text(store.isLoggingIn ? "正在前往钉钉登录……" : "使用钉钉登录")
                        .font(.headline)
                }
                .frame(maxWidth: 260)
                .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.isLoggingIn)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WeShirtTheme.surfaceBackground(for: colorScheme))
    }

    // MARK: - Chat Workspace

    private var chatWorkspace: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        if let suspension = vm.suspensionNotice {
                            redWarningBox(title: "助手已暂停服务", message: suspension)
                        } else if let refusal = vm.refusalNotice {
                            redWarningBox(title: "未通过内容安全审核", message: refusal)
                        }

                        if let error = vm.error {
                            WeShirtErrorBanner(
                                message: error.message,
                                statusCode: error.status,
                                eventId: error.eventId,
                                retryAction: { Task { await vm.loadStatus(using: store) } }
                            )
                        }

                        if let localMediaError = vm.localMediaError {
                            inlineNoticeBanner(
                                icon: "exclamationmark.circle.fill",
                                tint: WeShirtStatusColor.fault,
                                text: localMediaError
                            ) {
                                vm.localMediaError = nil
                            }
                        }

                        if let voiceNotice = vm.voiceNotice {
                            inlineNoticeBanner(
                                icon: "waveform.circle.fill",
                                tint: theme.accent,
                                text: voiceNotice
                            ) {
                                vm.voiceNotice = nil
                            }
                        }

                        if let contextNotice = vm.contextNotice {
                            Text(contextNotice)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.secondary.opacity(0.08), in: Capsule())
                        }

                        if vm.messages.isEmpty {
                            welcomeGreeting
                        } else {
                            ForEach(vm.messages) { msg in
                                messageBubble(msg)
                                    .id(msg.id)
                            }
                        }

                        Color.clear
                            .frame(height: 8)
                            .id("assistant-bottom-anchor")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 16)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: vm.messages.last?.content) { _, _ in
                    guard vm.isStreaming else { return }
                    proxy.scrollTo("assistant-bottom-anchor", anchor: .bottom)
                }
                .onChange(of: vm.messages.count) { _, _ in
                    if reduceMotion {
                        proxy.scrollTo("assistant-bottom-anchor", anchor: .bottom)
                    } else {
                        withAnimation(.easeOut(duration: 0.22)) {
                            proxy.scrollTo("assistant-bottom-anchor", anchor: .bottom)
                        }
                    }
                }
            }

            if vm.isRecordingVoice || vm.isFinalizingVoice {
                streamingVoiceHUD
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }

            composerBar
        }
        .background(WeShirtTheme.surfaceBackground(for: colorScheme))
    }

    // MARK: - Welcome Greeting

    private var welcomeGreeting: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                AssistantRobotAvatar(size: 52)
                    .padding(.bottom, 4)

                Text("你好，\(userGreetingName)")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [theme.accent, theme.accent.opacity(0.68)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )

                Text("今天想了解洗衣房的什么情况？")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .opacity(greetingAppeared ? 1 : 0)
            .offset(y: greetingAppeared ? 0 : (reduceMotion ? 0 : 12))
            .onAppear {
                if reduceMotion {
                    greetingAppeared = true
                } else {
                    withAnimation(.easeOut(duration: 0.45)) {
                        greetingAppeared = true
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("快速提问")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                quickPromptButton("现在本楼有空闲的洗衣机或烘干机吗？")
                quickPromptButton("帮我看看我当前登记的洗衣进度")
                quickPromptButton("羽绒服和冲锋衣用宿舍洗衣机要注意什么？")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 24)
    }

    private func quickPromptButton(_ prompt: String) -> some View {
        Button {
            vm.inputText = prompt
            vm.sendCurrentMessage(using: store)
        } label: {
            HStack(spacing: 10) {
                Text(prompt)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.accent)
            }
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
        .disabled(vm.isSuspended || vm.isStreaming || vm.isRecordingVoice)
    }

    // MARK: - Message Bubbles (No copy button on AI replies by design)

    private func messageBubble(_ message: AssistantDisplayMessage) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if message.isUser {
                Spacer(minLength: 44)
                Text(message.content)
                    .font(.body)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                AssistantRobotAvatar(size: 28)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 6) {
                    if message.content.isEmpty && message.isStreaming {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在思考并核对洗衣房数据……")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        AssistantMarkdownView(markdown: message.content)
                    }
                }
                .padding(14)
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
        }
    }

    // MARK: - Real-Time Streaming Voice HUD

    private var streamingVoiceHUD: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                voiceLevelBars

                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.isFinalizingVoice ? "正在收尾转写……" : "正在聆听 · 豆包实时语音")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(formatVoiceElapsed(vm.voiceElapsedSeconds))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                Button {
                    Task { await vm.stopVoiceRecording() }
                } label: {
                    Label("停止", systemImage: "stop.fill")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(WeShirtStatusColor.fault)
                .disabled(vm.isFinalizingVoice)
            }

            Text(vm.voiceLivePreview.isEmpty ? "请开始说话（开始后静默 3 秒自动停止，未说话 15 秒自动停止）" : vm.voiceLivePreview)
                .font(.footnote)
                .foregroundStyle(vm.voiceLivePreview.isEmpty ? .secondary : .primary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(
            WeShirtTheme.cardBackground(for: colorScheme),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(theme.accent.opacity(0.45), lineWidth: 1.2)
        )
    }

    private var voiceLevelBars: some View {
        let level = CGFloat(vm.voiceAudioLevel)
        let weights: [CGFloat] = [0.45, 0.80, 1.0, 0.75, 0.50]
        return HStack(spacing: 3) {
            ForEach(0..<weights.count, id: \.self) { index in
                let barHeight = max(6, min(24, 6 + level * 18 * weights[index]))
                Capsule()
                    .fill(theme.accent)
                    .frame(width: 3.5, height: barHeight)
            }
        }
        .frame(height: 24)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: vm.voiceAudioLevel)
    }

    // MARK: - Warning / Notice Boxes

    private func redWarningBox(title: String, message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "hand.raised.fill")
                .foregroundStyle(WeShirtStatusColor.fault)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WeShirtStatusColor.fault)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            WeShirtStatusColor.fault.opacity(0.10),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(WeShirtStatusColor.fault.opacity(0.35), lineWidth: 1)
        )
    }

    private func inlineNoticeBanner(icon: String, tint: Color, text: String, onDismiss: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: - Pill Composer Bar

    private var composerBar: some View {
        VStack(spacing: 8) {
            if let photo = vm.pendingPhoto, let uiImage = UIImage(data: photo.jpegData) {
                HStack(spacing: 10) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已附加照片")
                            .font(.caption.weight(.semibold))
                        Text("\(photo.pixelWidth) × \(photo.pixelHeight)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        vm.pendingPhoto = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("移除照片")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    WeShirtTheme.cardBackground(for: colorScheme),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }

            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Label("从相册选择照片", systemImage: "photo")
                    }
                    if CameraCaptureView.isCameraAvailable {
                        Button {
                            showCameraSheet = true
                        } label: {
                            Label("现场拍照识别", systemImage: "camera")
                        }
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(theme.accent)
                }
                .disabled(vm.isStreaming || vm.isSuspended || vm.isRecordingVoice || vm.status?.imageInputReady == false)
                .accessibilityLabel("添加照片")

                TextField(
                    vm.isSuspended ? "助手当前暂停使用" : "问问洗衣房状态或洗衣建议……",
                    text: $vm.inputText,
                    axis: .vertical
                )
                .font(.body)
                .lineLimit(1...5)
                .disabled(vm.isSuspended || vm.isRecordingVoice)
                .onChange(of: vm.inputText) { _, newValue in
                    if newValue.count > AssistantViewModel.maxInputCharacters {
                        vm.inputText = String(newValue.prefix(AssistantViewModel.maxInputCharacters))
                    }
                }

                if vm.status?.deepThinkingAvailable == true {
                    Button {
                        vm.deepThinkEnabled.toggle()
                    } label: {
                        Image(systemName: vm.deepThinkEnabled ? "brain.head.profile.fill" : "brain.head.profile")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(vm.deepThinkEnabled ? .white : theme.accent)
                            .frame(width: 32, height: 32)
                            .background(
                                vm.deepThinkEnabled ? theme.accent : theme.accentSoftSurface,
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isStreaming || vm.isSuspended || vm.isRecordingVoice)
                    .accessibilityLabel(vm.deepThinkEnabled ? "已开启深度思考" : "开启深度思考")
                }

                Button {
                    Task { await vm.toggleVoiceRecording(using: store) }
                } label: {
                    Group {
                        if vm.isFinalizingVoice {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: vm.isRecordingVoice ? "stop.circle.fill" : "mic.fill")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(vm.isRecordingVoice ? WeShirtStatusColor.fault : theme.accent)
                        }
                    }
                    .frame(width: 32, height: 32)
                    .background(
                        (vm.isRecordingVoice ? WeShirtStatusColor.fault.opacity(0.14) : theme.accentSoftSurface),
                        in: Circle()
                    )
                }
                .buttonStyle(.plain)
                .disabled(vm.isStreaming || vm.isSuspended || vm.isFinalizingVoice)
                .accessibilityLabel(vm.isRecordingVoice ? "停止实时语音" : "开始实时语音")

                if vm.isStreaming {
                    Button {
                        vm.stopGeneration()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(WeShirtStatusColor.fault, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("停止生成")
                } else {
                    Button {
                        vm.sendCurrentMessage(using: store)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(vm.canSend ? theme.accent : Color.secondary.opacity(0.35), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!vm.canSend)
                    .accessibilityLabel("发送问题")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .weShirtGlassRoundedCard(cornerRadius: 24, interactive: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(WeShirtTheme.surfaceBackground(for: colorScheme))
    }

    // MARK: - Helpers

    private func handleSelectedPhoto(_ item: PhotosPickerItem) async {
        selectedPhotoItem = nil
        vm.localMediaError = nil
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                vm.localMediaError = "未能读取所选照片，请重试。"
                return
            }
            vm.pendingPhoto = try AssistantPhotoProcessor.preparePhoto(from: data)
        } catch {
            vm.localMediaError = error.localizedDescription
        }
    }

    private func handleCapturedImage(_ image: UIImage) {
        vm.localMediaError = nil
        do {
            vm.pendingPhoto = try AssistantPhotoProcessor.preparePhoto(from: image)
        } catch {
            vm.localMediaError = error.localizedDescription
        }
    }

    private func formatVoiceElapsed(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}

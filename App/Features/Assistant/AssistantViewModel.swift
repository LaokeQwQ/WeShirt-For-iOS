import Foundation
import Observation
import WeShirtCore

struct AssistantDisplayMessage: Identifiable, Equatable, Sendable {
    let id: String
    let role: String
    var content: String
    var isStreaming: Bool = false

    var isUser: Bool { role == "user" }
}

/// Exact backend schema accepted by `POST /api/assistant/chat/stream` (`server/assistant.js:388`).
private struct AssistantStreamPayload: Encodable, Sendable {
    let input: String
    let conversationId: String
    let photoData: String?
    let deepThink: Bool?
}

@Observable
@MainActor
final class AssistantViewModel {
    static let maxInputCharacters = 1000
    static let throttleIntervalNanoseconds: UInt64 = 50_000_000

    var status: AssistantStatus?
    var messages: [AssistantDisplayMessage] = []
    var inputText: String = ""
    var conversationId: String = UUID().uuidString.lowercased()
    var deepThinkEnabled: Bool = false
    var pendingPhoto: PreparedAssistantPhoto?

    var isLoadingStatus = false
    var isLoadingHistory = false
    var isStreaming = false
    var isRecordingVoice = false
    var isFinalizingVoice = false
    var voiceElapsedSeconds: Int = 0
    var voiceAudioLevel: Float = 0
    var voiceLivePreview: String = ""
    var voiceNotice: String?

    var error: APIError?
    var refusalNotice: String?
    var suspensionNotice: String?
    var contextNotice: String?
    var localMediaError: String?

    private var streamTask: Task<Void, Never>?
    private var streamingBuffer: String = ""
    private var throttleFlushTask: Task<Void, Never>?
    private let speechClient = VolcengineStreamingSpeechClient()
    private var voiceBasePrefix: String = ""

    var isSuspended: Bool {
        if let until = status?.blockedUntil, until > Date() {
            return true
        }
        return suspensionNotice != nil
    }

    var canSend: Bool {
        guard !isStreaming, !isSuspended, !isRecordingVoice, !isFinalizingVoice else { return false }
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty || pendingPhoto != nil
    }

    func loadStatus(using store: AppStore) async {
        guard store.isLoggedIn else { return }
        isLoadingStatus = true
        defer { isLoadingStatus = false }

        do {
            let loaded = try await store.apiClient.fetchAssistantStatus()
            status = loaded
            if !loaded.deepThinkingAvailable {
                deepThinkEnabled = false
            }
            if let until = loaded.blockedUntil, until > Date() {
                suspensionNotice = formatSuspensionMessage(until: until)
            } else {
                suspensionNotice = nil
            }
            error = nil
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "assistant_status_failed", message: "获取助手状态失败，请稍后重试")
        }
    }

    func loadHistory(using store: AppStore) async {
        guard store.isLoggedIn else { return }
        isLoadingHistory = true
        defer { isLoadingHistory = false }

        do {
            let history = try await store.apiClient.fetchAssistantHistory()
            messages = history.enumerated().map { idx, msg in
                AssistantDisplayMessage(
                    id: "hist-\(idx)-\(msg.role)",
                    role: msg.role,
                    content: msg.content,
                    isStreaming: false
                )
            }
            error = nil
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "assistant_history_failed", message: "获取历史记录失败，请稍后重试")
        }
    }

    func clearHistory(using store: AppStore) async {
        stopGeneration()
        cancelVoiceRecording()
        do {
            try await store.apiClient.clearAssistantHistory()
            messages.removeAll()
            conversationId = UUID().uuidString.lowercased()
            refusalNotice = nil
            contextNotice = nil
            error = nil
        } catch let apiError as APIError {
            error = apiError
        } catch {
            self.error = APIError.local(code: "assistant_clear_failed", message: "清空历史记录失败，请稍后重试")
        }
    }

    func startNewConversation() {
        stopGeneration()
        cancelVoiceRecording()
        messages.removeAll()
        conversationId = UUID().uuidString.lowercased()
        refusalNotice = nil
        contextNotice = nil
        error = nil
        localMediaError = nil
        voiceNotice = nil
        pendingPhoto = nil
    }

    func stopGeneration() {
        streamTask?.cancel()
        streamTask = nil
        throttleFlushTask?.cancel()
        throttleFlushTask = nil
        if isStreaming {
            flushBufferImmediately()
            if let idx = messages.indices.last, !messages[idx].isUser {
                messages[idx].isStreaming = false
                if messages[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    messages.remove(at: idx)
                }
            }
            isStreaming = false
        }
    }

    func sendCurrentMessage(using store: AppStore) {
        guard canSend else { return }
        let trimmed = String(inputText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxInputCharacters))
        let photo = pendingPhoto
        let displayPrompt = trimmed.isEmpty ? "已发送一张照片，请帮我识别分析" : trimmed
        let useDeepThink = (status?.deepThinkingAvailable == true) && deepThinkEnabled

        inputText = ""
        pendingPhoto = nil
        error = nil
        refusalNotice = nil
        localMediaError = nil
        voiceNotice = nil
        contextNotice = nil

        let userMsg = AssistantDisplayMessage(
            id: "u-\(UUID().uuidString.lowercased())",
            role: "user",
            content: displayPrompt,
            isStreaming: false
        )
        let assistantId = "a-\(UUID().uuidString.lowercased())"
        let assistantPlaceholder = AssistantDisplayMessage(
            id: assistantId,
            role: "assistant",
            content: "",
            isStreaming: true
        )
        messages.append(userMsg)
        messages.append(assistantPlaceholder)

        streamingBuffer = ""
        isStreaming = true

        let payload = AssistantStreamPayload(
            input: trimmed,
            conversationId: conversationId,
            photoData: photo?.dataUrl,
            deepThink: useDeepThink ? true : nil
        )

        streamTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.throttleFlushTask?.cancel()
                self.throttleFlushTask = nil
                self.isStreaming = false
                self.streamTask = nil
            }

            let stream = store.apiClient.streamAssistantRaw(
                path: "/api/assistant/chat/stream",
                queryItems: [],
                body: payload,
                decoder: AssistantSSEDecoder()
            )

            do {
                for try await event in stream {
                    if Task.isCancelled { break }
                    switch event {
                    case let .delta(text):
                        self.streamingBuffer += text
                        self.scheduleThrottledFlush(targetId: assistantId)

                    case .reset:
                        self.throttleFlushTask?.cancel()
                        self.throttleFlushTask = nil
                        self.streamingBuffer = ""
                        self.updateAssistantMessage(id: assistantId, content: "", streaming: true)

                    case let .done(result):
                        self.throttleFlushTask?.cancel()
                        self.throttleFlushTask = nil
                        self.streamingBuffer = result.reply
                        self.updateAssistantMessage(id: assistantId, content: result.reply, streaming: false)
                        if let ctx = result.context, ctx.compressed {
                            self.contextNotice = "较早对话已自动压缩以保持上下文流畅。"
                        }
                    }
                }

                // Finalize cleanly if stream closed without explicit `.done`
                if let idx = self.messages.firstIndex(where: { $0.id == assistantId }), self.messages[idx].isStreaming {
                    self.flushBufferImmediately()
                    self.messages[idx].isStreaming = false
                    if self.messages[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.messages.remove(at: idx)
                    }
                }
            } catch is CancellationError {
                self.flushBufferImmediately()
                if let idx = self.messages.firstIndex(where: { $0.id == assistantId }) {
                    self.messages[idx].isStreaming = false
                    if self.messages[idx].content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.messages.remove(at: idx)
                    }
                }
            } catch let apiError as APIError {
                self.handleStreamFailure(apiError, targetId: assistantId)
            } catch {
                self.handleStreamFailure(
                    APIError.local(code: "stream_failed", message: "流式连接已断开，请重试"),
                    targetId: assistantId
                )
            }
        }
    }

    // MARK: - Volcengine Real-Time Streaming Voice Input

    func toggleVoiceRecording(using store: AppStore) async {
        if isRecordingVoice {
            await stopVoiceRecording()
            return
        }
        guard !isFinalizingVoice, !isStreaming, !isSuspended else { return }

        localMediaError = nil
        voiceNotice = nil
        error = nil
        voiceLivePreview = ""
        voiceElapsedSeconds = 0
        voiceAudioLevel = 0
        voiceBasePrefix = inputText.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            try await speechClient.start(
                apiClient: store.apiClient,
                callbacks: VolcengineStreamingSpeechClient.Callbacks(
                    onPartialText: { [weak self] text, _ in
                        guard let self else { return }
                        self.voiceLivePreview = text
                        self.applyLiveTranscriptToInput(text)
                    },
                    onAudioLevel: { [weak self] level in
                        self?.voiceAudioLevel = level
                    },
                    onElapsedSeconds: { [weak self] seconds in
                        self?.voiceElapsedSeconds = seconds
                    },
                    onStopped: { [weak self] finalText, reason in
                        guard let self else { return }
                        self.isRecordingVoice = false
                        self.isFinalizingVoice = false
                        self.voiceAudioLevel = 0
                        if !finalText.isEmpty {
                            self.voiceLivePreview = finalText
                            self.applyLiveTranscriptToInput(finalText)
                        }
                        if let reason {
                            self.voiceNotice = reason.noticeMessage
                        } else if finalText.isEmpty {
                            self.voiceNotice = "未识别到语音内容，请重试"
                        }
                    },
                    onError: { [weak self] message in
                        guard let self else { return }
                        self.isRecordingVoice = false
                        self.isFinalizingVoice = false
                        self.voiceAudioLevel = 0
                        self.localMediaError = message
                    }
                )
            )
            isRecordingVoice = true
        } catch {
            isRecordingVoice = false
            isFinalizingVoice = false
            localMediaError = error.localizedDescription
        }
    }

    func stopVoiceRecording() async {
        guard isRecordingVoice, !isFinalizingVoice else { return }
        isFinalizingVoice = true
        await speechClient.stopManually()
    }

    func cancelVoiceRecording() {
        speechClient.cancel()
        isRecordingVoice = false
        isFinalizingVoice = false
        voiceAudioLevel = 0
        voiceElapsedSeconds = 0
        voiceLivePreview = ""
    }

    private func applyLiveTranscriptToInput(_ transcript: String) {
        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let combined: String
        if voiceBasePrefix.isEmpty {
            combined = trimmed
        } else {
            combined = "\(voiceBasePrefix) \(trimmed)"
        }
        inputText = String(combined.prefix(Self.maxInputCharacters))
    }

    // MARK: - Helpers

    private func scheduleThrottledFlush(targetId: String) {
        guard throttleFlushTask == nil else { return }
        throttleFlushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.throttleIntervalNanoseconds)
            guard let self else { return }
            self.throttleFlushTask = nil
            self.updateAssistantMessage(id: targetId, content: self.streamingBuffer, streaming: true)
        }
    }

    private func flushBufferImmediately() {
        if let idx = messages.indices.last, !messages[idx].isUser, !streamingBuffer.isEmpty {
            messages[idx].content = streamingBuffer
        }
    }

    private func updateAssistantMessage(id: String, content: String, streaming: Bool) {
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[idx].content = content
        messages[idx].isStreaming = streaming
    }

    private func handleStreamFailure(_ apiError: APIError, targetId: String) {
        throttleFlushTask?.cancel()
        throttleFlushTask = nil
        streamingBuffer = ""
        messages.removeAll { $0.id == targetId }

        if apiError.code == "assistant_suspended" || (apiError.status == 403 && apiError.blockedUntil != nil) {
            if let until = apiError.blockedUntil {
                suspensionNotice = formatSuspensionMessage(until: until)
            } else {
                suspensionNotice = apiError.message
            }
            refusalNotice = nil
            error = nil
        } else if apiError.code == "assistant_refusal" || apiError.status == 422 {
            refusalNotice = apiError.message
            error = nil
        } else {
            error = apiError
        }
    }

    private func formatSuspensionMessage(until: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM月dd日 HH:mm"
        return "因连续 3 次触发内容安全限制，洗衣助手已暂停服务至 \(formatter.string(from: until))。"
    }
}

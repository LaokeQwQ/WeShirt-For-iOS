@preconcurrency import AVFoundation
import Foundation
import os
import WeShirtCore

enum SpeechAutoStopReason: String, Equatable, Sendable {
    case initialNoSpeech
    case midSpeechSilence
    case maxDuration

    var noticeMessage: String {
        switch self {
        case .initialNoSpeech:
            return "15 秒未检测到语音，已自动停止"
        case .midSpeechSilence:
            return "已静默 3 秒，自动停止"
        case .maxDuration:
            return "已达到 60 秒单次语音上限，已自动停止"
        }
    }
}

/// Pure, deterministic voice activity & auto-stop state machine:
/// - 15.0 s initial no-speech timeout if the user never speaks;
/// - 3.0 s continuous silence timeout once speech begins (PCM RMS energy OR non-empty transcript);
/// - 60.0 s maximum continuous recording safety cap.
struct SpeechAutoStopController: Equatable, Sendable {
    let initialNoSpeechTimeout: TimeInterval
    let midSpeechSilenceTimeout: TimeInterval
    let maxContinuousDuration: TimeInterval
    let voiceEnergyThreshold: Float

    private(set) var startedAt: TimeInterval?
    private(set) var hasDetectedSpeech: Bool = false
    private(set) var lastSpeechActivityAt: TimeInterval?
    private(set) var lastTranscript: String = ""

    init(
        initialNoSpeechTimeout: TimeInterval = 15.0,
        midSpeechSilenceTimeout: TimeInterval = 3.0,
        maxContinuousDuration: TimeInterval = 60.0,
        voiceEnergyThreshold: Float = 0.015
    ) {
        self.initialNoSpeechTimeout = initialNoSpeechTimeout
        self.midSpeechSilenceTimeout = midSpeechSilenceTimeout
        self.maxContinuousDuration = maxContinuousDuration
        self.voiceEnergyThreshold = voiceEnergyThreshold
    }

    mutating func start(at now: TimeInterval) {
        startedAt = now
        hasDetectedSpeech = false
        lastSpeechActivityAt = nil
        lastTranscript = ""
    }

    mutating func reset() {
        startedAt = nil
        hasDetectedSpeech = false
        lastSpeechActivityAt = nil
        lastTranscript = ""
    }

    mutating func ingestAudioFrame(rms: Float, at now: TimeInterval) -> SpeechAutoStopReason? {
        if startedAt == nil {
            startedAt = now
        }
        if let startedAt, now - startedAt >= maxContinuousDuration {
            return .maxDuration
        }
        if rms >= voiceEnergyThreshold {
            hasDetectedSpeech = true
            lastSpeechActivityAt = now
            return nil
        }
        return evaluateTimeout(at: now)
    }

    mutating func ingestTranscript(_ text: String, at now: TimeInterval) -> SpeechAutoStopReason? {
        if startedAt == nil {
            startedAt = now
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            if !hasDetectedSpeech || trimmed != lastTranscript {
                hasDetectedSpeech = true
                lastSpeechActivityAt = now
                lastTranscript = trimmed
            }
        }
        return evaluateTimeout(at: now)
    }

    func evaluateTimeout(at now: TimeInterval) -> SpeechAutoStopReason? {
        guard let startedAt else { return nil }
        if now - startedAt >= maxContinuousDuration {
            return .maxDuration
        }
        if hasDetectedSpeech {
            let reference = lastSpeechActivityAt ?? startedAt
            if now - reference >= midSpeechSilenceTimeout {
                return .midSpeechSilence
            }
            return nil
        }
        if now - startedAt >= initialNoSpeechTimeout {
            return .initialNoSpeech
        }
        return nil
    }

    /// Computes normalized RMS energy in `[0, 1]` from little-endian 16-bit signed PCM bytes.
    static func computePCM16RMS(_ pcmData: Data) -> Float {
        let sampleCount = pcmData.count / 2
        guard sampleCount > 0 else { return 0 }
        var sumSquares: Double = 0
        pcmData.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            let bytes = base.assumingMemoryBound(to: UInt8.self)
            for idx in 0..<sampleCount {
                let lo = UInt16(bytes[idx * 2])
                let hi = UInt16(bytes[idx * 2 + 1])
                let sample = Int16(bitPattern: lo | (hi << 8))
                let normalized = Double(sample) / 32768.0
                sumSquares += normalized * normalized
            }
        }
        let rms = sqrt(sumSquares / Double(sampleCount))
        return Float(min(1.0, max(0.0, rms)))
    }
}

private struct SpeechRelayServerMessage: Decodable, Sendable {
    let type: String
    let text: String?
    let definite: Bool?
    let message: String?
    let code: String?
}

/// Real-time Volcengine Doubao streaming ASR client proxied via WeShirt VPS (`/api/assistant/speech/stream`).
/// Captures 16 kHz / 16-bit / mono PCM in 100 ms (3,200-byte) chunks and streams raw binary WebSocket frames.
@MainActor
final class VolcengineStreamingSpeechClient {
    static let sampleRate: Double = 16_000
    static let channels: AVAudioChannelCount = 1
    static let chunkDurationSeconds: Double = 0.1
    static let chunkByteCount: Int = 3_200 // 16000 * 0.1 s * 2 bytes/sample
    static let finalFlushGraceNanoseconds: UInt64 = 1_800_000_000

    struct Callbacks {
        var onPartialText: @MainActor (String, Bool) -> Void
        var onAudioLevel: @MainActor (Float) -> Void
        var onElapsedSeconds: @MainActor (Int) -> Void
        var onStopped: @MainActor (String, SpeechAutoStopReason?) -> Void
        var onError: @MainActor (String) -> Void
    }

    private let pcmBufferLock = OSAllocatedUnfairLock<Data>(initialState: Data())
    private var audioEngine: AVAudioEngine?
    private var isAudioRunning = false
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var sendTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    private var chunkContinuation: AsyncStream<Data>.Continuation?

    private var autoStop = SpeechAutoStopController()
    private var callbacks: Callbacks?
    private var latestText = ""
    private var isActive = false
    private var isStopping = false
    private var receivedDoneOrClosed = false

    func start(apiClient: APIClient, callbacks: Callbacks) async throws {
        cancel()

        let granted = await requestMicrophonePermission()
        guard granted else {
            throw AssistantMediaError.microphoneDenied
        }

        guard let coordinator = apiClient.tokenCoordinator else {
            throw AssistantMediaError.speechStreamUnavailable("请先登录后再使用语音输入")
        }
        let accessToken: String
        do {
            accessToken = try await coordinator.validAccessToken()
        } catch {
            throw AssistantMediaError.speechStreamUnavailable("登录态已过期，请重新登录后使用语音输入")
        }

        let wsURL = try Self.makeWebSocketURL(from: apiClient.endpoint)
        var request = URLRequest(url: wsURL)
        request.timeoutInterval = 15
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("ios", forHTTPHeaderField: "X-WeShirt-Client")
        request.setValue(apiClient.userAgent, forHTTPHeaderField: "User-Agent")

        let ws = apiClient.session.webSocketTask(with: request)
        ws.maximumMessageSize = 256 * 1024
        ws.resume()

        self.callbacks = callbacks
        self.latestText = ""
        self.isActive = true
        self.isStopping = false
        self.receivedDoneOrClosed = false
        self.webSocketTask = ws

        let now = ProcessInfo.processInfo.systemUptime
        self.autoStop.start(at: now)

        let stream = AsyncStream<Data> { continuation in
            self.chunkContinuation = continuation
        }

        do {
            try startAudioCapture()
        } catch {
            cancel()
            throw error
        }

        startReceiveLoop(ws: ws)
        startSendLoop(ws: ws, chunkStream: stream)
        startWatchdog(startedAt: now)
    }

    func stopManually() async {
        await finishSession(reason: nil)
    }

    func cancel() {
        isActive = false
        isStopping = false
        stopAudioCapture()
        chunkContinuation?.finish()
        chunkContinuation = nil
        sendTask?.cancel()
        sendTask = nil
        watchdogTask?.cancel()
        watchdogTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        receivedDoneOrClosed = true
        autoStop.reset()
        callbacks = nil
        latestText = ""
    }

    // MARK: - URL Construction

    static func makeWebSocketURL(from endpoint: ServiceEndpoint) throws -> URL {
        let httpURL = endpoint.url(path: "/api/assistant/speech/stream")
        guard var components = URLComponents(url: httpURL, resolvingAgainstBaseURL: false) else {
            throw AssistantMediaError.speechStreamUnavailable("语音服务地址无效")
        }
        switch components.scheme?.lowercased() {
        case "https":
            components.scheme = "wss"
        case "http":
            components.scheme = "ws"
        default:
            throw AssistantMediaError.speechStreamUnavailable("语音服务协议不受支持")
        }
        guard let wsURL = components.url else {
            throw AssistantMediaError.speechStreamUnavailable("无法构造语音流地址")
        }
        return wsURL
    }

    // MARK: - Audio Capture (16 kHz / 16-bit / mono PCM in 100 ms / 3,200 B chunks)

    private func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    private func startAudioCapture() throws {
        stopAudioCapture()
        pcmBufferLock.withLock { $0.removeAll(keepingCapacity: true) }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            throw AssistantMediaError.audioEngineFailed(error.localizedDescription)
        }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AssistantMediaError.audioEngineFailed("未检测到可用麦克风输入流")
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: Self.sampleRate,
            channels: Self.channels,
            interleaved: true
        ), let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw AssistantMediaError.audioEngineFailed("无法初始化 16 kHz 单声道转换器")
        }

        let lock = pcmBufferLock
        let chunkBytes = Self.chunkByteCount
        let continuation = chunkContinuation

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { buffer, _ in
            let ratio = Self.sampleRate / max(1.0, inputFormat.sampleRate)
            let capacity = AVAudioFrameCount(max(64, ceil(Double(buffer.frameLength) * ratio) + 32))
            guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
                return
            }

            final class SourceBox: @unchecked Sendable {
                var provided = false
                let buffer: AVAudioPCMBuffer
                init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
            }
            let box = SourceBox(buffer)
            var convError: NSError?
            converter.convert(to: converted, error: &convError) { _, outStatus in
                if box.provided {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                box.provided = true
                outStatus.pointee = .haveData
                return box.buffer
            }

            guard convError == nil,
                  let channelData = converted.int16ChannelData else { return }
            let frameCount = Int(converted.frameLength)
            guard frameCount > 0 else { return }
            let rawBytes = Data(bytes: channelData[0], count: frameCount * 2)

            let readyChunks: [Data] = lock.withLock { storage in
                storage.append(rawBytes)
                var out: [Data] = []
                while storage.count >= chunkBytes {
                    out.append(Data(storage.prefix(chunkBytes)))
                    storage.removeFirst(chunkBytes)
                }
                return out
            }

            for chunk in readyChunks {
                continuation?.yield(chunk)
            }
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            throw AssistantMediaError.audioEngineFailed(error.localizedDescription)
        }
        audioEngine = engine
        isAudioRunning = true
    }

    private func stopAudioCapture() {
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            audioEngine = nil
        }
        if isAudioRunning {
            isAudioRunning = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: - Streaming Loops

    private func startSendLoop(ws: URLSessionWebSocketTask, chunkStream: AsyncStream<Data>) {
        sendTask = Task { @MainActor [weak self] in
            for await chunk in chunkStream {
                guard let self, self.isActive, !self.isStopping else { break }
                let now = ProcessInfo.processInfo.systemUptime
                let rms = SpeechAutoStopController.computePCM16RMS(chunk)
                self.callbacks?.onAudioLevel(min(1.0, rms * 6.0))

                do {
                    try await ws.send(.data(chunk))
                } catch {
                    if self.isActive && !self.isStopping {
                        self.handleFatalError("实时语音连接中断，请重试")
                    }
                    break
                }

                if let reason = self.autoStop.ingestAudioFrame(rms: rms, at: now) {
                    await self.finishSession(reason: reason)
                    break
                }
            }
        }
    }

    private func startReceiveLoop(ws: URLSessionWebSocketTask) {
        receiveTask = Task { @MainActor [weak self] in
            while let self, self.isActive {
                do {
                    let message = try await ws.receive()
                    guard self.isActive else { break }
                    let rawData: Data
                    switch message {
                    case let .string(text):
                        rawData = Data(text.utf8)
                    case let .data(data):
                        rawData = data
                    @unknown default:
                        continue
                    }

                    guard let payload = try? JSONDecoder().decode(SpeechRelayServerMessage.self, from: rawData) else {
                        continue
                    }

                    switch payload.type {
                    case "ready":
                        continue
                    case "partial", "final":
                        if let text = payload.text {
                            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                self.latestText = trimmed
                                let isDefinite = payload.type == "final" || payload.definite == true
                                self.callbacks?.onPartialText(trimmed, isDefinite)
                                let now = ProcessInfo.processInfo.systemUptime
                                if !self.isStopping,
                                   let reason = self.autoStop.ingestTranscript(trimmed, at: now) {
                                    await self.finishSession(reason: reason)
                                }
                            }
                        }
                    case "done":
                        if let text = payload.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                            self.latestText = text
                            self.callbacks?.onPartialText(text, true)
                        }
                        if self.isStopping {
                            self.receivedDoneOrClosed = true
                        } else {
                            await self.finishSession(reason: nil, sendStopFrame: false)
                        }
                        return
                    case "error":
                        let msg = payload.message?.isEmpty == false ? payload.message! : "实时语音识别失败，请稍后重试"
                        self.handleFatalError(msg)
                        return
                    default:
                        continue
                    }
                } catch {
                    if self.isStopping {
                        self.receivedDoneOrClosed = true
                    } else if self.isActive {
                        self.handleFatalError("实时语音识别连接已断开，请重试")
                    }
                    return
                }
            }
        }
    }

    private func startWatchdog(startedAt: TimeInterval) {
        watchdogTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard let self, self.isActive, !self.isStopping else { break }
                let now = ProcessInfo.processInfo.systemUptime
                self.callbacks?.onElapsedSeconds(max(0, Int(now - startedAt)))
                if let reason = self.autoStop.evaluateTimeout(at: now) {
                    await self.finishSession(reason: reason)
                    break
                }
            }
        }
    }

    private func finishSession(reason: SpeechAutoStopReason?, sendStopFrame: Bool = true) async {
        guard isActive, !isStopping else { return }
        isStopping = true

        // 1. Immediately cut off the microphone and audio chunk producer.
        stopAudioCapture()
        chunkContinuation?.finish()
        chunkContinuation = nil
        watchdogTask?.cancel()
        watchdogTask = nil
        sendTask?.cancel()
        sendTask = nil

        // 2. Flush any leftover < 100 ms PCM tail and signal end-of-speech to server.
        let tail = pcmBufferLock.withLock { storage -> Data in
            let copy = storage
            storage.removeAll(keepingCapacity: false)
            return copy
        }
        if sendStopFrame, let ws = webSocketTask {
            if !tail.isEmpty {
                try? await ws.send(.data(tail))
            }
            try? await ws.send(.string(#"{"type":"stop"}"#))

            // 3. Wait briefly for the server's final transcript/done frame.
            await waitForDoneWithTimeout()
        }

        let finalTranscript = latestText
        let activeCallbacks = callbacks

        isActive = false
        isStopping = false
        receiveTask?.cancel()
        receiveTask = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        autoStop.reset()
        callbacks = nil
        latestText = ""

        activeCallbacks?.onAudioLevel(0)
        activeCallbacks?.onStopped(finalTranscript, reason)
    }

    private func waitForDoneWithTimeout() async {
        let pollStepNanoseconds: UInt64 = 50_000_000
        let maxIterations = Int(Self.finalFlushGraceNanoseconds / pollStepNanoseconds)
        for _ in 0..<maxIterations {
            if receivedDoneOrClosed || !isActive {
                break
            }
            try? await Task.sleep(nanoseconds: pollStepNanoseconds)
        }
    }

    private func handleFatalError(_ message: String) {
        let activeCallbacks = callbacks
        cancel()
        activeCallbacks?.onAudioLevel(0)
        activeCallbacks?.onError(message)
    }
}

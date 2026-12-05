import Foundation

public enum AssistantSSEEvent: Equatable, Sendable {
    case delta(String)
    case reset
    case done(AssistantChatResult)
}

/// Bounded SSE decoder for `/api/assistant/chat?stream=1`.
/// Enforces 2 MB stream cap, 512 KB frame/line cap, 6,000-character answer cap, and zero auto-replay.
public struct AssistantSSEDecoder: Sendable {
    public static let maxStreamBytes = 2 * 1024 * 1024
    public static let maxFrameBytes = 512 * 1024
    public static let maxAnswerCharacters = 6_000

    public let maxStreamBytes: Int
    public let maxFrameBytes: Int
    public let maxAnswerCharacters: Int

    public init(
        maxStreamBytes: Int = AssistantSSEDecoder.maxStreamBytes,
        maxFrameBytes: Int = AssistantSSEDecoder.maxFrameBytes,
        maxAnswerCharacters: Int = AssistantSSEDecoder.maxAnswerCharacters
    ) {
        self.maxStreamBytes = maxStreamBytes
        self.maxFrameBytes = maxFrameBytes
        self.maxAnswerCharacters = maxAnswerCharacters
    }

    public struct StreamParser: Sendable {
        private let limits: AssistantSSEDecoder
        private var totalBytes = 0
        private var lineBuffer = Data()
        private var currentEvent: String?
        private var dataLines: [String] = []
        private var currentFrameBytes = 0
        private var strippedBOM = false
        private var answerCharacterCount = 0
        private var sawDone = false

        public init(limits: AssistantSSEDecoder = AssistantSSEDecoder()) {
            self.limits = limits
        }

        public mutating func feed(_ chunk: Data) throws -> [AssistantSSEEvent] {
            guard !chunk.isEmpty else { return [] }
            totalBytes += chunk.count
            if totalBytes > limits.maxStreamBytes {
                throw APIError.local(
                    code: "sse_stream_too_large",
                    message: "AI 流式响应超过大小上限，请重新发送",
                    status: 502
                )
            }

            var dataToProcess = chunk
            if !strippedBOM {
                strippedBOM = true
                if dataToProcess.count >= 3,
                   dataToProcess[dataToProcess.startIndex] == 0xEF,
                   dataToProcess[dataToProcess.index(dataToProcess.startIndex, offsetBy: 1)] == 0xBB,
                   dataToProcess[dataToProcess.index(dataToProcess.startIndex, offsetBy: 2)] == 0xBF {
                    dataToProcess = dataToProcess.dropFirst(3)
                }
            }

            var events: [AssistantSSEEvent] = []
            for byte in dataToProcess {
                if byte == 0x0A { // '\n'
                    if lineBuffer.last == 0x0D { // strip '\r' from '\r\n'
                        lineBuffer.removeLast()
                    }
                    let line = String(decoding: lineBuffer, as: UTF8.self)
                    lineBuffer.removeAll(keepingCapacity: true)
                    if let event = try processLine(line) {
                        events.append(event)
                    }
                } else {
                    lineBuffer.append(byte)
                    if lineBuffer.count > limits.maxFrameBytes {
                        throw APIError.local(
                            code: "sse_frame_too_large",
                            message: "AI 响应单行数据超过大小限制",
                            status: 502
                        )
                    }
                }
            }
            return events
        }

        public mutating func finish() throws -> [AssistantSSEEvent] {
            var events: [AssistantSSEEvent] = []
            if !lineBuffer.isEmpty {
                if lineBuffer.last == 0x0D {
                    lineBuffer.removeLast()
                }
                let line = String(decoding: lineBuffer, as: UTF8.self)
                lineBuffer.removeAll()
                if let event = try processLine(line) {
                    events.append(event)
                }
            }
            if !dataLines.isEmpty || currentEvent != nil {
                if let event = try flushFrame() {
                    events.append(event)
                }
            }
            if !sawDone {
                throw APIError.local(
                    code: "sse_interrupted",
                    message: "AI 回复中断，未收到完成信号，请重新发送",
                    status: 502
                )
            }
            return events
        }

        private mutating func processLine(_ line: String) throws -> AssistantSSEEvent? {
            if line.isEmpty {
                return try flushFrame()
            }
            if line.hasPrefix(":") {
                return nil // SSE comment / keep-alive
            }

            let field: String
            let value: String
            if let colonIndex = line.firstIndex(of: ":") {
                field = String(line[..<colonIndex])
                var rawValue = String(line[line.index(after: colonIndex)...])
                if rawValue.hasPrefix(" ") {
                    rawValue.removeFirst()
                }
                value = rawValue
            } else {
                field = line
                value = ""
            }

            switch field {
            case "event":
                currentEvent = value.trimmingCharacters(in: .whitespacesAndNewlines)
            case "data":
                currentFrameBytes += value.utf8.count
                if currentFrameBytes > limits.maxFrameBytes {
                    throw APIError.local(
                        code: "sse_frame_too_large",
                        message: "AI 响应单帧数据超过大小限制",
                        status: 502
                    )
                }
                dataLines.append(value)
            case "id", "retry":
                break
            default:
                break
            }
            return nil
        }

        private struct DeltaPayload: Decodable {
            let delta: String?
            let text: String?
            let content: String?
        }

        private mutating func flushFrame() throws -> AssistantSSEEvent? {
            defer {
                currentEvent = nil
                dataLines.removeAll(keepingCapacity: true)
                currentFrameBytes = 0
            }
            guard !dataLines.isEmpty || currentEvent != nil else {
                return nil
            }
            let eventName = (currentEvent ?? "delta").lowercased()
            let payloadText = dataLines.joined(separator: "\n")
            let payloadData = Data(payloadText.utf8)

            switch eventName {
            case "reset":
                answerCharacterCount = 0
                return .reset

            case "delta", "message":
                let chunkText: String
                if let parsed = try? WeShirtDateCoding.makeDecoder().decode(DeltaPayload.self, from: payloadData),
                   let text = parsed.delta ?? parsed.text ?? parsed.content {
                    chunkText = text
                } else {
                    chunkText = payloadText
                }
                answerCharacterCount += chunkText.count
                if answerCharacterCount > limits.maxAnswerCharacters {
                    throw APIError.local(
                        code: "sse_answer_too_long",
                        message: "AI 回复内容超过字数上限",
                        status: 502
                    )
                }
                return .delta(chunkText)

            case "done":
                let result = try WeShirtDateCoding.makeDecoder().decode(AssistantChatResult.self, from: payloadData)
                if result.reply.count > limits.maxAnswerCharacters {
                    throw APIError.local(
                        code: "sse_answer_too_long",
                        message: "AI 回复内容超过字数上限",
                        status: 502
                    )
                }
                sawDone = true
                return .done(result)

            case "error":
                let apiError = APIError.parseServerError(status: 400, data: payloadData)
                throw apiError

            default:
                return nil
            }
        }
    }

    public func decode(data: Data) throws -> [AssistantSSEEvent] {
        var parser = StreamParser(limits: self)
        var events = try parser.feed(data)
        events.append(contentsOf: try parser.finish())
        return events
    }
}

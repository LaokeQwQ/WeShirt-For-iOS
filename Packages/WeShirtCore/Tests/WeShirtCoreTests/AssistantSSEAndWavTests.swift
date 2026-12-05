import Foundation
import XCTest
@testable import WeShirtCore

final class AssistantSSEAndWavTests: XCTestCase {
    func testSSEDecoderHandlesBOMCommentsDeltaResetAndDone() throws {
        let raw = "\u{FEFF}: keepalive\r\n"
            + "id: 1\r\n"
            + "retry: 5000\r\n\r\n"
            + "event: delta\r\n"
            + "data: {\"delta\":\"草稿内容\"}\r\n\r\n"
            + "event: reset\r\n"
            + "data: {}\r\n\r\n"
            + "event: delta\r\n"
            + "data: {\"delta\":\"最终\"}\r\n\r\n"
            + "event: delta\r\n"
            + "data: {\"delta\":\"回答\"}\r\n\r\n"
            + "event: done\r\n"
            + "data: {\"reply\":\"最终回答\",\"messages\":[{\"role\":\"assistant\",\"content\":\"最终回答\"}]}\r\n\r\n"

        let decoder = AssistantSSEDecoder()
        let events = try decoder.decode(data: Data(raw.utf8))
        XCTAssertEqual(events.count, 5)
        XCTAssertEqual(events[0], .delta("草稿内容"))
        XCTAssertEqual(events[1], .reset)
        XCTAssertEqual(events[2], .delta("最终"))
        XCTAssertEqual(events[3], .delta("回答"))
        if case let .done(result) = events[4] {
            XCTAssertEqual(result.reply, "最终回答")
        } else {
            XCTFail("Expected .done event")
        }
    }

    func testSSEDecoderThrowsOnInterruptedStreamAndSafetyBlockError() {
        let decoder = AssistantSSEDecoder()

        // Interrupted before done event.
        let truncated = "event: delta\ndata: {\"delta\":\"一半\"}\n\n"
        XCTAssertThrowsError(try decoder.decode(data: Data(truncated.utf8))) { error in
            XCTAssertEqual((error as? APIError)?.code, "sse_interrupted")
        }

        // Error event carrying blockedUntil.
        let blocked = """
        event: error
        data: {"error":{"code":"assistant_blocked","message":"触发安全限制","blockedUntil":"2026-12-05T12:00:00Z"}}

        """
        XCTAssertThrowsError(try decoder.decode(data: Data(blocked.utf8))) { error in
            let apiError = error as? APIError
            XCTAssertEqual(apiError?.code, "assistant_blocked")
            XCTAssertTrue(apiError?.isAssistantSafetyBlock == true)
            XCTAssertNotNil(apiError?.blockedUntil)
        }
    }

    func testSSEDecoderEnforcesAnswerCharacterCapAndResetClearsCount() throws {
        let decoder = AssistantSSEDecoder(maxStreamBytes: 100_000, maxFrameBytes: 20_000, maxAnswerCharacters: 10)

        // 8 chars + reset + 8 chars -> allowed because reset clears accumulated count.
        let resetStream = """
        event: delta
        data: {"delta":"12345678"}

        event: reset
        data: {}

        event: delta
        data: {"delta":"abcdefgh"}

        event: done
        data: {"reply":"abcdefgh","messages":[]}

        """
        let events = try decoder.decode(data: Data(resetStream.utf8))
        XCTAssertEqual(events.count, 4)

        // 6 + 6 = 12 > 10 without reset -> rejected.
        let overflowStream = """
        event: delta
        data: {"delta":"123456"}

        event: delta
        data: {"delta":"789012"}

        """
        XCTAssertThrowsError(try decoder.decode(data: Data(overflowStream.utf8))) { error in
            XCTAssertEqual((error as? APIError)?.code, "sse_answer_too_long")
        }
    }

    func testWavAudioEncoder44ByteHeaderAndDurationBounds() throws {
        // Exactly 1 second of 16 kHz mono PCM16 -> 44 + 32,000 = 32,044 bytes.
        let samples = [Int16](repeating: 1000, count: 16_000)
        let wav = try WavAudioEncoder.encodePCM16(samples: samples)
        XCTAssertEqual(wav.count, 32_044)
        XCTAssertEqual(String(decoding: wav[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: wav[8..<12], as: UTF8.self), "WAVE")

        let info = try WavAudioEncoder.validateWavData(wav)
        XCTAssertEqual(info.sampleRate, 16_000)
        XCTAssertEqual(info.channels, 1)
        XCTAssertEqual(info.bitsPerSample, 16)
        XCTAssertEqual(info.durationSeconds, 1.0, accuracy: 0.0001)

        // Float32 conversion bounds.
        let floatWav = try WavAudioEncoder.encodeFloat32([Float](repeating: 0.5, count: 1_600))
        XCTAssertEqual(floatWav.count, WavAudioEncoder.minTotalBytes)

        // Too short (< 0.1s) rejected.
        XCTAssertThrowsError(try WavAudioEncoder.encodePCM16(samples: [Int16](repeating: 0, count: 1_599))) { error in
            if case .tooShort = error as? WavAudioValidationError {} else {
                XCTFail("Expected tooShort, got \(error)")
            }
        }

        // Too long (> 30s) rejected.
        XCTAssertThrowsError(try WavAudioEncoder.encodePCM16(samples: [Int16](repeating: 0, count: 480_001))) { error in
            if case .tooLong = error as? WavAudioValidationError {} else {
                XCTFail("Expected tooLong, got \(error)")
            }
        }

        // Wrong sample rate / channels rejected.
        XCTAssertThrowsError(try WavAudioEncoder.encodePCM16(samples: samples, sampleRate: 44_100))
        XCTAssertThrowsError(try WavAudioEncoder.encodePCM16(samples: samples, channels: 2))
    }
}

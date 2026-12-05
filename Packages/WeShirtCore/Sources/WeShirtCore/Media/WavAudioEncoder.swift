import Foundation

public enum WavAudioValidationError: Error, Equatable, LocalizedError, Sendable {
    case invalidSampleRate(Int)
    case invalidChannelCount(Int)
    case tooShort(seconds: Double)
    case tooLong(seconds: Double)
    case invalidHeader
    case sizeOutOfRange(bytes: Int)

    public var errorDescription: String? {
        switch self {
        case let .invalidSampleRate(rate):
            return "仅支持 16000 Hz 采样率音频（当前 \(rate) Hz）"
        case let .invalidChannelCount(ch):
            return "仅支持单声道语音音频（当前 \(ch) 声道）"
        case let .tooShort(seconds):
            return String(format: "录音时间过短（%.2f 秒），请至少录满 0.1 秒", seconds)
        case let .tooLong(seconds):
            return String(format: "录音时间过长（%.1f 秒），单次最长 30 秒", seconds)
        case .invalidHeader:
            return "WAV 音频格式头校验失败"
        case let .sizeOutOfRange(bytes):
            return "WAV 音频大小超出允许范围（\(bytes) 字节）"
        }
    }
}

public struct WavAudioInfo: Equatable, Sendable {
    public let sampleRate: Int
    public let channels: Int
    public let bitsPerSample: Int
    public let pcmByteCount: Int
    public let durationSeconds: Double

    public init(
        sampleRate: Int,
        channels: Int,
        bitsPerSample: Int,
        pcmByteCount: Int,
        durationSeconds: Double
    ) {
        self.sampleRate = sampleRate
        self.channels = channels
        self.bitsPerSample = bitsPerSample
        self.pcmByteCount = pcmByteCount
        self.durationSeconds = durationSeconds
    }
}

/// Encodes and validates 16 kHz / 16-bit / mono PCM RIFF/WAVE audio for `/api/assistant/transcribe`.
public enum WavAudioEncoder {
    public static let sampleRate = 16_000
    public static let channels = 1
    public static let bitsPerSample = 16
    public static let blockAlign = channels * (bitsPerSample / 8) // 2
    public static let byteRate = sampleRate * blockAlign // 32_000
    public static let headerSize = 44
    public static let minDurationSeconds: Double = 0.1
    public static let maxDurationSeconds: Double = 30.0
    public static let minSampleCount = Int(Double(sampleRate) * minDurationSeconds) // 1_600
    public static let maxSampleCount = Int(Double(sampleRate) * maxDurationSeconds) // 480_000
    public static let minTotalBytes = headerSize + minSampleCount * blockAlign // 3_244
    public static let maxTotalBytes = headerSize + maxSampleCount * blockAlign // 960_044

    public static func encodePCM16(
        samples: [Int16],
        sampleRate: Int = WavAudioEncoder.sampleRate,
        channels: Int = WavAudioEncoder.channels
    ) throws -> Data {
        guard sampleRate == Self.sampleRate else {
            throw WavAudioValidationError.invalidSampleRate(sampleRate)
        }
        guard channels == Self.channels else {
            throw WavAudioValidationError.invalidChannelCount(channels)
        }
        let duration = Double(samples.count) / Double(sampleRate)
        if samples.count < minSampleCount {
            throw WavAudioValidationError.tooShort(seconds: duration)
        }
        if samples.count > maxSampleCount {
            throw WavAudioValidationError.tooLong(seconds: duration)
        }

        let pcmByteCount = UInt32(samples.count * blockAlign)
        let riffChunkSize = UInt32(36) + pcmByteCount

        var data = Data(capacity: headerSize + Int(pcmByteCount))
        // RIFF header
        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        appendUInt32LE(riffChunkSize, to: &data)
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        // fmt subchunk
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        appendUInt32LE(16, to: &data) // PCM subchunk size
        appendUInt16LE(1, to: &data) // AudioFormat = 1 (PCM)
        appendUInt16LE(UInt16(channels), to: &data)
        appendUInt32LE(UInt32(sampleRate), to: &data)
        appendUInt32LE(UInt32(byteRate), to: &data)
        appendUInt16LE(UInt16(blockAlign), to: &data)
        appendUInt16LE(UInt16(bitsPerSample), to: &data)
        // data subchunk
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        appendUInt32LE(pcmByteCount, to: &data)

        for sample in samples {
            var le = sample.littleEndian
            withUnsafeBytes(of: &le) { bytes in
                data.append(contentsOf: bytes)
            }
        }
        return data
    }

    public static func encodeFloat32(
        _ samples: [Float],
        sampleRate: Int = WavAudioEncoder.sampleRate,
        channels: Int = WavAudioEncoder.channels
    ) throws -> Data {
        let pcm16: [Int16] = samples.map { sample in
            let clamped = max(-1.0, min(1.0, sample))
            if clamped <= -1.0 { return Int16.min }
            if clamped >= 1.0 { return Int16.max }
            return Int16(clamped * Float(Int16.max))
        }
        return try encodePCM16(samples: pcm16, sampleRate: sampleRate, channels: channels)
    }

    public static func validateWavData(_ data: Data) throws -> WavAudioInfo {
        guard data.count >= headerSize else {
            throw WavAudioValidationError.invalidHeader
        }
        let bytes = [UInt8](data)
        guard bytes[0...3] == [0x52, 0x49, 0x46, 0x46], // RIFF
              bytes[8...11] == [0x57, 0x41, 0x56, 0x45], // WAVE
              bytes[12...15] == [0x66, 0x6D, 0x74, 0x20], // fmt 
              bytes[36...39] == [0x64, 0x61, 0x74, 0x61] // data
        else {
            throw WavAudioValidationError.invalidHeader
        }

        let audioFormat = readUInt16LE(bytes, offset: 20)
        let ch = Int(readUInt16LE(bytes, offset: 22))
        let rate = Int(readUInt32LE(bytes, offset: 24))
        let bRate = Int(readUInt32LE(bytes, offset: 28))
        let align = Int(readUInt16LE(bytes, offset: 32))
        let bits = Int(readUInt16LE(bytes, offset: 34))
        let subchunk2Size = Int(readUInt32LE(bytes, offset: 40))

        guard audioFormat == 1, bits == bitsPerSample, align == blockAlign, bRate == byteRate else {
            throw WavAudioValidationError.invalidHeader
        }
        guard ch == channels else {
            throw WavAudioValidationError.invalidChannelCount(ch)
        }
        guard rate == sampleRate else {
            throw WavAudioValidationError.invalidSampleRate(rate)
        }
        guard data.count == headerSize + subchunk2Size else {
            throw WavAudioValidationError.invalidHeader
        }
        guard data.count >= minTotalBytes, data.count <= maxTotalBytes else {
            throw WavAudioValidationError.sizeOutOfRange(bytes: data.count)
        }

        let duration = Double(subchunk2Size) / Double(byteRate)
        return WavAudioInfo(
            sampleRate: rate,
            channels: ch,
            bitsPerSample: bits,
            pcmByteCount: subchunk2Size,
            durationSeconds: duration
        )
    }

    private static func appendUInt16LE(_ value: UInt16, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func readUInt16LE(_ bytes: [UInt8], offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ bytes: [UInt8], offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}

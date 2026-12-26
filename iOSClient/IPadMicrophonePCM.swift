import Foundation

/// One 20 ms, 48 kHz mono S16LE block. The transport binds it to a host grant and scope.
struct IPadMicrophonePCMFrame: Equatable, Sendable {
    let sequence: UInt64
    let frameCount: Int
    let pcm: Data
}

/// Converts resampled mono Float32 into bounded wire blocks without retaining an audio backlog.
struct IPadMicrophonePCM {
    static let sampleRate = 48_000
    static let framesPerPacket = 960
    static let maxInputFrames = 16_384
    static let minimumInputRate = 8_000
    static let maximumInputRate = 192_000
    static let maxConvertedFrames = maxInputFrames * sampleRate / minimumInputRate
    static let maxBatchPackets = (maxConvertedFrames + framesPerPacket - 1) / framesPerPacket

    private var pending: [Int16] = []
    private var nextSequence: UInt64 = 1

    mutating func append(_ samples: UnsafeBufferPointer<Float>, emit: (IPadMicrophonePCMFrame) -> Void) {
        for sample in samples {
            guard nextSequence != UInt64.max else { return }
            let clamped = sample.isFinite ? min(1, max(-1, sample)) : 0
            let scale: Float = clamped < 0 ? 32_768 : 32_767
            pending.append(Int16((clamped * scale).rounded()))
            guard pending.count == Self.framesPerPacket else { continue }
            var bytes = Data(capacity: Self.framesPerPacket * 2)
            for value in pending {
                let bits = UInt16(bitPattern: value)
                bytes.append(UInt8(truncatingIfNeeded: bits))
                bytes.append(UInt8(truncatingIfNeeded: bits >> 8))
            }
            emit(IPadMicrophonePCMFrame(sequence: nextSequence,
                                       frameCount: Self.framesPerPacket, pcm: bytes))
            nextSequence += 1
            pending.removeAll(keepingCapacity: true)
        }
    }

    mutating func discardPending() { pending.removeAll(keepingCapacity: true) }

    mutating func reset() {
        pending.removeAll(keepingCapacity: true)
        nextSequence = 1
    }
}

struct SkyfallUtterance {
    static let rate = 16_000
    private var audio = Data()
    private var lastSound = 0
    private var speechFrames = 0
    private var noise: Double = 90

    enum Boundary { case listening, pause, limit }

    mutating func append(_ frame: IPadMicrophonePCMFrame) -> Boundary {
        guard audio.count + frame.pcm.count <= Self.rate * 2 * 12 else { return .limit }
        audio.append(frame.pcm)
        let energy = frame.pcm.withUnsafeBytes { raw -> Double in
            var sum = 0.0
            for i in stride(from: 0, to: raw.count, by: 2) {
                let sample = Double(raw.loadUnaligned(fromByteOffset: i, as: Int16.self))
                sum += sample * sample
            }
            return sqrt(sum / Double(frame.frameCount))
        }
        if energy > max(160, noise * 2.5) {
            lastSound = audio.count
            speechFrames += frame.frameCount
        } else {
            noise = noise * 0.85 + energy * 0.15
        }
        return speechFrames >= Self.rate / 6 && audio.count - lastSound >= Self.rate * 2 ? .pause : .listening
    }

    func payload(id: UUID) -> Data? {
        guard audio.count >= Self.rate / 2 else { return nil }
        return Data(id.uuidString.utf8) + audio
    }
}

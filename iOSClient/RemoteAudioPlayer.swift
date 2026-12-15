import AVFoundation
import os
import StreamProtocol

/// Pull-based playback for short kind-33 packets. Network decoding never runs on the UI or
/// render threads. A new stream format or a disconnect invalidates the old render callback.
final class RemoteAudioPlayer: @unchecked Sendable {
    private let admission: IPadAudioAdmission?

    init(admission: IPadAudioAdmission? = nil) { self.admission = admission }

    private let decodeQueue = DispatchQueue(label: "sill.remote-audio.decode", qos: .userInitiated)
    private let lock = OSAllocatedUnfairLock()
    private let epochLock = OSAllocatedUnfairLock(initialState: UInt64(0))
    private var decoder: RemoteAACDecoder?
    private var samples: [Float] = []
    private var readIndex = 0
    private var renderCounters: IPadMicrophoneDiagnostics.RenderCounters?

    // Main reads aggregate metadata using the same sample lock; the callback never schedules I/O.
    var diagnosticRender: IPadMicrophoneDiagnostics.RenderCounters? { lock.withLock { renderCounters } }
    var diagnosticRunning: Bool { engine?.isRunning ?? false }
    private var playing = false
    private var formatVersion: UInt64 = 0
    private var rate: Double = 0
    private var channels = 0
    private var engine: AVAudioEngine?
    private var ownsPlaybackLease = false
    private let audioLeaseId = UUID()

    typealias RecordingTap = ([Float], Double, Int) -> Void
    func receive(_ packet: Data, subscription: UUID, admission ticket: IPadAudioAdmission.Ticket? = nil,
                 recording: RecordingTap? = nil,
                 report: @escaping (IPadRemoteAudioController.PlaybackEvent) -> Void) {
        if let admission, !admission.withAdmission(ticket, {}) { return }
        let epoch = epochLock.withLock { $0 }
        let diagnostics = IPadMicrophoneDiagnostics.shared.attempt(subscription)
        diagnostics.count(.admittedPlaybackPackets)
        diagnostics.record("playback_first_packet")
        decodeQueue.async { [self] in
            guard epochLock.withLock({ $0 == epoch }) else { diagnostics.count(.stalePlaybackPackets); return }
            if let encoded = AudioPacket.unpackEncoded(packet) {
                if decoder?.matches(rate: encoded.sampleRate, channels: encoded.channels,
                                    cookie: encoded.cookie) != true {
                    decoder = RemoteAACDecoder(rate: encoded.sampleRate, channels: encoded.channels,
                                               cookie: encoded.cookie)
                }
                guard let decoder else { diagnostics.count(.decoderUnavailable); return }
                guard let decoded = decoder.decode(encoded.packet, diagnostics: diagnostics) else { return }
                diagnostics.count(.decodedPackets)
                diagnostics.count(.decodedFrames, UInt64(decoded.count / encoded.channels))
                append(decoded, rate: encoded.sampleRate, channels: encoded.channels, epoch: epoch, admission: ticket,
                       diagnostics: diagnostics, recording: recording, report: report)
            } else if let plain = AudioPacket.unpack(packet) {
                let decoded = plain.samples.map { Float($0) / 32768 }
                diagnostics.count(.decodedPackets)
                diagnostics.count(.decodedFrames, UInt64(decoded.count / plain.channels))
                if decoded.isEmpty { diagnostics.count(.emptyDecodedPackets) }
                append(decoded, rate: plain.sampleRate, channels: plain.channels, epoch: epoch, admission: ticket,
                       diagnostics: diagnostics, recording: recording, report: report)
            } else { diagnostics.count(.invalidAudioPackets) }
        }
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        epochLock.withLock { value in
            value &+= 1
            lock.withLock {
                formatVersion &+= 1
                samples.removeAll(keepingCapacity: false)
                readIndex = 0
                playing = false
            }
        }
        engine?.stop()
        engine = nil
        if ownsPlaybackLease {
            do {
                try IPadAudioSession.shared.release(leaseId:audioLeaseId)
                ownsPlaybackLease = false
            } catch {
                Logger(subsystem: "me.saffer.sill", category: "AudioSession")
                    .error("Playback lease cleanup failed: \(String(describing: error), privacy: .public)")
            }
        }
        decodeQueue.async { [self] in
            decoder = nil
            rate = 0
            channels = 0
        }
    }

    private func append(_ incoming: [Float], rate newRate: Double, channels newChannels: Int, epoch: UInt64,
                        admission ticket: IPadAudioAdmission.Ticket?,
                        diagnostics: IPadMicrophoneDiagnostics.Attempt, recording: RecordingTap?,
                        report: @escaping (IPadRemoteAudioController.PlaybackEvent) -> Void) {
        let append = { [self] in
            epochLock.withLock { current in
                guard current == epoch else { return }
                if rate != newRate || channels != newChannels {
                    rate = newRate
                    channels = newChannels
                    let version = lock.withLock { () -> UInt64 in
                        formatVersion &+= 1
                        samples.removeAll(keepingCapacity: true)
                        readIndex = 0
                        playing = false
                        return formatVersion
                    }
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.epochLock.withLock({ $0 == epoch }),
                              self.lock.withLock({ self.formatVersion == version }) else { return }
                        if let admission = self.admission, !admission.withAdmission(ticket, {}) { return }
                        self.restart(rate: newRate, channels: newChannels, version: version, admission: ticket,
                                     diagnostics: diagnostics, report: report)
                    }
                }
                if !incoming.isEmpty { recording?(incoming, newRate, newChannels) }
                let perMs = Int(newRate / 1000) * newChannels
                lock.withLock {
                    if readIndex > 48_000 * 8 { samples.removeFirst(readIndex); readIndex = 0 }
                    samples.append(contentsOf: incoming)
                    let buffered = samples.count - readIndex
                    if !playing && buffered >= 40 * perMs { playing = true }
                    if buffered > 150 * perMs { readIndex = samples.count - 60 * perMs }
                }
            }
        }
        if let admission { admission.withAdmission(ticket, append) }
        else { append() }
    }

    private func restart(rate: Double, channels: Int, version: UInt64, admission ticket: IPadAudioAdmission.Ticket?,
                         diagnostics: IPadMicrophoneDiagnostics.Attempt,
                         report: (IPadRemoteAudioController.PlaybackEvent) -> Void) {
        engine?.stop()
        engine = nil
        report(.preparing)
        diagnostics.record("playback_engine_setup", ["rate": String(rate), "channels": String(channels)])
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                         channels: AVAudioChannelCount(channels), interleaved: false)
        else {
            diagnostics.record("playback_format_failed")
            report(.failed("iPad 재생 형식을 준비할 수 없습니다."))
            return
        }
        do {
            try IPadAudioSession.shared.acquire(.remotePlayback,leaseId:audioLeaseId)
            ownsPlaybackLease = true
            let engine = AVAudioEngine()
            lock.withLock { renderCounters = .init(attempt: diagnostics.id, formatVersion: version) }
            let source = AVAudioSourceNode(format: format) { [weak self] _, _, frames, list -> OSStatus in
                let output = UnsafeMutableAudioBufferListPointer(list)
                guard let self else {
                    for channel in output { if let data = channel.mData { memset(data, 0, Int(channel.mDataByteSize)) } }
                    return noErr
                }
                let render = {
                    self.lock.withLock {
                        let observes = self.renderCounters?.formatVersion == version
                        if observes {
                            self.renderCounters?.callbacks &+= 1
                            self.renderCounters?.requestedFrames &+= UInt64(frames)
                        }
                        for frame in 0..<Int(frames) {
                            let ready = self.formatVersion == version && self.playing &&
                                        self.samples.count - self.readIndex >= channels
                            for channel in 0..<output.count {
                                let destination = output[channel].mData!.assumingMemoryBound(to: Float.self)
                                destination[frame] = ready && channel < channels ?
                                    self.samples[self.readIndex + channel] : 0
                                if observes && ready && channel < channels {
                                    self.renderCounters?.recordCopiedSample(destination[frame])
                                }
                            }
                            if ready {
                                self.readIndex += channels
                                if observes { self.renderCounters?.copiedFrames &+= 1 }
                            } else {
                                if observes { self.renderCounters?.silenceFilledFrames &+= 1 }
                                if self.playing && self.formatVersion == version {
                                    self.playing = false
                                    if observes { self.renderCounters?.underrunTransitions &+= 1 }
                                }
                            }
                        }
                    }
                }
                if let admission = self.admission {
                    if !admission.withAdmission(ticket, render) {
                        self.lock.withLock {
                            guard self.renderCounters?.formatVersion == version else { return }
                            self.renderCounters?.callbacks &+= 1
                            self.renderCounters?.requestedFrames &+= UInt64(frames)
                            self.renderCounters?.silenceFilledFrames &+= UInt64(frames)
                            self.renderCounters?.admissionDeniedFrames &+= UInt64(frames)
                        }
                        for channel in output { if let data = channel.mData { memset(data, 0, Int(channel.mDataByteSize)) } }
                    }
                } else { render() }
                return noErr
            }
            engine.attach(source)
            engine.connect(source, to: engine.mainMixerNode, format: format)
            try engine.start()
            guard engine.isRunning else { throw NSError(domain: "CCR Sill Playback", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "iPad 재생 엔진이 실행되지 않았습니다."]) }
            self.engine = engine
            diagnostics.record("playback_engine_ready", ["format": IPadMicrophoneDiagnostics.format(format),
                "running": String(engine.isRunning)])
            report(.ready)
        } catch {
            engine = nil
            ownsPlaybackLease = ownsPlaybackLease || IPadAudioSession.shared.holds(leaseId:audioLeaseId)
            if ownsPlaybackLease {
                do {
                    try IPadAudioSession.shared.release(leaseId:audioLeaseId)
                    ownsPlaybackLease = false
                } catch {
                    Logger(subsystem: "me.saffer.sill", category: "AudioSession")
                        .error("Playback lease cleanup failed: \(String(describing: error), privacy: .public)")
                }
            }
            diagnostics.record("playback_engine_failed", ["errorCode": String((error as NSError).code)])
            report(.failed("iPad 재생을 시작하지 못했습니다. \(error.localizedDescription)"))
        }
    }
}

private final class RemoteAACDecoder {
    private let converter: AVAudioConverter
    private let input: AVAudioFormat
    private let output: AVAudioFormat
    private let rate: Double
    private let channels: Int
    private let cookie: Data

    init?(rate: Double, channels: Int, cookie: Data) {
        var description = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatMPEG4AAC_ELD,
            mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: 0, mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 0, mReserved: 0)
        guard let input = AVAudioFormat(streamDescription: &description),
              let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                         channels: AVAudioChannelCount(channels), interleaved: true),
              let converter = AVAudioConverter(from: input, to: output) else { return nil }
        converter.magicCookie = cookie
        self.input = input
        self.output = output
        self.converter = converter
        self.rate = rate
        self.channels = channels
        self.cookie = cookie
    }

    func matches(rate: Double, channels: Int, cookie: Data) -> Bool {
        self.rate == rate && self.channels == channels && self.cookie == cookie
    }

    func decode(_ packet: Data, diagnostics: IPadMicrophoneDiagnostics.Attempt? = nil) -> [Float]? {
        let compressed = AVAudioCompressedBuffer(format: input, packetCapacity: 1,
                                                  maximumPacketSize: max(packet.count, 1))
        packet.withUnsafeBytes { bytes in
            if let source = bytes.baseAddress { compressed.data.copyMemory(from: source, byteCount: packet.count) }
        }
        compressed.byteLength = UInt32(packet.count)
        compressed.packetCount = 1
        compressed.packetDescriptions?.pointee = AudioStreamPacketDescription(mStartOffset: 0,
            mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
        guard let pcm = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: 1024) else { diagnostics?.count(.decodeErrors); return nil }
        var provided = false
        var error: NSError?
        let status = converter.convert(to: pcm, error: &error) { _, outStatus in
            if provided { outStatus.pointee = .noDataNow; return nil }
            provided = true
            outStatus.pointee = .haveData
            return compressed
        }
        if status == .error || error != nil {
            diagnostics?.count(.decodeErrors, errorCode: error?.code)
            diagnostics?.record("playback_decode_error", ["status": String(status.rawValue),
                "errorCode": error.map { String($0.code) } ?? "none"])
        }
        guard status != .error, let data = pcm.floatChannelData else {
            if status != .error && error == nil { diagnostics?.count(.decodeErrors) }
            return nil
        }
        if pcm.frameLength == 0 { diagnostics?.count(.emptyDecodedPackets) }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(pcm.frameLength) * channels))
    }
}

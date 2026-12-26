import AVFoundation
import Foundation
import Network
import Speech

struct TabletUtterance {
    let id: String
    let samples: Data

    init?(_ packet: Data) {
        guard (8036...384036).contains(packet.count), packet.count.isMultiple(of: 2),
              let id = String(data: packet.prefix(36), encoding: .ascii), UUID(uuidString: id) != nil else { return nil }
        self.id = id
        samples = packet.dropFirst(36)
    }

    @available(macOS 26, *)
    func transcribe() async throws -> String {
        guard let locale = await SpeechTranscriber.installedLocales.first(where: { $0.language.languageCode == "ko" }),
              let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(samples.count / 2 + 9600)),
              let channel = buffer.int16ChannelData?.pointee else { throw VoiceError.unavailable }
        buffer.frameLength = buffer.frameCapacity
        channel.initialize(repeating: 0, count: Int(buffer.frameLength))
        samples.copyBytes(to: UnsafeMutableRawBufferPointer(start: channel + 3200, count: samples.count))
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcriptionWithAlternatives)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let context = AnalysisContext()
        context.contextualStrings[.general] = ["오르카", "인박스", "스카이폴", "코덱스", "스크롤", "도움말", "사이드바", "설정", "확대", "축소"]
        try await analyzer.setContext(context)
        let input = AsyncStream<AnalyzerInput> { stream in
            stream.yield(AnalyzerInput(buffer: buffer))
            stream.finish()
        }
        async let transcript = Self.readResults(transcriber)
        do {
            try await analyzer.start(inputSequence: input)
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            return try await transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }

    @available(macOS 26, *)
    private static func readResults(_ transcriber: SpeechTranscriber) async throws -> String {
        var parts = [String]()
        var firstChoices = [String]()
        for try await result in transcriber.results where result.isFinal {
            if parts.isEmpty { firstChoices = result.alternatives.map { String($0.characters) } }
            parts.append(String(result.text.characters))
        }
        return command(parts, firstChoices: firstChoices)
    }

    static func command(_ parts: [String], firstChoices: [String]) -> String {
        let text = parts.joined()
        guard let first = parts.first else { return text }
        let rest = parts.dropFirst().joined()
        let action = rest.filter { !$0.isWhitespace && !$0.isPunctuation }
        let choices = Set(firstChoices)
        if ["열어", "열어줘", "열어주세요", "보여줘", "켜줘"].contains(action) {
            if ["오리카", "우리카"].contains(first), choices.contains("오르카") { return "오르카" + rest }
            if ["빅박스", "빙박스", "민박스", "임박스"].contains(first),
               !choices.isDisjoint(with: ["인박스", "임박스"]) { return "인박스" + rest }
        }
        if first == "좋은", choices.contains("도움"), ["말보여줘", "말열어줘"].contains(action) {
            return "도움말 " + action.dropFirst()
        }
        return text
    }

    private enum VoiceError: Error { case unavailable }
}

@MainActor
final class TabletVoice {
    struct Reply: Codable {
        let requestID: String
        let ok: Bool
        let message: String
    }
    private var active: ObjectIdentifier?
    private var recent: [UUID] = []
    private var recognition: Task<Void, Never>?
    private var expiry: Task<Void, Never>?
    private var link: NWConnection?

    func cancel(_ peer: ObjectIdentifier? = nil) {
        guard peer == nil || peer == active else { return }
        active = nil
        expiry?.cancel()
        expiry = nil
        recognition?.cancel()
        recognition = nil
        link?.cancel()
        link = nil
    }

    func accept(_ packet: Data, from peer: ObjectIdentifier,
                current: @escaping @MainActor () -> Bool, reply: @escaping @MainActor (Reply) -> Void) {
        guard current(), let clip = TabletUtterance(packet), let id = UUID(uuidString: clip.id),
              !recent.contains(id) else { return }
        recent.append(id)
        if recent.count > 64 { recent.removeFirst() }
        guard active == nil else {
            reply(Reply(requestID: clip.id, ok: false, message: "다른 음성 명령을 처리하고 있습니다."))
            return
        }
        active = peer
        let deadline = ContinuousClock.now + .seconds(12)
        expiry = Task {
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard !Task.isCancelled else { return }
            cancel()
            if current() { reply(Reply(requestID: clip.id, ok: false, message: "음성 명령 수신을 확인하지 못했습니다.")) }
        }
        recognition = Task {
            defer { if !Task.isCancelled { cancel() } }
            let result: Reply
            do {
                guard #available(macOS 26, *) else { throw CancellationError() }
                let text = try await clip.transcribe()
                guard !Task.isCancelled, current() else { return }
                if text.isEmpty {
                    result = Reply(requestID: clip.id, ok: false, message: "말소리가 들리지 않았습니다.")
                } else {
                    let received = await forward(text) { ContinuousClock.now < deadline && current() }
                    result = Reply(requestID: clip.id, ok: received, message: received ?
                        "Skyfall이 들었습니다 · " + String(text.prefix(100)) : "Skyfall 수신을 확인하지 못했습니다.")
                }
            } catch {
                result = Reply(requestID: clip.id, ok: false, message: "Mac에서 한국어 음성을 인식하지 못했습니다.")
            }
            if !Task.isCancelled, current() { reply(result) }
        }
    }

    private func forward(_ text: String, current: @escaping @MainActor () -> Bool) async -> Bool {
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Skyfall/remote-voice.key")
        guard let key = try? Data(contentsOf: path), key.count >= 32,
              var line = try? JSONEncoder().encode(["final": text]) else { return false }
        line.append(10)
        let tls = NWProtocolTLS.Options()
        let secret = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let name = Data("skyfall-voice".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions, secret as __DispatchData, name as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions,
            tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        let channel = NWConnection(host: "127.0.0.1", port: 48711, using: NWParameters(tls: tls))
        link = channel
        let data = line
        return await withCheckedContinuation { continuation in
            var finished = false
            func finish(_ received: Bool) {
                guard !finished else { return }
                finished = true
                channel.stateUpdateHandler = nil
                channel.cancel()
                continuation.resume(returning: received)
            }
            func read(_ pending: Data) {
                channel.receive(minimumIncompleteLength: 1, maximumLength: 8192) { chunk, _, ended, error in
                    var buffer = pending
                    if let chunk { buffer.append(chunk) }
                    while let end = buffer.firstIndex(of: 10) {
                        if let event = try? JSONDecoder().decode([String: String].self, from: buffer[..<end]),
                           event["kind"] == "heard", event["text"] == text { finish(true); return }
                        buffer = buffer.dropFirst(end + 1 - buffer.startIndex)
                    }
                    if ended || error != nil || buffer.count > 16384 { finish(false) }
                    else { read(buffer) }
                }
            }
            var sent = false
            channel.stateUpdateHandler = { state in
                MainActor.assumeIsolated {
                    switch state {
                    case .ready where !sent:
                        guard self.link === channel, current() else { finish(false); return }
                        sent = true
                        channel.send(content: data, completion: .contentProcessed { if $0 != nil { finish(false) } })
                        read(Data())
                    case .failed, .cancelled: finish(false)
                    default: break
                    }
                }
            }
            channel.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { finish(false) }
        }
    }
}

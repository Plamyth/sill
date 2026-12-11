import Foundation
import Network
import Security
import Darwin
import StreamProtocol
@testable import SillHostCore

enum IsolationFailure: Error, CustomStringConvertible {
    case failed(String)
    var description: String { switch self { case .failed(let message): return message } }
}

func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw IsolationFailure.failed(message) }
}

@MainActor
func waitFor(_ label: String, _ condition: @MainActor () async -> Bool) async throws {
    for _ in 0..<700 {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    throw IsolationFailure.failed("대기 실패: \(label)")
}

@MainActor
final class EncodedContractCapture: PeerCaptureDriver {
    var onStopped: (() -> Void)?
    var usesSoftwareEncoder: Bool { true }
    private var capture: SyntheticCapture?
    private var encoder: HEVCEncoder?
    private var token: UUID?
    private var description: PeerCaptureDescription?
    private(set) var frames = 0
    private(set) var bytes = 0
    private(set) var hung = false
    var stopped: Bool { capture == nil && encoder == nil && token == nil }

    func resolve(source: StreamSource, display: DisplaySelection?, identity: String?, config: HostConfig,
                 viewport: Viewport?) async throws -> PeerCaptureDescription {
        guard case .window(let id) = source, [10, 11, 20].contains(id) else {
            throw IsolationFailure.failed("합성 source만 허용합니다.")
        }
        return PeerCaptureDescription(source: source,
            bounds: CGRect(x: Int(id) * 400, y: 0, width: 320, height: 180),
            width: 320, height: 180, displayID: nil, windowPID: nil, title: "격리 합성 화면")
    }

    func start(_ description: PeerCaptureDescription, epoch: VideoEpoch,
               output: @escaping (StreamMessage, UUID) -> Void) async throws {
        await stop()
        let enc = try HEVCEncoder(width: 320, height: 180, fps: 10, bitrate: 300_000,
                                  prioritizeSpeed: true, software: true, quiet: true)
        let source = SyntheticCapture(), generation = UUID()
        token = generation
        self.description = description
        encoder = enc
        capture = source
        enc.onEncoded = { [weak self] data, key, sets in
            Task { @MainActor in
                guard let self, self.token == generation else { return }
                let now = Date().timeIntervalSince1970
                if let sets {
                    output(StreamMessage(kind: .parameterSets, timestamp: now, isKeyframe: true,
                                         payload: sets.encoded()), epoch.id)
                }
                self.frames += 1
                self.bytes += data.count
                output(StreamMessage(kind: .frame, timestamp: now, isKeyframe: key, payload: data), epoch.id)
            }
        }
        enc.onHung = { [weak self] in
            Task { @MainActor in
                guard let self, self.token == generation else { return }
                self.hung = true
                self.onStopped?()
            }
        }
        source.onFrame = { [weak enc] buffer, time in enc?.encode(buffer, pts: time) }
        source.start(width: 320, height: 180, fps: 10)
    }

    func requestKeyframe() { encoder?.requestKeyframe() }
    func currentBounds() -> CGRect? { description?.bounds }

    func stop() async {
        token = nil
        if let capture {
            await capture.stop()
            capture.onFrame = nil
        }
        capture = nil
        encoder?.onEncoded = nil
        encoder?.onHung = nil
        encoder = nil
        description = nil
    }
}

final class TLSClient: @unchecked Sendable {
    let connection: NWConnection
    private let queue = DispatchQueue(label: "ccr.isolated.tls.client")
    private let lock = NSLock()
    private var received: [StreamMessage] = []
    private var readyValue = false
    private var tls13 = false
    private var pinned = false
    private var ended = false
    private var cancelledLocally = false
    private var errors: [String] = []

    init(port: Int, identity: RemoteIdentity, hostFingerprint: Data) throws {
        guard let port = NWEndpoint.Port(rawValue: UInt16(exactly: port) ?? 0), port.rawValue != 0 else {
            throw IsolationFailure.failed("유효한 임시 TLS 포트가 없습니다.")
        }
        let tls = RemoteTLS.options(identity: identity.tls, role: .client(alpn: RemoteTLS.sessionALPN),
                                    verify: { $0 == hostFingerprint }, queue: queue)
        let parameters = RemoteTLS.parameters(tls: tls, dialing: true)
        parameters.requiredInterfaceType = .loopback
        connection = NWConnection(host: "127.0.0.1", port: port, using: parameters)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let metadata = self.connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata
                let versionOK = metadata.map {
                    sec_protocol_metadata_get_negotiated_tls_protocol_version($0.securityProtocolMetadata) == .TLSv13
                } ?? false
                let pinOK = RemoteTLS.peerFingerprint(self.connection) == hostFingerprint &&
                    RemoteTLS.negotiatedALPN(self.connection) == RemoteTLS.sessionALPN
                self.lock.lock()
                let first = !self.readyValue
                self.readyValue = true
                self.tls13 = versionOK
                self.pinned = pinOK
                self.lock.unlock()
                if first { self.header() }
            case .waiting(let error), .failed(let error): self.note(error)
            default: break
            }
        }
    }

    var ready: Bool { lock.lock(); defer { lock.unlock() }; return readyValue && tls13 && pinned }
    var rejectionObserved: Bool {
        lock.lock(); defer { lock.unlock() }
        return !cancelledLocally && (ended || !errors.isEmpty)
    }
    var messages: [StreamMessage] { lock.lock(); defer { lock.unlock() }; return received }
    var catalogs: [WindowList] {
        messages.filter { $0.kind == .windowList }.compactMap { Wire.decode(WindowList.self, from: $0.payload) }
    }
    var frameEpochs: [UUID] {
        messages.filter { $0.kind == .epochFrame }.compactMap { PresentationMedia.decode($0.payload, kind: $0.kind)?.epoch }
    }
    var publicSummary: [String: Any] {
        lock.lock(); defer { lock.unlock() }
        return ["tlsReady": readyValue, "tls13": tls13, "hostPinAndALPNVerified": pinned,
                "remoteEOF": ended, "actualErrors": errors,
                "messageCount": received.count, "cancelledLocally": cancelledLocally]
    }

    func begin() { connection.start(queue: queue) }
    func hello() {
        send(.hello, Hello(appVersion: "0.5.1", build: "service-isolation", protocol: 1,
                           device: "격리 TLS 기기", sourceInput: 1, presentationInput: 1))
    }
    func send<T: Encodable>(_ kind: StreamMessageKind, _ value: T) {
        packet(kind, Wire.encode(value))
    }
    func ping(_ id: UInt8) { packet(.ping, Data([id])) }
    func hasPong(_ id: UInt8) -> Bool { messages.contains { $0.kind == .pong && $0.payload == Data([id]) } }
    func cancel() {
        lock.lock(); cancelledLocally = true; lock.unlock()
        connection.cancel()
    }
    private func note(_ error: Error) {
        lock.lock(); errors.append(String(describing: error)); lock.unlock()
    }
    private func packet(_ kind: StreamMessageKind, _ payload: Data) {
        let message = StreamMessage(kind: kind, timestamp: 0, isKeyframe: false, payload: payload)
        connection.send(content: message.serialized(), completion: .contentProcessed { [weak self] error in
            if let error { self?.note(error) }
        })
    }
    private func header() {
        connection.receive(minimumIncompleteLength: StreamMessage.headerLength,
                           maximumLength: StreamMessage.headerLength) { [weak self] data, _, complete, error in
            guard let self else { return }
            guard let data, let header = StreamMessage.parseHeader(data),
                  header.payloadLength <= StreamMessage.maxFramePayload else {
                if let error { self.note(error) }
                if complete { self.lock.lock(); self.ended = true; self.lock.unlock() }
                return
            }
            self.payload(header)
        }
    }
    private func payload(_ header: StreamHeader) {
        func accept(_ data: Data) {
            lock.lock()
            guard received.count < 2048 else {
                errors.append("격리 수신 상한 초과")
                lock.unlock()
                connection.cancel()
                return
            }
            received.append(StreamMessage(kind: header.kind, timestamp: header.timestamp,
                                          isKeyframe: header.isKeyframe, payload: data))
            lock.unlock()
            self.header()
        }
        if header.payloadLength == 0 { accept(Data()); return }
        connection.receive(minimumIncompleteLength: header.payloadLength,
                           maximumLength: header.payloadLength) { [weak self] data, _, complete, error in
            guard let data, data.count == header.payloadLength else {
                if let error { self?.note(error) }
                if complete, let self { self.lock.lock(); self.ended = true; self.lock.unlock() }
                return
            }
            accept(data)
        }
    }

    func hevc(epoch: UUID) -> (frames: Int, bytes: Int, sets: Int, valid: Bool) {
        let snapshot = messages
        let sets = snapshot.filter { $0.kind == .epochParameterSets }.compactMap {
            PresentationMedia.decode($0.payload, kind: $0.kind)
        }.filter { $0.epoch == epoch }.compactMap { ParameterSets(encoded: $0.media) }
        let frames = snapshot.filter { $0.kind == .epochFrame }.compactMap { message -> (Data, Bool)? in
            guard let payload = PresentationMedia.decode(message.payload, kind: message.kind), payload.epoch == epoch else { return nil }
            return (payload.media, message.isKeyframe)
        }
        let valid = sets.last.map { ps in
            !frames.isEmpty && frames.contains(where: { $0.1 }) && frames.allSatisfy {
                PresentationMedia.validFrame($0.0, nalLength: ps.nalUnitHeaderLength, keyframe: $0.1)
            }
        } ?? false
        return (frames.count, frames.reduce(0) { $0 + $1.0.count }, sets.count, valid)
    }
}

@MainActor
final class ServiceIsolation {
    let host: StreamCoordinator
    let remote: RemoteServer
    let identity: HostIdentity
    let device: RemoteIdentity
    let unknown: RemoteIdentity
    private var clients: [TLSClient] = []
    private var drivers: [EncodedContractCapture] = []
    private var listenerOff = false
    private var port: Int?
    private var dryEvents = 0
    private var checks: [String] = []
    private var epochs: [String: String] = [:]
    private var media: [String: [String: Any]] = [:]
    private var untrustedEvidence: [String: Any] = [:]
    private var sentryValidSourceChangeAfterRecovery = false
    private(set) var cleanupVerified = false

    init() throws {
        guard let hostKey = RemoteKey.generate(), let deviceKey = RemoteKey.generate(),
              let unknownKey = RemoteKey.generate(),
              let identity = HostIdentity(privateKey: hostKey, recognitionKey: try MemoryIdentityStore.randomBytes(32)),
              let device = RemoteIdentity(privateKey: deviceKey), let unknown = RemoteIdentity(privateKey: unknownKey) else {
            throw IsolationFailure.failed("임시 메모리 TLS 정체성 생성 실패")
        }
        self.identity = identity; self.device = device; self.unknown = unknown
        host = try StreamCoordinator(config: .standard, synthetic: true, appKitLoop: false)
        try require(host.server.isTestHost && host.server.loopbackOnly && host.injector.dryRun, "격리와 dry input 필수")
        let trust = TrustBox()
        trust.update {
            $0.paired = [device.fingerprint: "격리 TLS 기기"]
            $0.requirePairing = true
            $0.remoteAccess = true
            $0.internetAccess = false
        }
        remote = RemoteServer(server: host.server, identity: identity, trust: trust)
        remote.onListener = { [weak self] state in
            Task { @MainActor in
                if case .listening(let port) = state { self?.port = port }
                if case .off = state { self?.listenerOff = true }
            }
        }
        Stats.shared.onTick = { [weak self] counters in
            Task { @MainActor in self?.dryEvents += counters["in.dry", default: 0] }
        }
    }

    private func check(_ condition: Bool, _ label: String) throws {
        try require(condition, label)
        checks.append(label)
    }
    private func count() async -> Int {
        await withCheckedContinuation { done in
            host.server.queue.async { [host] in done.resume(returning: host.server.remoteSessionCount) }
        }
    }
    private func connect() async throws -> TLSClient {
        guard let port else { throw IsolationFailure.failed("TLS listener 미준비") }
        let client = try TLSClient(port: port, identity: device, hostFingerprint: identity.fingerprint)
        clients.append(client)
        client.begin()
        try await waitFor("TLS1.3·SPKI·ALPN") { client.ready }
        client.hello()
        try await waitFor("hello·peer catalog") { client.catalogs.last?.independentStreams == 1 }
        return client
    }
    private func remember(_ client: TLSClient, epoch: VideoEpoch, label: String) throws {
        let value = client.hevc(epoch: epoch.id)
        try check(value.valid && value.frames > 0 && value.bytes > 0 && value.sets > 0, "\(label) 실제 HEVC·parameter sets")
        epochs[label] = epoch.id.uuidString
        media[label] = ["epoch": epoch.id.uuidString, "generation": epoch.generation,
                        "frames": value.frames, "bytes": value.bytes, "parameterSetMessages": value.sets]
    }

    func run() async throws {
        DispatchQueue.main.async { Stats.shared.startPrinting() }
        host.startPeerContract { [weak self] in
            let driver = EncodedContractCapture()
            self?.drivers.append(driver)
            return driver
        }
        try await waitFor("home loopback 시작") { self.host.server.port != nil }
        host.server.stopHomeListener()
        try await waitFor("home listener 정지") { self.host.server.port == nil }
        remote.set(wanted: true, port: 0)
        try await waitFor("remote TLS 임시 listener") { self.port != nil }
        let a = try await connect(), b = try await connect()
        try await waitFor("두 remote peer admission") { await self.count() == 2 }
        try check(a.catalogs.last?.sourceSelectionEffects == 0 && b.catalogs.last?.sourceSelectionEffects == 0, "선택은 관측 전용")
        a.send(.selectSource, SourceRequest(source: .window(10), origin: .human))
        b.send(.selectSource, SourceRequest(source: .window(20), origin: .human))
        try await waitFor("서로 다른 source와 프레임") {
            guard let ea = a.catalogs.last?.videoEpoch, let eb = b.catalogs.last?.videoEpoch else { return false }
            return a.catalogs.last?.active == .window(10) && b.catalogs.last?.active == .window(20) &&
                a.hevc(epoch: ea.id).valid && b.hevc(epoch: eb.id).valid
        }
        let ea = a.catalogs.last!.videoEpoch!, eb = b.catalogs.last!.videoEpoch!
        try check(ea.id != eb.id && ea.generation != eb.generation, "peer별 독립 epoch·generation")
        try check(a.frameEpochs.allSatisfy { $0 == ea.id } && b.frameEpochs.allSatisfy { $0 == eb.id }, "프레임은 자기 peer epoch만 전달")
        try remember(a, epoch: ea, label: "A"); try remember(b, epoch: eb, label: "B")
        a.send(.input, SourceInput(event: .text("A"), generation: ea.generation, videoEpoch: ea.id))
        b.send(.input, SourceInput(event: .text("B"), generation: eb.generation, videoEpoch: eb.id))
        try await waitFor("정상 dry input 두 건") { self.host.contractPeerInputs.count == 2 }
        try check(Set(host.contractPeerInputs) == Set([.window(10), .window(20)]), "입력은 요청 peer source 사용")

        let invalid = try TLSClient(port: port!, identity: unknown, hostFingerprint: identity.fingerprint)
        clients.append(invalid)
        invalid.begin(); invalid.hello()
        invalid.send(.selectSource, SourceRequest(source: .window(10), origin: .human))
        invalid.send(.input, SourceInput(event: .text("X"), generation: ea.generation, videoEpoch: ea.id))
        try await waitFor("미신뢰 키의 실제 오류·원격 EOF") { invalid.rejectionObserved }
        untrustedEvidence = invalid.publicSummary
        try check(invalid.messages.isEmpty && host.contractPeerInputs.count == 2, "미신뢰 키에 catalog·입력 효과 없음")
        try check(await count() == 2, "미신뢰 키가 remote slot을 차지하지 않음")
        invalid.cancel()

        let revision = a.catalogs.last!.selectionRevision, beforeFrames = a.frameEpochs.count
        a.send(.selectSource, SourceRequest(source: .window(10), origin: .human))
        try await waitFor("동일 source 재요청") { a.catalogs.last?.selectionRevision != revision && a.frameEpochs.count > beforeFrames }
        try check(a.catalogs.last?.videoEpoch == ea && b.catalogs.last?.videoEpoch == eb, "동일 source는 두 epoch 유지")
        b.send(.input, SourceInput(event: .text("F"), generation: ea.generation, videoEpoch: ea.id))
        a.send(.selectSource, SourceRequest(source: .window(11), origin: .human))
        try await waitFor("A source 교체") { a.catalogs.last?.active == .window(11) && a.catalogs.last?.videoEpoch?.id != ea.id }
        let next = a.catalogs.last!.videoEpoch!
        try await waitFor("교체 후 실제 HEVC") { a.hevc(epoch: next.id).valid }
        a.send(.input, SourceInput(event: .text("S"), generation: ea.generation, videoEpoch: ea.id))
        a.send(.input, SourceInput(event: .text("N"), generation: next.generation, videoEpoch: next.id))
        try await waitFor("새 epoch 입력") { self.host.contractPeerInputs.count >= 3 }
        try check(host.contractPeerInputs.count == 3 && host.contractPeerInputs.last == .window(11), "foreign·stale 입력 거부")
        try check(b.catalogs.last?.videoEpoch == eb && b.catalogs.last?.active == .window(20), "A 변경 중 B scope 유지")
        try remember(a, epoch: next, label: "A2")
        a.cancel()
        try await waitFor("A 해제 후 B만 유지") { await self.count() == 1 }
        let retainedFrames = b.frameEpochs.count
        b.send(.input, SourceInput(event: .text("C"), generation: eb.generation, videoEpoch: eb.id))
        try await waitFor("B 영상·입력 유지") { self.host.contractPeerInputs.count >= 4 && b.frameEpochs.count > retainedFrames }
        try check(host.contractPeerInputs.count == 4 && host.contractPeerInputs.last == .window(20) && b.catalogs.last?.videoEpoch == eb, "상대 peer 해제가 B에 영향 없음")
        let recovery = try await connect()
        recovery.send(.selectSource, SourceRequest(source: .window(11), origin: .human))
        try await waitFor("같은 임시 키의 재접속 프레임") {
            guard let epoch = recovery.catalogs.last?.videoEpoch else { return false }
            return recovery.catalogs.last?.active == .window(11) && recovery.hevc(epoch: epoch.id).valid
        }
        let restored = recovery.catalogs.last!.videoEpoch!
        try check(restored.id != next.id && restored.id != eb.id && b.catalogs.last?.videoEpoch == eb, "재접속은 새 epoch·B는 기존 epoch")
        recovery.send(.input, SourceInput(event: .text("R"), generation: restored.generation, videoEpoch: restored.id))
        try await waitFor("복구 입력") { self.host.contractPeerInputs.count >= 5 }
        try check(host.contractPeerInputs.count == 5 && host.contractPeerInputs.last == .window(11), "복구 peer 입력 범위")
        try remember(recovery, epoch: restored, label: "recovery")

        host.contractSentryProtection(verified: false)
        b.send(.input, SourceInput(event: .text("X"), generation: eb.generation, videoEpoch: eb.id))
        b.send(.selectSource, SourceRequest(source: .window(10), origin: .human)); b.ping(91)
        try await waitFor("차단 중 peer wire 생존") { b.hasPong(91) }
        try await Task.sleep(for: .milliseconds(200))
        try check(host.contractPeerInputs.count == 5 && b.catalogs.last?.active == .window(20), "실패 Sentry가 입력·source 변경 거부")
        host.contractSentryProtection(verified: true)
        b.send(.input, SourceInput(event: .text("V"), generation: eb.generation, videoEpoch: eb.id))
        try await waitFor("검증된 Sentry 뒤 입력 복구") { self.host.contractPeerInputs.count >= 6 }
        try check(host.contractPeerInputs.count == 6 && host.contractPeerInputs.last == .window(20), "보호 복구가 기존 B scope 사용")
        b.send(.selectSource, SourceRequest(source: .window(10), origin: .human))
        try await waitFor("보호 복구 뒤 같은 유효 source 요청 허용") {
            guard let epoch = b.catalogs.last?.videoEpoch else { return false }
            return b.catalogs.last?.active == .window(10) && epoch.id != eb.id && b.hevc(epoch: epoch.id).valid
        }
        try remember(b, epoch: b.catalogs.last!.videoEpoch!, label: "Bprotected")
        sentryValidSourceChangeAfterRecovery = true
        try check(sentryValidSourceChangeAfterRecovery, "같은 유효 source는 보호 실패 때 거부·복구 뒤 허용")
        try await waitFor("in.dry 통계 readback") { self.dryEvents >= 12 }
        try check(dryEvents == 12 && host.injector.dryRun, "여섯 문자 입력의 in.dry 12·OS post 없음")
        try check(drivers.allSatisfy { !$0.hung }, "실제 소프트웨어 encoder watchdog 실패 없음")
    }

    func stop() async throws {
        clients.forEach { $0.cancel() }
        remote.set(wanted: false, port: 0)
        host.server.stopHomeListener()
        for driver in drivers { await driver.stop() }
        try await waitFor("자기 TLS session·listener 정리") { await self.count() == 0 && self.listenerOff }
        try require(drivers.allSatisfy(\.stopped), "capture drain·encoder 참조 해제 실패")
        cleanupVerified = true
        Stats.shared.onTick = nil
    }

    func result(error: String?) -> [String: Any] {
        ["schema": "ccr.host-service-isolation.v1", "state": error == nil && cleanupVerified ? "passed" : "held",
         "passed": error == nil && cleanupVerified, "fullProductAccepted": false,
         "scope": "실제 loopback TLS admission·합성 HEVC·dry input; 디코딩 수용 아님",
         "error": error as Any? ?? NSNull(), "listenerPort": port as Any? ?? NSNull(),
         "hostFingerprint": identity.fingerprint.map { String(format: "%02x", $0) }.joined(),
         "deviceFingerprint": device.fingerprint.map { String(format: "%02x", $0) }.joined(),
         "unknownFingerprint": unknown.fingerprint.map { String(format: "%02x", $0) }.joined(),
         "checks": checks, "checkCount": checks.count, "epochs": epochs, "media": media,
         "logicalInputAdmissions": host.contractPeerInputs.count, "dryOSPostAttempts": dryEvents,
         "in.dry": dryEvents, "inputInjectorDryRun": host.injector.dryRun,
         "untrusted": untrustedEvidence, "clients": clients.map(\.publicSummary),
         "sentryValidSourceChangeAfterRecovery": sentryValidSourceChangeAfterRecovery,
         "encodedFrames": drivers.reduce(0) { $0 + $1.frames }, "encodedBytes": drivers.reduce(0) { $0 + $1.bytes },
         "captureStoppedAndEncoderReleased": cleanupVerified, "encoderDrainCompletionObserved": false,
         "sourceDriverFrameDecodeVerified": false, "decoderAccepted": false,
         "physicalAccepted": false, "actualHostAccepted": false,
         "productionEligible": false, "operatingSystemInputPosted": false,
         "keychainOrPairingCopied": false, "remoteAccessOrCoreBootstrapStarted": false]
    }
}

@main
struct HostServiceIsolationMain {
    @MainActor static func main() async {
        var harness: ServiceIsolation?
        var failure: String?
        do {
            let environment = ProcessInfo.processInfo.environment
            try require(environment["SILL_TEST_LOOPBACK"] == "1", "SILL_TEST_LOOPBACK=1 필수")
            for key in ["SILL_TEST_SERVICE_TYPE", "SILL_TEST_REMOTE_DIR", "SILL_TEST_ORIGIN",
                        "SILL_TEST_REMOTE_ORIGIN", "SILL_TEST_MENU_PID", "SILL_TEST_PATTERN"] {
                try require(environment[key] == nil, "허용하지 않은 시험 환경: \(key)")
            }
            try require(CommandLine.arguments.count == 1, "격리 main은 파일 경로 인자를 받지 않습니다.")
            guard let temporary = environment["TMPDIR"] else {
                throw IsolationFailure.failed("격리 runtime/tmp의 TMPDIR 필수")
            }
            let normalized = URL(fileURLWithPath: temporary).standardizedFileURL.path
            try require(normalized.hasPrefix("/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host247-service-isolation-20261210/") &&
                        normalized.hasSuffix("/runtime/tmp") &&
                        URL(fileURLWithPath: temporary).resolvingSymlinksInPath().path == normalized,
                        "TMPDIR은 격리 runtime/tmp만 허용합니다.")
            harness = try ServiceIsolation()
            try await harness!.run()
        } catch { failure = String(describing: error) }
        if let harness {
            do { try await harness.stop() }
            catch { failure = [failure, "정리 실패: \(error)"].compactMap { $0 }.joined(separator: "; ") }
        }
        let result = harness?.result(error: failure) ?? ["schema": "ccr.host-service-isolation.v1", "state": "held",
                                                        "error": failure ?? "미실행", "actualHostAccepted": false]
        do {
            let bytes = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
            FileHandle.standardOutput.write(Data("CCR_SERVICE_RESULT ".utf8) + bytes + Data([10]))
        } catch {
            FileHandle.standardError.write(Data("격리 결과 직렬화 실패: \(error)\n".utf8))
            exit(2)
        }
        exit(failure == nil && harness?.cleanupVerified == true ? 0 : 1)
    }
}

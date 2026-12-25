import StreamProtocol
import Foundation
import Darwin
import os

struct LocalAudioRelayRuntimeExpectation {
    let python: String
    let router: String
    var port: Int = 17648
}

enum AudioForwardingEvidenceOperation: String, Encodable {
    case attach, renew, detach
}

enum LocalAudioRelayJSON {
    static let limit = 16_384

    static func validate(_ data: Data) throws {
        guard !data.isEmpty, data.count < limit, !data.starts(with: [0xEF, 0xBB, 0xBF]),
              String(data: data, encoding: .utf8) != nil,
              try JSONSerialization.jsonObject(with: data) is [String: Any] else { throw Failure.invalid }
        var scan = Scanner(bytes: Array(data))
        try scan.value(depth: 0)
        scan.space()
        guard scan.offset == scan.bytes.count else { throw Failure.invalid }
    }

    enum Failure: Error { case invalid }

    private struct Scanner {
        let bytes: [UInt8]
        var offset = 0

        mutating func space() {
            while offset < bytes.count, [9, 10, 13, 32].contains(bytes[offset]) { offset += 1 }
        }

        mutating func string() throws -> String {
            let start = offset
            offset += 1
            while offset < bytes.count {
                if bytes[offset] == 34 {
                    offset += 1
                    return try JSONDecoder().decode(String.self, from: Data(bytes[start..<offset]))
                }
                offset += bytes[offset] == 92 ? 2 : 1
            }
            throw Failure.invalid
        }

        mutating func value(depth: Int) throws {
            space()
            guard depth < 64, offset < bytes.count else { throw Failure.invalid }
            switch bytes[offset] {
            case 34: _ = try string()
            case 123:
                offset += 1
                space()
                var keys = Set<String>()
                if offset < bytes.count, bytes[offset] == 125 { offset += 1; return }
                while offset < bytes.count {
                    space()
                    guard bytes[offset] == 34, keys.insert(try string()).inserted else { throw Failure.invalid }
                    space()
                    guard bytes[offset] == 58 else { throw Failure.invalid }
                    offset += 1
                    try value(depth: depth + 1)
                    space()
                    if bytes[offset] == 125 { offset += 1; return }
                    guard bytes[offset] == 44 else { throw Failure.invalid }
                    offset += 1
                }
                throw Failure.invalid
            case 91:
                offset += 1
                space()
                if offset < bytes.count, bytes[offset] == 93 { offset += 1; return }
                while offset < bytes.count {
                    try value(depth: depth + 1)
                    space()
                    if bytes[offset] == 93 { offset += 1; return }
                    guard bytes[offset] == 44 else { throw Failure.invalid }
                    offset += 1
                }
                throw Failure.invalid
            default:
                while offset < bytes.count, ![9, 10, 13, 32, 44, 93, 125].contains(bytes[offset]) { offset += 1 }
            }
        }
    }
}

@MainActor
final class LocalAudioRelay {
    private enum State: Equatable { case idle, bootstrapping, checkingRuntime(UUID), connected(UUID), closed }
    private struct Empty: Codable {}
    private struct Inspection: Encodable { let operationId: UUID }
    private struct Runtime: Decodable {
        let runtimeVersion: Int
        let serverListening: Bool
        let address: String
        let port: Int
        let python: String
        let router: String
        let pythonArguments: [String]
        enum CodingKeys: String, CodingKey, CaseIterable {
            case runtimeVersion, serverListening, address, port, python, router, pythonArguments
        }
        init(from decoder: Decoder) throws {
            let all = try decoder.container(keyedBy: AnyKey.self)
            guard Set(all.allKeys.map(\.stringValue)) == Set(CodingKeys.allCases.map(\.rawValue)) else {
                throw LocalAudioRelayJSON.Failure.invalid
            }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            runtimeVersion = try c.decode(Int.self, forKey: .runtimeVersion)
            serverListening = try c.decode(Bool.self, forKey: .serverListening)
            address = try c.decode(String.self, forKey: .address)
            port = try c.decode(Int.self, forKey: .port)
            python = try c.decode(String.self, forKey: .python)
            router = try c.decode(String.self, forKey: .router)
            pythonArguments = try c.decode([String].self, forKey: .pythonArguments)
        }
    }
    private struct Bootstrap: Decodable {
        let participantId: LocalAudioParticipantID
        let capabilities: [String]
        enum CodingKeys: String, CodingKey, CaseIterable { case participantId, capabilities }
        init(from decoder: Decoder) throws {
            let all = try decoder.container(keyedBy: AnyKey.self)
            guard Set(all.allKeys.map(\.stringValue)) == Set(CodingKeys.allCases.map(\.rawValue)) else {
                throw LocalAudioRelayJSON.Failure.invalid
            }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            participantId = try c.decode(LocalAudioParticipantID.self, forKey: .participantId)
            capabilities = try c.decode([String].self, forKey: .capabilities)
        }
    }
    private struct AnyKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }
    private struct Request<Payload: Encodable>: Encodable {
        let schemaVersion = 1
        let controllerBootId: UUID
        let sequence: String
        let requestId: UUID
        let method: String
        let payload: Payload
    }
    private struct Reply<Result: Decodable>: Decodable {
        let schemaVersion: Int
        let controllerBootId: UUID
        let sequence: String
        let requestId: UUID
        let relayBootId: UUID
        let processId: Int32
        let result: Result
        enum CodingKeys: String, CodingKey, CaseIterable {
            case schemaVersion, controllerBootId, sequence, requestId, relayBootId, processId, result
        }
        init(from decoder: Decoder) throws {
            let all = try decoder.container(keyedBy: AnyKey.self)
            guard Set(all.allKeys.map(\.stringValue)) == Set(CodingKeys.allCases.map(\.rawValue)) else {
                throw LocalAudioRelayJSON.Failure.invalid
            }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
            controllerBootId = try c.decode(UUID.self, forKey: .controllerBootId)
            sequence = try c.decode(String.self, forKey: .sequence)
            requestId = try c.decode(UUID.self, forKey: .requestId)
            relayBootId = try c.decode(UUID.self, forKey: .relayBootId)
            processId = try c.decode(Int32.self, forKey: .processId)
            result = try c.decode(Result.self, forKey: .result)
        }
    }
    private struct Pending {
        let id: UUID
        let deadline: ContinuousClock.Instant
        let completion: CheckedContinuation<Data?, Never>
        let timer: Task<Void, Never>
        let trace: CallTrace
    }

    private final class CallTrace: @unchecked Sendable {
        let request: UUID
        let started = DispatchTime.now().uptimeNanoseconds
        var acquired: UInt64?
        var readAt: UInt64?
        var readHop: UInt64 = 0
        var phase = "queue"
        var sent = false
        var success = false
        var finished = false
        let io = OSAllocatedUnfairLock(initialState: (write: UInt64?.none, read: UInt64?.none))
        init(_ request: UUID) { self.request = request }

        static func milliseconds(_ end: UInt64, since start: UInt64) -> Double {
            Double(end >= start ? end - start : 0) / 1_000_000
        }
    }
    private static var rpcTracesRemaining = 64

    private func recordCall(_ method: String, _ trace: CallTrace) {
        trace.finished = true
        let end = DispatchTime.now().uptimeNanoseconds
        let total = CallTrace.milliseconds(end, since: trace.started)
        guard Self.rpcTracesRemaining > 0, !trace.success || total >= 250 else { return }
        Self.rpcTracesRemaining -= 1
        let allowed = ["bootstrap", "inspectRuntime", "fenceAndQuiesce", "inspect", "forwardingRegister",
            "forwardingBootstrap", "forwardingEvidence", "forwardingConfigure", "forwardingSnapshot", "forwardingCommit",
            "forwardingRequest", "forwardingPrepare", "forwardingDisconnect", "forwardingLocalReturn", "forwardingRevoke",
            "forwardingProviderAcquire", "forwardingProviderDispatch", "forwardingProviderCancel", "forwardingProviderRelease"]
        let safeMethod = allowed.contains(method) ? method : "other"
        let times = trace.io.withLock { $0 }
        let write = times.write
        let writeQueue = write.flatMap { write in trace.acquired.map { CallTrace.milliseconds(write, since: $0) } }
        let writeToRead = write.flatMap { write in times.read.map { CallTrace.milliseconds($0, since: write) } }
        HostLog.shared.append("audio.trace relayRPC method=\(safeMethod) request=\(trace.request) startedNs=\(trace.started) endedNs=\(end) totalMs=\(total) queueMs=\(CallTrace.milliseconds(trace.acquired ?? end, since: trace.started)) acquiredToWriteMs=\(writeQueue.map(String.init(describing:)) ?? "unobserved") writeToReadMs=\(writeToRead.map(String.init(describing:)) ?? "unobserved") readNs=\(times.read.map(String.init) ?? "unobserved") readHopMs=\(trace.readAt == nil ? "unobserved" : String(describing: Double(trace.readHop) / 1_000_000)) phase=\(trace.phase) sent=\(trace.sent) success=\(trace.success)")
    }
    private struct Waiting {
        let id: UUID
        let deadline: ContinuousClock.Instant
        let completion: CheckedContinuation<Bool, Never>
        let timer: Task<Void, Never>
        let trace: CallTrace
    }

    private let participants: LocalAudioParticipantRegistry
    private let process: Process
    /// Reads the whole runtime, which takes seconds on a busy Mac, so it never runs on the main thread. What it
    /// guards is read again after each wait: the relay can be lost meanwhile.
    private let validateLaunch: @Sendable () async -> Bool
    private let packagedRuntime: LocalAudioRelayRuntimeExpectation?
    private let forwarding: Bool
    private let input = Pipe()
    private let output = Pipe()
    private let writer = DispatchQueue(label: "ccr.audio-relay.control.write")
    private nonisolated let readingTrace = OSAllocatedUnfairLock(initialState: CallTrace?.none)
    private let controllerBootId = UUID()
    private var state = State.idle
    private var buffer = Data()
    private var pending: Pending?
    private var sequence: UInt64 = 0
    private var activeCall: UUID?
    private var waiting: [Waiting] = []
    private var registeredBoot: UUID?

    init(participants: LocalAudioParticipantRegistry, process: Process,
         packagedRuntime: LocalAudioRelayRuntimeExpectation? = nil, forwarding: Bool = false,
         validateLaunch: @escaping @Sendable () async -> Bool) {
        self.participants = participants
        self.process = process
        self.validateLaunch = validateLaunch
        self.packagedRuntime = packagedRuntime
        self.forwarding = forwarding
    }

    func start() async -> Bool {
        guard case .idle = state, !forwarding || packagedRuntime != nil,
              await validateLaunch(), case .idle = state, !Task.isCancelled else { return false }
        state = .bootstrapping
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.standardError
        process.terminationHandler = { [weak self] _ in Task { @MainActor in self?.lost() } }
        do { try process.run() } catch { lost(); return false }
        try? input.fileHandleForReading.close()
        try? output.fileHandleForWriting.close()
        guard await validateLaunch(), case .bootstrapping = state, !Task.isCancelled, process.isRunning else { lost(); return false }
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            var bytes = [UInt8](repeating: 0, count: LocalAudioRelayJSON.limit + 1)
            let count = Darwin.read(handle.fileDescriptor, &bytes, bytes.count)
            if count < 0, errno == EINTR { return }
            let chunk = count > 0 ? Data(bytes.prefix(count)) : nil
            let readAt = DispatchTime.now().uptimeNanoseconds
            let trace = self?.readingTrace.withLock { $0 }
            if chunk != nil { trace?.io.withLock { $0.read = $0.read ?? readAt } }
            Task { @MainActor in
                guard let self else { return }
                if let trace {
                    trace.readAt = trace.readAt ?? readAt
                    let now = DispatchTime.now().uptimeNanoseconds
                    trace.readHop = max(trace.readHop, now >= readAt ? now - readAt : 0)
                    if trace.finished, trace.readHop >= 250_000_000, Self.rpcTracesRemaining > 0 {
                        Self.rpcTracesRemaining -= 1
                        HostLog.shared.append("audio.trace relayRead request=\(trace.request) readNs=\(readAt) mainNs=\(now) readHopMs=\(Double(trace.readHop) / 1_000_000) phase=afterCompletion")
                    }
                    if self.pending?.id == trace.request, let deadline = self.pending?.deadline,
                       ContinuousClock.now >= deadline { trace.phase = "receiveDeadline" }
                }
                guard let chunk, !chunk.isEmpty else { self.pending?.trace.phase = "pipeClosed"; self.lost(); return }
                self.receive(chunk)
            }
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        guard let reply: Reply<Bootstrap> = await call("bootstrap", payload: Empty(), until: deadline),
              reply.result.participantId == .relay,
              reply.result.capabilities == (["quiesce-v1", "inspect-v1"] +
                  (packagedRuntime == nil ? [] : ["runtime-v1"]) +
                  (forwarding ? ["forwarding-v1"] : [])) else { lost(); return false }
        guard case .bootstrapping = state, !Task.isCancelled, process.isRunning else { lost(); return false }
        if let expected = packagedRuntime {
            state = .checkingRuntime(reply.relayBootId)
            guard let runtime: Reply<Runtime> = await call("inspectRuntime", payload: Empty(), until: deadline),
                  runtime.result.runtimeVersion == 1, runtime.result.serverListening,
                  runtime.result.address == "127.0.0.1", runtime.result.port == expected.port,
                  runtime.result.python == expected.python, runtime.result.router == expected.router,
                  runtime.result.pythonArguments == ["-I", "-B"], await validateLaunch(),
                  !Task.isCancelled, process.isRunning else { lost(); return false }
            guard case .checkingRuntime = state else { lost(); return false }
        }
        state = .connected(reply.relayBootId)
        registeredBoot = reply.relayBootId
        participants.register(.relay, bootId: reply.relayBootId, control: .init(fenceAndQuiesce: { [weak self] request in
            guard let self else { return .init(request, state: .unknown, facts: .unknown) }
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(request.budgetMilliseconds))
            guard let reply: Reply<LocalAudioParticipantReceipt> = await self.call("fenceAndQuiesce", payload: request, until: deadline) else {
                return .init(request, state: .unknown, facts: .unknown)
            }
            let conflict = reply.result.matches(request) && reply.result.state == .blocked &&
                reply.result.facts == .unknown && reply.result.reason == "audio_preparation_conflict"
            guard reply.result.proves(request) || conflict else {
                self.lost()
                return .init(request, state: .unknown, facts: .unknown)
            }
            return reply.result
        }, inspect: { [weak self] operationId in
            guard let self else { return nil }
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            guard let reply: Reply<LocalAudioParticipantReceipt?> = await self.call("inspect", payload: Inspection(operationId: operationId), until: deadline) else {
                return nil
            }
            return reply.result
        }, supportsForwarding: forwarding, forwardingPrepare: { [weak self] preparation in
            guard let self else { return nil }
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(preparation.request.budgetMilliseconds))
            let result = await self.forwardingPrepare(preparation, until: deadline, admission: { [weak self] in
                self?.participants.requestIsCurrent(preparation.request) == true
            })
            guard case .accepted(let receipt) = result else { return nil }
            return receipt
        }))
        if case .connected = state, participants.snapshot.boots[.relay] == reply.relayBootId { return true }
        if participants.snapshot.boots[.relay] == reply.relayBootId { participants.unregister(.relay) }
        lost()
        return false
    }

    func forwardingRegister(_ peer: AudioForwardingPairedDevice) async -> AudioForwardingResult<AudioForwardingCredential>? {
        struct Registration: Encodable { let pairedDeviceId: AudioForwardingDeviceID; let pairingGeneration: UUID }
        let result: AudioForwardingResult<AudioForwardingCredential>? = await forwardingCall("forwardingRegister",
            payload: Registration(pairedDeviceId: peer.id, pairingGeneration: peer.pairingGeneration))
        if case .accepted(let credential) = result,
           credential.pairedDeviceId != peer.id || credential.pairingGeneration != peer.pairingGeneration {
            lost(); return nil
        }
        return result
    }

    func forwardingBootstrap(peer: AudioForwardingPairedDevice,
                             admission: (@MainActor () -> Bool)? = nil) async -> AudioForwardingResult<AudioForwardingBootstrap>? {
        struct Registration: Encodable { let pairedDeviceId: AudioForwardingDeviceID; let pairingGeneration: UUID }
        let membership = participants.snapshot
        guard case .connected(let boot) = state, registeredBoot == boot, membership.boots[.relay] == boot else { return nil }
        let result: AudioForwardingResult<AudioForwardingBootstrap>? = await forwardingCall("forwardingBootstrap",
            payload: Registration(pairedDeviceId: peer.id, pairingGeneration: peer.pairingGeneration),
            admission: { [weak self] in
                guard let self, admission?() != false, case .connected(let currentBoot) = self.state,
                      currentBoot == boot, self.registeredBoot == boot, self.participants.snapshot == membership else { return false }
                return true
            })
        guard admission?() != false, !Task.isCancelled, case .connected(let currentBoot) = state,
              currentBoot == boot, registeredBoot == boot, participants.snapshot == membership else { return nil }
        if case .accepted(let bootstrap) = result,
           bootstrap.credential.pairedDeviceId != peer.id || bootstrap.credential.pairingGeneration != peer.pairingGeneration {
            lost(); return nil
        }
        return result
    }

    func forwardingEvidence(peer: AudioForwardingPairedDevice, connectionID: UUID,
                            operation: AudioForwardingEvidenceOperation,
                            admission: (@MainActor () -> Bool)? = nil,
                            onSubmission: (@MainActor () -> Void)? = nil) async -> AudioForwardingResult<AudioForwardingSnapshot>? {
        struct Evidence: Encodable {
            let pairedDeviceId: AudioForwardingDeviceID
            let pairingGeneration: UUID
            let connectionId: UUID
            let operation: AudioForwardingEvidenceOperation
        }
        let membership = participants.snapshot
        guard case .connected(let boot) = state, registeredBoot == boot, membership.boots[.relay] == boot else { return nil }
        let result: AudioForwardingResult<AudioForwardingSnapshot>? = await forwardingCall("forwardingEvidence",
            payload: Evidence(pairedDeviceId: peer.id, pairingGeneration: peer.pairingGeneration,
                connectionId: connectionID, operation: operation), admission: { [weak self] in
                guard let self, admission?() != false, case .connected(let currentBoot) = self.state,
                      currentBoot == boot, self.registeredBoot == boot, self.participants.snapshot == membership else { return false }
                onSubmission?()
                return true
            })
        guard admission?() != false, !Task.isCancelled, case .connected(let currentBoot) = state,
              currentBoot == boot, registeredBoot == boot, participants.snapshot == membership else { return nil }
        return result
    }

    func forwardingConfigure(privacyGeneration: UUID,
                             admission: (@MainActor () -> Bool)? = nil) async -> AudioForwardingResult<AudioForwardingSnapshot>? {
        let membership = participants.snapshot
        guard admission?() != false, !Task.isCancelled,
              let configuration = try? AudioForwardingConfiguration(controllerBootId: controllerBootId,
            privacyGeneration: privacyGeneration, membership: membership) else { return nil }
        let result: AudioForwardingResult<AudioForwardingSnapshot>? = await forwardingCall("forwardingConfigure",
            payload: configuration, admission: admission)
        guard participants.matches(membership) else { lost(); return nil }
        guard admission?() != false, !Task.isCancelled else { return nil }
        return result
    }

    func forwardingSnapshot() async -> AudioForwardingResult<AudioForwardingSnapshot>? {
        await forwardingCall("forwardingSnapshot", payload: Empty())
    }

    func forwardingConfiguration(privacyGeneration: UUID) -> AudioForwardingConfiguration? {
        guard forwarding, case .connected(let boot) = state, registeredBoot == boot, process.isRunning,
              participants.snapshot.boots[.relay] == boot else { return nil }
        return try? AudioForwardingConfiguration(controllerBootId: controllerBootId,
            privacyGeneration: privacyGeneration, membership: participants.snapshot)
    }

    func forwardingCommit(_ commit: AudioForwardingCoordinator.Commit) async -> AudioForwardingResult<AudioForwardingSnapshot>? {
        let membership = participants.snapshot
        guard forwardingConfiguration(privacyGeneration: commit.configuration.privacyGeneration) == commit.configuration,
              commit.receipts.count == LocalAudioParticipantID.allCases.count,
              Set(commit.receipts.map(\.participantId)) == Set(LocalAudioParticipantID.allCases),
              commit.receipts.allSatisfy({ receipt in
                  guard let boot = membership.boots[receipt.participantId] else { return false }
                  return receipt.proves(LocalAudioParticipantRequest(schemaVersion: 1, operationId: commit.operationId,
                      privacyGeneration: commit.configuration.privacyGeneration, registryRevision: String(membership.revision),
                      participantId: receipt.participantId, bootId: boot, budgetMilliseconds: 5000))
              }) else { return nil }
        let result: AudioForwardingResult<AudioForwardingSnapshot>? = await forwardingCall("forwardingCommit", payload: commit,
            admission: { [weak self] in
                let admitted = commit.claimSubmission()
                return admitted && self?.forwardingConfiguration(privacyGeneration: commit.configuration.privacyGeneration) == commit.configuration
            })
        guard participants.matches(membership),
              forwardingConfiguration(privacyGeneration: commit.configuration.privacyGeneration) == commit.configuration else { return nil }
        return result
    }

    func forwardingInspect(_ binding: AudioForwardingBinding, until deadline: ContinuousClock.Instant) async -> LocalAudioParticipantReceipt? {
        let membership = participants.snapshot
        guard forwardingConfiguration(privacyGeneration: binding.configuration.privacyGeneration) == binding.configuration,
              let expected = binding.participantRequest(for: .relay, budgetMilliseconds: 5000) else { return nil }
        let response: Reply<LocalAudioParticipantReceipt?>? = await call("inspect", payload: Inspection(operationId: binding.operationId),
            until: min(deadline, ContinuousClock.now.advanced(by: .seconds(3))), admission: { [weak self] in
                self?.forwardingConfiguration(privacyGeneration: binding.configuration.privacyGeneration) == binding.configuration
            })
        guard participants.matches(membership),
              forwardingConfiguration(privacyGeneration: binding.configuration.privacyGeneration) == binding.configuration,
              let receipt = response?.result, receipt.proves(expected) else { return nil }
        return receipt
    }

    func forwardingRequest(_ intent: AudioForwardingIntentRequest, peer: AudioForwardingPairedDevice,
                           credential: AudioForwardingCredential,
                           admission: (@MainActor () -> Bool)? = nil) async -> AudioForwardingResult<AudioForwardingSnapshot>? {
        struct Submission: Encodable {
            let pairedDeviceId: AudioForwardingDeviceID
            let credential: String
            let intent: AudioForwardingIntentRequest
        }
        guard intent.transportKind == .native, intent.pairedDeviceId == peer.id,
              credential.pairedDeviceId == peer.id, credential.pairingGeneration == peer.pairingGeneration else { return nil }
        let membership = participants.snapshot
        guard case .connected(let boot) = state, registeredBoot == boot, membership.boots[.relay] == boot else { return nil }
        let result: AudioForwardingResult<AudioForwardingSnapshot>? = await forwardingCall("forwardingRequest",
            payload: Submission(pairedDeviceId: peer.id, credential: credential.credential, intent: intent),
            admission: { [weak self] in
                guard let self, admission?() != false, case .connected(let currentBoot) = self.state,
                      currentBoot == boot, self.registeredBoot == boot, self.participants.snapshot == membership else { return false }
                return true
            })
        guard admission?() != false, !Task.isCancelled, case .connected(let currentBoot) = state,
              currentBoot == boot, registeredBoot == boot, participants.snapshot == membership else { return nil }
        return result
    }

    func forwardingPrepare(_ binding: AudioForwardingBinding) async -> AudioForwardingResult<LocalAudioParticipantReceipt>? {
        await forwardingPrepare(binding, until: ContinuousClock.now.advanced(by: .seconds(5)))
    }

    func forwardingPrepare(_ binding: AudioForwardingBinding, until deadline: ContinuousClock.Instant) async -> AudioForwardingResult<LocalAudioParticipantReceipt>? {
        guard forwardingConfiguration(privacyGeneration: binding.configuration.privacyGeneration) == binding.configuration,
              let request = binding.participantRequest(for: .relay, budgetMilliseconds: 5000) else { return nil }
        return await forwardingPrepare(.init(intentGeneration: binding.intentGeneration,
            bindingEpoch: binding.bindingEpoch, request: request), until: deadline)
    }

    private func forwardingPrepare(_ preparation: LocalAudioParticipantRegistry.ForwardingPreparation,
                                   until deadline: ContinuousClock.Instant,
                                   admission: (@MainActor () -> Bool)? = nil) async -> AudioForwardingResult<LocalAudioParticipantReceipt>? {
        struct Preparation: Encodable { let intentGeneration: UUID; let bindingEpoch: UUID }
        let now = ContinuousClock.now
        let deadline = min(deadline, now.advanced(by: .seconds(5)))
        guard !Task.isCancelled, now < deadline else { return nil }
        let membership = participants.snapshot
        let expected = preparation.request
        guard forwarding, case .connected(let boot) = state,
              expected.isValid, expected.participantId == .relay,
              expected.registryRevision == String(membership.revision), membership.boots[.relay] == boot,
              expected.bootId == boot else { return nil }
        let result: AudioForwardingResult<LocalAudioParticipantReceipt>? = await forwardingCall("forwardingPrepare",
            payload: Preparation(intentGeneration: preparation.intentGeneration, bindingEpoch: preparation.bindingEpoch),
            until: deadline, admission: admission)
        guard case .connected(let currentBoot) = state, currentBoot == boot else { return nil }
        guard participants.matches(membership) else { lost(); return nil }
        if case .accepted(let receipt) = result, !receipt.proves(expected) { lost(); return nil }
        return result
    }

    func forwardingDisconnect(_ binding: AudioForwardingBinding) async -> AudioForwardingResult<AudioForwardingSnapshot>? {
        struct Disconnection: Encodable { let bindingEpoch: UUID }
        return await forwardingCall("forwardingDisconnect", payload: Disconnection(bindingEpoch: binding.bindingEpoch))
    }

    func waitUntilExited(until deadline: ContinuousClock.Instant) async -> Bool {
        while process.isRunning, ContinuousClock.now < deadline, !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(10)) } catch { return false }
        }
        return !process.isRunning
    }

    func forwardingLocalReturn(expectedRevision: AudioForwardingRevision,
                               admission: @escaping @MainActor () -> Bool) async -> AudioForwardingResult<AudioForwardingSnapshot>? {
        struct Return: Encodable { let expectedRevision: AudioForwardingRevision }
        return await forwardingCall("forwardingLocalReturn", payload: Return(expectedRevision: expectedRevision),
                                    admission: admission)
    }

    func forwardingRevoke(_ peer: AudioForwardingPairedDevice) async -> AudioForwardingResult<AudioForwardingSnapshot>? {
        struct Revocation: Encodable { let pairedDeviceId: AudioForwardingDeviceID }
        return await forwardingCall("forwardingRevoke", payload: Revocation(pairedDeviceId: peer.id))
    }

    func providerAcquire(_ request: ProviderCallRequest, challenge: ProviderCallChallenge,
                         challengeStartedAt: TimeInterval, snapshot: AudioForwardingSnapshot, peer: AudioForwardingPairedDevice,
                         credential: AudioForwardingCredential,
                         admission: @escaping @MainActor () -> Bool) async -> ProviderCallAcquisition {
        struct Acquire: Encodable {
            let pairedDeviceId: AudioForwardingDeviceID
            let credential: String
            let request: ProviderCallRequest
            let targetHash: String
            let intentGeneration: UUID
            let bindingEpoch: UUID
        }
        do { try challenge.validate(request) } catch { return .unavailable }
        let targetHash = challenge.targetHash
        let membership = participants.snapshot
        let now = ProcessInfo.processInfo.systemUptime
        guard challengeStartedAt.isFinite, challengeStartedAt >= 0, challengeStartedAt <= now,
              now < challengeStartedAt + Double(challenge.remainingMilliseconds) / 1000,
              request.pairedDeviceId == peer.id, credential.pairedDeviceId == peer.id,
              credential.pairingGeneration == peer.pairingGeneration, request.matches(snapshot),
              let intent = snapshot.intent, let binding = snapshot.binding,
              case .connected(let boot) = state, registeredBoot == boot,
              membership.boots[.relay] == boot, process.isRunning,
              targetHash.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
              !Task.isCancelled, admission() else { return .unavailable }
        let pid = process.processIdentifier
        let current = { [weak self] in
            guard let self, !Task.isCancelled, admission(), self.process.isRunning,
                  self.process.processIdentifier == pid, case .connected(let actual) = self.state,
                  actual == boot, self.registeredBoot == boot, self.participants.snapshot == membership else { return false }
            return true
        }
        let sentAt = ProcessInfo.processInfo.systemUptime
        let result: AudioForwardingResult<ProviderCallScope>? = await forwardingCall("forwardingProviderAcquire",
            payload: Acquire(pairedDeviceId: peer.id, credential: credential.credential,
                request: request, targetHash: targetHash, intentGeneration: intent.intentGeneration,
                bindingEpoch: binding.bindingEpoch), admission: current)
        guard case .accepted(let scope) = result else {
            if case .refused(let code, _) = result, current() { return .refused(code) }
            return .unavailable
        }
        guard scope.requestId == request.requestId else { return .unavailable }
        let record = ProviderCallPrepared(relay: self, request: request, targetHash: targetHash,
            scope: scope, challenge: challenge, peer: peer, credential: credential, boot: boot, pid: pid, membership: membership,
            deadline: min(challengeStartedAt + Double(challenge.remainingMilliseconds) / 1000,
                          sentAt + Double(scope.remainingMilliseconds) / 1000), admission: admission)
        guard current() else { await providerCancel(record); return .unavailable }
        guard scope.state == .prepared else { return .recorded(scope) }
        guard providerSameSnapshot(scope.snapshot, snapshot), record.isCurrent else {
            await providerCancel(record); return .unavailable
        }
        return .prepared(record)
    }

    struct ProviderAuthorityIdentity: Equatable {
        let boot: UUID
        let pid: pid_t
        let membership: LocalAudioParticipantRegistry.Snapshot
    }
    var providerAuthorityIdentity: ProviderAuthorityIdentity? {
        let membership = participants.snapshot
        guard forwarding, case .connected(let boot) = state, registeredBoot == boot,
              membership.boots[.relay] == boot, process.isRunning else { return nil }
        return .init(boot: boot, pid: process.processIdentifier, membership: membership)
    }

    func providerDispatch(_ record: ProviderCallPrepared) async -> ProviderCallDispatch {
        guard record.relay === self else { return .notDispatched }
        guard !record.consumed else { return .unknown }
        guard record.isCurrent else { await providerCancel(record); return .notDispatched }
        record.consumed = true
        let sentAt = ProcessInfo.processInfo.systemUptime
        let result = await withTaskCancellationHandler {
            await providerFollow("forwardingProviderDispatch", record: record,
                outcome: nil, admission: { record.isCurrent })
        } onCancel: { record.revoke() }
        guard record.isCurrent else { await providerCancel(record); return .unknown }
        guard case .accepted(let scope) = result,
              scope.requestId == record.request.requestId, scope.scopeId == record.scope.scopeId,
              scope.nodeGeneration == record.scope.nodeGeneration else { return .unknown }
        guard scope.state == .dispatchAuthorized else {
            return scope.outcome == .notDispatched ? .notDispatched : .unknown
        }
        let deadline = min(record.deadline, sentAt + Double(scope.remainingMilliseconds) / 1000)
        guard providerSameSnapshot(scope.snapshot, record.scope.snapshot), ProcessInfo.processInfo.systemUptime < deadline else {
            await providerCancel(record); return .unknown
        }
        return .approved(ProviderCallApproval(prepared: record, scope: scope, deadline: deadline))
    }

    func providerCancel(_ record: ProviderCallPrepared) async {
        guard record.relay === self else { return }
        record.revoke()
        guard record.relay === self, providerChildIsCurrent(record), record.scope.scopeId != nil else { return }
        let cleanup = Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.providerFollow("forwardingProviderCancel", record: record, outcome: nil,
                admission: { [weak self] in self?.providerChildIsCurrent(record) == true })
        }
        await cleanup.value
    }
    @discardableResult
    func providerRelease(_ approval: ProviderCallApproval, outcome: ProviderCallScope.Outcome) async -> Bool {
        let record = approval.prepared
        guard record.relay === self else { return false }
        record.revoke()
        guard providerChildIsCurrent(record) else { return false }
        let cleanup = Task { @MainActor [weak self] in
            guard let self else { return false }
            let reply = await self.providerFollow("forwardingProviderRelease", record: record, outcome: outcome,
                admission: { [weak self] in self?.providerChildIsCurrent(record) == true })
            guard self.providerChildIsCurrent(record), case .accepted(let value) = reply,
                  value.state == .recorded, value.requestId == record.request.requestId,
                  value.scopeId == record.scope.scopeId, value.nodeGeneration == record.scope.nodeGeneration,
                  value.remainingMilliseconds == 0, value.outcome == outcome else { return false }
            return true
        }
        return await cleanup.value
    }
    fileprivate func providerChildIsCurrent(_ record: ProviderCallPrepared) -> Bool {
        guard record.relay === self, process.isRunning, process.processIdentifier == record.pid,
              case .connected(let boot) = state, boot == record.boot, registeredBoot == boot,
              participants.snapshot == record.membership else { return false }
        return true
    }
    private func providerFollow(_ method: String, record: ProviderCallPrepared, outcome: ProviderCallScope.Outcome?,
                                admission: @escaping @MainActor () -> Bool) async -> AudioForwardingResult<ProviderCallScope>? {
        struct Follow: Encodable {
            let pairedDeviceId: AudioForwardingDeviceID
            let credential: String
            let requestId: UUID
            let scopeId: UUID
            let nodeGeneration: UUID
            let expectedLeaseRevision: AudioForwardingRevision
            let targetHash: String
            let outcome: ProviderCallScope.Outcome?
            enum CodingKeys: String, CodingKey {
                case pairedDeviceId, credential, requestId, scopeId, nodeGeneration, expectedLeaseRevision, targetHash, outcome
            }
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(pairedDeviceId, forKey: .pairedDeviceId)
                try c.encode(credential, forKey: .credential)
                try c.encode(requestId, forKey: .requestId)
                try c.encode(scopeId, forKey: .scopeId)
                try c.encode(nodeGeneration, forKey: .nodeGeneration)
                try c.encode(expectedLeaseRevision, forKey: .expectedLeaseRevision)
                try c.encode(targetHash, forKey: .targetHash)
                try c.encodeIfPresent(outcome, forKey: .outcome)
            }
        }
        guard let scopeId = record.scope.scopeId, providerChildIsCurrent(record), admission() else { return nil }
        return await forwardingCall(method, payload: Follow(pairedDeviceId: record.peer.id,
            credential: record.credential.credential, requestId: record.request.requestId, scopeId: scopeId,
            nodeGeneration: record.scope.nodeGeneration, expectedLeaseRevision: record.request.expectedLeaseRevision,
            targetHash: record.targetHash, outcome: outcome), admission: admission)
    }

    private func forwardingCall<Payload: Encodable, Result: Decodable>(_ method: String,
        payload: Payload, until deadline: ContinuousClock.Instant? = nil,
        admission: (@MainActor () -> Bool)? = nil) async -> AudioForwardingResult<Result>? {
        guard forwarding, case .connected = state else { return nil }
        let reply: Reply<AudioForwardingResult<Result>>? = await call(method, payload: payload,
            until: deadline ?? ContinuousClock.now.advanced(by: .seconds(3)), admission: admission)
        return reply?.result
    }

    private func acquireCall(_ id: UUID, until deadline: ContinuousClock.Instant, trace: CallTrace) async -> Bool {
        guard !Task.isCancelled, ContinuousClock.now < deadline else { return false }
        if case .closed = state { return false }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { completion in
                if activeCall == nil {
                    activeCall = id
                    trace.acquired = DispatchTime.now().uptimeNanoseconds
                    completion.resume(returning: true)
                } else {
                    let timer = Task { [weak self] in
                        try? await ContinuousClock().sleep(until: deadline)
                        if !Task.isCancelled { self?.removeWaiting(id) }
                    }
                    waiting.append(Waiting(id: id, deadline: deadline, completion: completion, timer: timer, trace: trace))
                }
            }
        } onCancel: { [weak self] in Task { @MainActor in self?.removeWaiting(id) } }
    }

    private func removeWaiting(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        let removed = waiting.remove(at: index)
        removed.timer.cancel()
        removed.completion.resume(returning: false)
    }

    private func releaseCall(_ id: UUID) {
        guard activeCall == id else { return }
        activeCall = nil
        while !waiting.isEmpty {
            let next = waiting.removeFirst()
            next.timer.cancel()
            if ContinuousClock.now >= next.deadline {
                next.completion.resume(returning: false)
            } else {
                activeCall = next.id
                next.trace.acquired = DispatchTime.now().uptimeNanoseconds
                next.completion.resume(returning: true)
                return
            }
        }
    }

    private func call<Payload: Encodable, Result: Decodable>(_ method: String, payload: Payload,
        until deadline: ContinuousClock.Instant, admission: (@MainActor () -> Bool)? = nil) async -> Reply<Result>? {
        let requestId = UUID()
        let trace = CallTrace(requestId)
        defer { recordCall(method, trace) }
        guard await acquireCall(requestId, until: deadline, trace: trace) else {
            trace.phase = Task.isCancelled ? "queueCancelled" : ContinuousClock.now >= deadline ? "queueDeadline" : "queueClosed"
            return nil
        }
        trace.phase = "acquired"
        defer { releaseCall(requestId) }
        guard !Task.isCancelled, ContinuousClock.now < deadline else {
            trace.phase = Task.isCancelled ? "acquiredCancelled" : "acquiredDeadline"
            return nil
        }
        guard sequence < UInt64.max, process.isRunning else {
            trace.phase = "processOrSequence"
            lost(); return nil
        }
        let expectedState = state
        let expectedProcessId = process.processIdentifier
        let expectedBoot: UUID?
        trace.phase = "state"
        switch state {
        case .bootstrapping: guard method == "bootstrap" else { lost(); return nil }; expectedBoot = nil
        case .checkingRuntime(let boot): guard method == "inspectRuntime" else { lost(); return nil }; expectedBoot = boot
        case .connected(let boot): expectedBoot = boot
        case .idle, .closed: return nil
        }
        let nextSequence = sequence + 1
        let expectedSequence = String(nextSequence)
        let request = Request(controllerBootId: controllerBootId, sequence: expectedSequence,
                              requestId: requestId, method: method, payload: payload)
        guard var bytes = try? JSONEncoder().encode(request), bytes.count < LocalAudioRelayJSON.limit else {
            trace.phase = "encoding"
            lost(); return nil
        }
        bytes.append(10)
        var sent = false
        let response: Data? = await withTaskCancellationHandler {
            await withCheckedContinuation { completion in
                let admitted = admission?() != false
                guard admitted, activeCall == requestId, state == expectedState,
                      process.isRunning, process.processIdentifier == expectedProcessId,
                      !Task.isCancelled, ContinuousClock.now < deadline else {
                    trace.phase = !admitted ? "admission" : Task.isCancelled ? "acquiredCancelled" : ContinuousClock.now >= deadline ? "acquiredDeadline" : "identityChanged"
                    completion.resume(returning: nil)
                    return
                }
                sequence = nextSequence
                sent = true
                trace.sent = true
                trace.phase = "responseClosed"
                let timer = Task { [weak self] in
                    try? await ContinuousClock().sleep(until: deadline)
                    if !Task.isCancelled, self?.pending?.id == requestId { trace.phase = "responseDeadline"; self?.lost() }
                }
                pending = Pending(id: requestId, deadline: deadline, completion: completion, timer: timer, trace: trace)
                readingTrace.withLock { $0 = trace }
                let handle = input.fileHandleForWriting, frame = bytes
                writer.async { [weak self] in
                    trace.io.withLock { $0.write = DispatchTime.now().uptimeNanoseconds }
                    do { try handle.write(contentsOf: frame) }
                    catch { Task { @MainActor in trace.phase = "writeFailed"; self?.lost() } }
                }
            }
        } onCancel: { [weak self] in Task { @MainActor in
            if self?.pending?.id == requestId { trace.phase = "responseCancelled"; self?.lost() }
        } }
        guard sent else { return nil }
        guard let response, !Task.isCancelled, ContinuousClock.now < deadline else {
            if Task.isCancelled { trace.phase = "responseCancelled" }
            else if ContinuousClock.now >= deadline, trace.phase == "responseClosed" { trace.phase = "responseDeadline" }
            lost(); return nil
        }
        trace.phase = "replyValidation"
        do {
            try LocalAudioRelayJSON.validate(response)
            let reply = try JSONDecoder().decode(Reply<Result>.self, from: response)
            guard reply.schemaVersion == 1, reply.controllerBootId == controllerBootId,
                  reply.sequence == expectedSequence, reply.requestId == requestId,
                  reply.processId == process.processIdentifier,
                  expectedBoot == nil || reply.relayBootId == expectedBoot,
                  process.isRunning else { lost(); return nil }
            if case .closed = state { return nil }
            trace.phase = "reply"
            trace.success = true
            return reply
        } catch { lost(); return nil }
    }

    private func receive(_ bytes: Data) {
        guard let pending, ContinuousClock.now < pending.deadline,
              buffer.count + bytes.count <= LocalAudioRelayJSON.limit else { lost(); return }
        buffer.append(bytes)
        guard let newline = buffer.firstIndex(of: 10) else { return }
        guard newline == buffer.index(before: buffer.endIndex), newline > buffer.startIndex else { lost(); return }
        let response = Data(buffer[..<newline])
        buffer.removeAll(keepingCapacity: false)
        self.pending = nil
        readingTrace.withLock { $0 = nil }
        pending.timer.cancel()
        pending.completion.resume(returning: response)
    }

    func lost(file: StaticString = #fileID, line: UInt = #line) {
        if case .closed = state { return }
        state = .closed
        HostLog.shared.append("audio.trace relayClosed origin=\(file):\(line)")
        activeCall = nil
        let queued = waiting
        waiting.removeAll()
        for item in queued {
            item.timer.cancel()
            item.completion.resume(returning: false)
        }
        if let boot = registeredBoot, participants.snapshot.boots[.relay] == boot { participants.unregister(.relay) }
        registeredBoot = nil
        let completing = pending
        pending = nil
        readingTrace.withLock { $0 = nil }
        completing?.timer.cancel()
        completing?.completion.resume(returning: nil)
        buffer.removeAll(keepingCapacity: false)
        output.fileHandleForReading.readabilityHandler = nil
        try? input.fileHandleForWriting.close()
        try? output.fileHandleForReading.close()
        if process.isRunning {
            Self.retire(process)
        }
    }

    private nonisolated static func retire(_ process: Process) {
        Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, process.isRunning { process.terminate() }
        }
    }

    isolated deinit { lost() }
}

@MainActor enum ProviderCallAcquisition {
    case prepared(ProviderCallPrepared), recorded(ProviderCallScope), refused(String), unavailable
}
@MainActor enum ProviderCallDispatch {
    case approved(ProviderCallApproval), notDispatched, unknown
}

@MainActor final class ProviderCallPrepared {
    fileprivate weak var relay: LocalAudioRelay?
    let request: ProviderCallRequest
    let targetHash: String
    let scope: ProviderCallScope
    let challenge: ProviderCallChallenge
    fileprivate let peer: AudioForwardingPairedDevice
    fileprivate let credential: AudioForwardingCredential
    fileprivate let boot: UUID
    fileprivate let pid: pid_t
    fileprivate let membership: LocalAudioParticipantRegistry.Snapshot
    fileprivate let deadline: TimeInterval
    fileprivate let admission: @MainActor () -> Bool
    fileprivate var consumed = false
    private nonisolated let revoked = OSAllocatedUnfairLock(initialState: false)
    nonisolated func revoke() { revoked.withLock { $0 = true } }
    fileprivate init(relay: LocalAudioRelay, request: ProviderCallRequest, targetHash: String,
                     scope: ProviderCallScope, challenge: ProviderCallChallenge,
                     peer: AudioForwardingPairedDevice, credential: AudioForwardingCredential,
                     boot: UUID, pid: pid_t, membership: LocalAudioParticipantRegistry.Snapshot,
                     deadline: TimeInterval, admission: @escaping @MainActor () -> Bool) {
        self.relay = relay; self.request = request; self.targetHash = targetHash; self.scope = scope
        self.challenge = challenge
        self.peer = peer; self.credential = credential; self.boot = boot; self.pid = pid
        self.membership = membership; self.deadline = deadline; self.admission = admission
    }
    var isCurrent: Bool {
        !Task.isCancelled && !revoked.withLock({ $0 }) && admission() && relay?.providerChildIsCurrent(self) == true &&
            deadline.isFinite && ProcessInfo.processInfo.systemUptime < deadline
    }
}
@MainActor final class ProviderCallApproval {
    fileprivate let prepared: ProviderCallPrepared
    let scope: ProviderCallScope
    private let deadline: TimeInterval
    var expiresAt: TimeInterval { deadline }
    private var proofIssued = false
    var challenge: ProviderCallChallenge { prepared.challenge }
    var request: ProviderCallRequest { prepared.request }
    var targetHash: String { prepared.targetHash }
    var isCurrent: Bool { prepared.isCurrent && ProcessInfo.processInfo.systemUptime < deadline }
    var remainingMilliseconds: Int {
        guard isCurrent else { return 0 }
        return max(0, min(scope.remainingMilliseconds,
            Int(((deadline - ProcessInfo.processInfo.systemUptime) * 1000).rounded(.down))))
    }
    func claimProof() -> Bool {
        guard !proofIssued, isCurrent else { return false }
        proofIssued = true
        return true
    }
    fileprivate init(prepared: ProviderCallPrepared, scope: ProviderCallScope, deadline: TimeInterval) {
        self.prepared = prepared; self.scope = scope; self.deadline = deadline
    }
}

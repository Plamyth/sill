import Foundation
import StreamProtocol

@MainActor
struct AudioForwardingConnectionContext {
    let peer: AudioForwardingPairedDevice
    let principal: AudioForwardingCatalog.Principal
    let role: AudioForwardingCatalog.Role
    let connectionID: UUID
    let connectionIsCurrent: () -> Bool
    let isCurrent: () -> Bool
}

@MainActor
final class HostAudioForwardingRuntime {
    private struct Session {
        let context: AudioForwardingConnectionContext
        let credential: AudioForwardingCredential
        let configuration: AudioForwardingConfiguration?
        let generation = UUID()
        init(context: AudioForwardingConnectionContext, credential: AudioForwardingCredential,
             configuration: AudioForwardingConfiguration? = nil) {
            self.context = context; self.credential = credential; self.configuration = configuration
        }
    }
    private final class Enrollment {
        let context: AudioForwardingConnectionContext
        let relay: LocalAudioRelay
        var submitted = false
        init(_ context: AudioForwardingConnectionContext, relay: LocalAudioRelay) {
            self.context = context; self.relay = relay
        }
    }
    private var relay: LocalAudioRelay
    private let replacement: (@MainActor () async throws -> LocalAudioRelay)?
    private var enrollments: [UUID: Enrollment] = [:]
    private var evidenceRevision = UUID()
    private var recovering: Task<Void, Never>?
    private var recoveryNeeded = false
    private var recoveryBlocked = false
    static let recoveryStarts = 3
    private var recoveryContexts: [AudioForwardingConnectionContext] = []
    private var retiredRelay: LocalAudioRelay?
    private let privacy: HostAudioPrivacy
    private let participants: AudioForwardingParticipants
    private lazy var protection = AudioForwardingProtection(audio: privacy,
        configuration: { [weak self] in self?.configuration },
        quiescenceCurrent: { [weak self] scope in self?.participants.current(scope) == true })
    private let fenceMedia: () -> Void
    private let commitMedia: (AudioForwardingCoordinator.Scope?) -> Void
    private var sessions: [UUID: Session] = [:]
    private var retiringSessions: [UUID: Session] = [:]
    private var polling: Task<Void, Never>?
    private var preparation: Task<Void, Never>?
    private var preparing: UUID?
    private var preparingBinding: AudioForwardingBinding?
    private var active: AudioForwardingCoordinator.Scope?
    private var running = false
    private var revision = UUID()
    private(set) var snapshot: AudioForwardingSnapshot?
    private struct Responsibility {
        let intent: AudioForwardingSnapshot.Intent
        let pairingGeneration: UUID
        var sessions: [UUID: UUID]
        func matches(_ other: AudioForwardingSnapshot.Intent?) -> Bool {
            other?.pairedDeviceId == intent.pairedDeviceId && other?.intentId == intent.intentId &&
            other?.intentRevision == intent.intentRevision && other?.intentGeneration == intent.intentGeneration &&
            other?.localMutedDesired == true
        }
    }
    private var responsibility: Responsibility?
    private final class NormalDisconnect {
        let intent: AudioForwardingSnapshot.Intent
        let session: Session
        let relay: LocalAudioRelay
        let ownership: UUID
        let retiredBinding: UUID?
        var detached = false
        init(intent: AudioForwardingSnapshot.Intent, session: Session, relay: LocalAudioRelay, ownership: UUID, retiredBinding: UUID?) {
            self.intent = intent; self.session = session; self.relay = relay; self.ownership = ownership
            self.retiredBinding = retiredBinding
        }
    }
    private var ownershipRevision = UUID()
    private var normalDisconnect: NormalDisconnect?
    private var normalReturnID: UUID?
    private var normalReturnWork: Task<Void, Never>?
    var normalDisconnectReturn: ((@escaping @MainActor () -> Bool) async -> Bool)?
    var normalDisconnectReturnInProgress: Bool { normalReturnID != nil }

    private lazy var coordinator = AudioForwardingCoordinator(dependencies: .init(
        configuration: { [weak self] in self?.configuration },
        snapshot: { [weak self] in await self?.readSnapshot() },
        fence: { [weak self] scope in
            guard let self else { return }
            self.active = nil
            self.fenceMedia()
            _ = self.participants.begin(scope)
        },
        prepare: { [weak self] scope, request in
            guard let self else { return nil }
            return await self.participants.prepare(scope, request: request,
                until: .now.advanced(by: .milliseconds(request.budgetMilliseconds)))
        },
        inspect: { [weak self] scope, request in
            guard let self else { return nil }
            return await self.participants.inspect(scope, request: request,
                until: .now.advanced(by: .milliseconds(request.budgetMilliseconds)))
        },
        protection: { [weak self] scope, deadline in self?.protection.readback(scope, until: deadline) },
        protectionCurrent: { [weak self] proof in self?.protection.current(proof) == true },
        commit: { [weak self] command in await self?.relay.forwardingCommit(command) }
    ))

    init(relay: LocalAudioRelay, privacy: HostAudioPrivacy,
         replacement: (@MainActor () async throws -> LocalAudioRelay)? = nil,
         fenceMedia: @escaping () -> Void,
         commitMedia: @escaping (AudioForwardingCoordinator.Scope?) -> Void) {
        self.relay = relay
        self.replacement = replacement
        self.privacy = privacy
        self.fenceMedia = fenceMedia
        self.commitMedia = commitMedia
        participants = AudioForwardingParticipants(registry: privacy.participants)
    }

    private var configuration: AudioForwardingConfiguration? {
        relay.forwardingConfiguration(privacyGeneration: privacy.forwardingPrivacyGeneration)
    }

    private func accepted<Value: Decodable>(_ result: AudioForwardingResult<Value>?, phase: String) -> Value? {
        switch result {
        case .accepted(let value): return value
        case .refused(let code, _):
            let safe = code.count <= 96 && code.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }
            print("[원격 오디오 준비] phase=\(phase) code=\(safe ? code : "refused")")
        case nil:
            print("[원격 오디오 준비] phase=\(phase) code=reply_unavailable")
        }
        return nil
    }

    func start() async -> Bool {
        guard !running, await relay.start(),
              case .accepted(let initial) = await relay.forwardingConfigure(
                privacyGeneration: privacy.forwardingPrivacyGeneration) else { return false }
        running = true
        observe(initial)
        polling = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self, self.running {
                await self.refresh()
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
        return true
    }

    func exchange(_ control: AudioForwardingControl,
                  context: AudioForwardingConnectionContext) async -> AudioForwardingState? {
        guard running, recovering == nil, !recoveryNeeded, !recoveryBlocked, context.isCurrent() else { return nil }
        let observed = control.operation == .observe ? await observeConnection(context) : await enroll(context)
        guard let bootstrap = observed, context.isCurrent() else { return nil }
        if control.operation == .observe {
            guard let catalog = try? AudioForwardingCatalog(principal: context.principal,
                role: context.role, bootstrap: bootstrap) else { return nil }
            return try? AudioForwardingState(requestID: control.requestID, operation: .observe,
                catalog: catalog, result: nil)
        }
        guard privacy.forwardingIntentAllowed, let intent = control.intent, intent.pairedDeviceId == context.peer.id,
              intent.transportKind == .native, let session = sessions[context.connectionID],
              context.isCurrent() else { return nil }
        if (intent.inputDesired || intent.outputDesired), !privacy.forwardingHealth() { _ = privacy.armAndVerify() }
        let configured = await relay.forwardingConfigure(privacyGeneration: privacy.forwardingPrivacyGeneration)
        guard context.isCurrent(), privacy.forwardingIntentAllowed,
              accepted(configured, phase: "submit_configuration") != nil,
              let result = await relay.forwardingRequest(intent, peer: context.peer,
                credential: session.credential, admission: { [weak privacy] in
                    context.isCurrent() && privacy?.forwardingIntentAllowed == true
                }), context.isCurrent(), privacy.forwardingIntentAllowed else { return nil }
        switch result {
        case .accepted(let value), .refused(_, let value):
            recordResponsibility(value, session: session)
            observe(value)
        }
        return try? AudioForwardingState(requestID: control.requestID, operation: .submit,
            catalog: nil, result: result)
    }

    private func observeConnection(_ context: AudioForwardingConnectionContext) async -> AudioForwardingBootstrap? {
        guard let session = sessions[context.connectionID],
              session.context.peer.id == context.peer.id,
              session.context.peer.pairingGeneration == context.peer.pairingGeneration,
              let expected = configuration, session.configuration == expected else { return await enroll(context) }
        let owner = relay, evidence = evidenceRevision
        let admitted = { [weak self] in
            guard let self, !Task.isCancelled, self.running, self.recovering == nil,
                  !self.recoveryNeeded, !self.recoveryBlocked, self.relay === owner,
                  self.evidenceRevision == evidence, self.configuration == expected,
                  self.privacy.forwardingIntentAllowed, context.isCurrent(),
                  self.sessions[context.connectionID]?.generation == session.generation else { return false }
            return true
        }
        guard admitted(), case .accepted(let bootstrap) = await owner.forwardingBootstrap(
            peer: context.peer, admission: admitted), admitted() else { return nil }
        guard bootstrap.credential.pairedDeviceId == session.credential.pairedDeviceId,
              bootstrap.credential.pairingGeneration == session.credential.pairingGeneration,
              bootstrap.credential.credential == session.credential.credential else { return await enroll(context) }
        // Only enrollment changes the connection evidence. An observe still reads a fresh,
        // validated Core snapshot/cursor; it never reissues a cached freshness window.
        recordResponsibility(bootstrap.snapshot, session: session)
        observe(bootstrap.snapshot)
        return bootstrap
    }

    private func enroll(_ context: AudioForwardingConnectionContext) async -> AudioForwardingBootstrap? {
        guard context.isCurrent(), running else { return nil }
        ownershipWillChange()
        guard privacy.forwardingIntentAllowed else { return nil }
        let owner = Enrollment(context, relay: relay)
        let generation = evidenceRevision
        enrollments[context.connectionID] = owner
        let admitted = { [weak self, weak owner] in
            guard let self, let owner else { return false }
            return self.running && !self.recoveryBlocked && self.relay === owner.relay &&
                self.privacy.forwardingIntentAllowed && self.evidenceRevision == generation &&
                self.enrollments[context.connectionID] === owner && context.isCurrent()
        }
        var retained = false
        let expectedConfiguration = configuration
        defer {
            if enrollments[context.connectionID] === owner { enrollments.removeValue(forKey: context.connectionID) }
            if !retained, owner.submitted, relay === owner.relay { resetAfterUncertainEvidence() }
        }
        guard admitted() else { return nil }
        let configured = await owner.relay.forwardingConfigure(privacyGeneration: privacy.forwardingPrivacyGeneration)
        guard admitted(), accepted(configured, phase: "enrollment_configuration") != nil else { return nil }
        let bootstrapped = await owner.relay.forwardingBootstrap(peer: context.peer, admission: admitted)
        guard admitted(), let bootstrap = accepted(bootstrapped, phase: "enrollment_bootstrap") else { return nil }
        let attached = await owner.relay.forwardingEvidence(peer: context.peer,
            connectionID: context.connectionID, operation: .attach, admission: admitted,
            onSubmission: { owner.submitted = true })
        guard admitted(), let value = accepted(attached, phase: "enrollment_attach") else { return nil }
        let session = Session(context: context, credential: bootstrap.credential, configuration: expectedConfiguration)
        sessions[context.connectionID] = session
        recordResponsibility(value, session: session)
        retained = true
        // Attach is confirmed. Our ensuing privacy fence must not treat this enrollment
        // as an uncertain in-flight submission and retire the newly accepted relay.
        enrollments.removeValue(forKey: context.connectionID)
        observe(value)
        return try? AudioForwardingBootstrap(credential: bootstrap.credential,
            ownCursor: bootstrap.ownCursor, snapshot: value)
    }

    func evidenceWillChange() {
        evidenceRevision = UUID()
        if enrollments.values.contains(where: { $0.submitted }) { resetAfterUncertainEvidence() }
    }

    private func resetAfterUncertainEvidence() {
        guard running, !recoveryBlocked, relay !== retiredRelay else { return }
        ownershipWillChange()
        responsibility = nil
        retiredRelay = relay
        if recovering != nil {
            recoveryBlocked = true
            evidenceRevision = UUID()
            enrollments.removeAll()
            sessions.removeAll()
            retiringSessions.removeAll()
            invalidate()
            relay.lost()
            return
        }
        guard !recoveryNeeded else { return }
        recoveryContexts = sessions.values.map(\.context).filter { $0.connectionIsCurrent() }
        evidenceRevision = UUID()
        enrollments.removeAll()
        sessions.removeAll()
        retiringSessions.removeAll()
        recoveryNeeded = true
        invalidate()
        relay.lost()
        scheduleRecovery()
    }

    private func scheduleRecovery() {
        guard running, recoveryNeeded, recovering == nil, !recoveryBlocked,
              privacy.forwardingIntentAllowed else { return }
        recoveryNeeded = false
        var previous = relay
        recovering = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.recovering = nil }
            // A relay is told to end 5 seconds after it was lost.
            guard await previous.waitUntilExited(until: .now.advanced(by: .seconds(8))),
                  self.running, !Task.isCancelled else { self.recoveryBlocked = true; return }
            guard self.privacy.forwardingIntentAllowed else { self.recoveryNeeded = true; return }
            do {
                guard let factory = self.replacement else { self.recoveryBlocked = true; return }
                var next = try await factory()
                guard self.running, !Task.isCancelled else { self.recoveryBlocked = true; return }
                guard self.privacy.forwardingIntentAllowed else { self.recoveryNeeded = true; return }
                self.relay = next
                var started = await next.start()
                // A busy Mac can answer later than a start waits (2026-12-25 17:05:00): again, once the late one is gone.
                for _ in 1..<Self.recoveryStarts where !started {
                    next.lost()
                    previous = next
                    guard await previous.waitUntilExited(until: .now.advanced(by: .seconds(8))),
                          self.running, !Task.isCancelled else { break }
                    guard self.privacy.forwardingIntentAllowed else { self.recoveryNeeded = true; return }
                    next = try await factory()
                    guard self.running, !Task.isCancelled else { next.lost(); break }
                    guard self.privacy.forwardingIntentAllowed else { next.lost(); self.recoveryNeeded = true; return }
                    self.relay = next
                    started = await next.start()
                }
                guard started, self.running, !Task.isCancelled, self.privacy.forwardingIntentAllowed,
                      case .accepted = await next.forwardingConfigure(
                        privacyGeneration: self.privacy.forwardingPrivacyGeneration), self.privacy.forwardingIntentAllowed else {
                    next.lost(); self.recoveryBlocked = true; return
                }
                let contexts = self.recoveryContexts
                self.recoveryContexts.removeAll()
                for context in contexts where context.connectionIsCurrent() {
                    let renewed = AudioForwardingConnectionContext(peer: context.peer, principal: context.principal,
                        role: context.role, connectionID: context.connectionID,
                        connectionIsCurrent: context.connectionIsCurrent, isCurrent: context.connectionIsCurrent)
                    _ = await self.enroll(renewed)
                }
            } catch {
                self.recoveryBlocked = true
            }
            if self.recoveryBlocked {
                print("연결 증거를 다시 확인하지 못해 원격 음성을 차단했습니다. 저장된 페어링과 음성 선택은 유지합니다.")
            }
        }
    }

    func disconnected(_ connectionID: UUID) {
        if let enrollment = enrollments.removeValue(forKey: connectionID), enrollment.submitted {
            resetAfterUncertainEvidence()
        }
        guard let session = sessions.removeValue(forKey: connectionID) else { return }
        let intent = snapshot?.intent
        let wasResponsible = responsibility?.matches(intent) == true &&
            responsibility?.pairingGeneration == session.context.peer.pairingGeneration &&
            responsibility?.sessions[connectionID] == session.generation
        let wasVoiceOwner = !session.context.connectionIsCurrent() && intent?.localMutedDesired == true &&
            intent?.pairedDeviceId == session.context.peer.id && wasResponsible
        responsibility?.sessions.removeValue(forKey: connectionID)
        let retiredBinding = active?.binding.bindingEpoch ?? preparingBinding?.bindingEpoch ?? snapshot?.binding?.bindingEpoch
        ownershipWillChange()
        if (active?.binding.pairedDeviceId ?? preparingBinding?.pairedDeviceId) == session.context.peer.id,
           !sessions.values.contains(where: { $0.context.peer.id == session.context.peer.id && $0.context.connectionIsCurrent() }) {
            invalidate()
        }
        retiringSessions[connectionID] = session
        if wasVoiceOwner, let intent, sessions.isEmpty, enrollments.isEmpty {
            normalDisconnect = NormalDisconnect(intent: intent, session: session, relay: relay, ownership: ownershipRevision, retiredBinding: retiredBinding)
        }
        Task { @MainActor [weak self] in await self?.retireEvidence(session) }
    }

    private func retireEvidence(_ session: Session) async {
        let id = session.context.connectionID, previous = relay
        let result = await previous.forwardingEvidence(peer: session.context.peer, connectionID: id, operation: .detach)
        guard retiringSessions[id]?.generation == session.generation else { return }
        if case .accepted(let value) = result, relay === previous {
            retiringSessions.removeValue(forKey: id)
            if let candidate = normalDisconnect, candidate.session.generation == session.generation,
               candidate.relay === previous, detachedSnapshot(value, matches: candidate) {
                candidate.detached = true
                snapshot = value
            }
            scheduleNormalDisconnectReturn()
        }
        else if running, relay === previous { resetAfterUncertainEvidence() }
    }

    func allows(_ fingerprint: Data, direction: PrivacyAudioScope) -> Bool {
        guard running, let active, active.binding.pairedDeviceId == AudioForwardingDeviceID(fingerprint: fingerprint),
              sessions.values.contains(where: {
                  $0.context.peer.id == active.binding.pairedDeviceId && $0.context.connectionIsCurrent()
              }) else { return false }
        switch direction {
        case .input: return coordinator.allowsInput(active, transport: .native)
        case .output: return coordinator.allowsOutput(active, transport: .native)
        }
    }

    private func refresh() async {
        scheduleRecovery()
        guard running, recovering == nil, !recoveryNeeded, !recoveryBlocked, privacy.forwardingIntentAllowed else { return }
        let generation = evidenceRevision
        for session in Array(retiringSessions.values) {
            await retireEvidence(session)
            guard running, evidenceRevision == generation, privacy.forwardingIntentAllowed else { return }
        }
        for (id, session) in Array(sessions) {
            guard session.context.connectionIsCurrent() else { disconnected(id); continue }
            let result = await relay.forwardingEvidence(peer: session.context.peer,
                connectionID: id, operation: .renew, admission: { [weak self] in
                    guard let self else { return false }
                    return self.running && self.privacy.forwardingIntentAllowed && self.evidenceRevision == generation &&
                        self.sessions[id]?.generation == session.generation && session.context.connectionIsCurrent()
                })
            guard running, privacy.forwardingIntentAllowed, evidenceRevision == generation else { return }
            guard sessions[id]?.generation == session.generation else { continue }
            guard case .accepted(let value) = result else {
                if result == nil { resetAfterUncertainEvidence(); return }
                disconnected(id); continue
            }
            recordResponsibility(value, session: session)
            observe(value)
        }
        guard running, privacy.forwardingIntentAllowed, evidenceRevision == generation else { return }
        guard let value = await readSnapshot() else { resetAfterUncertainEvidence(); return }
        guard running, privacy.forwardingIntentAllowed, evidenceRevision == generation else { return }
        observe(value)
    }

    private func readSnapshot() async -> AudioForwardingSnapshot? {
        guard running, case .accepted(let value) = await relay.forwardingSnapshot() else { return nil }
        return value
    }

    func providerSession(_ context: AudioForwardingConnectionContext) async -> ProviderCallSession? {
        guard context.role == .viewer, context.isCurrent(), let session = sessions[context.connectionID],
              session.context.peer.id == context.peer.id,
              session.context.peer.pairingGeneration == context.peer.pairingGeneration else { return nil }
        let owner = relay, evidence = evidenceRevision
        let admitted = { [weak self] in
            guard let self, !Task.isCancelled, self.running, self.recovering == nil,
                  !self.recoveryNeeded, !self.recoveryBlocked, self.relay === owner,
                  self.evidenceRevision == evidence, context.isCurrent(), self.privacy.forwardingIntentAllowed,
                  let latest = self.sessions[context.connectionID] else { return false }
            return latest.context.peer.id == context.peer.id &&
                latest.context.peer.pairingGeneration == context.peer.pairingGeneration &&
                latest.credential.credential == session.credential.credential &&
                latest.credential.pairingGeneration == session.credential.pairingGeneration
        }
        guard admitted(), let value = await readSnapshot(), admitted() else { return nil }
        return ProviderCallSession(relay: owner, peer: context.peer, credential: session.credential,
            snapshot: value, admitted: admitted, readSnapshot: { [weak self] in
                guard admitted(), let self, let latest = await self.readSnapshot(), admitted() else { return nil }
                return latest
            })
    }

    private func observe(_ value: AudioForwardingSnapshot) {
        guard running else { return }
        if let responsibility, !responsibility.matches(value.intent) { self.responsibility = nil }
        // 끊긴 연결이 쓰던 바인딩을 담은 늦은 응답은 새 소유가 아니다. 버리지 않으면 로컬 복귀가 취소된다.
        if let candidate = normalDisconnect, let retired = candidate.retiredBinding,
           value.binding?.bindingEpoch == retired, value.intent?.intentGeneration == candidate.intent.intentGeneration { return }
        if snapshot?.intent?.intentGeneration != value.intent?.intentGeneration ||
            (normalDisconnect != nil && value.binding != nil) { ownershipWillChange() }
        snapshot = value
        if let active, active.matches(value, committed: true), coordinator.isCurrent(active) { return }
        guard privacy.forwardingIntentAllowed, let scope = AudioForwardingCoordinator.Scope(value) else {
            if active != nil { invalidate() }
            return
        }
        guard preparing != scope.binding.bindingEpoch else { return }
        if scope.binding.transportKind == .native {
            for session in sessions.values { recordResponsibility(value, session: session) }
        }
        invalidate()
        if scope.requiresAudioIsolation, !privacy.forwardingHealth(), !privacy.armAndVerify() {
            print("[원격 오디오 준비] phase=privacy_configuration code=isolation_unverified")
            return
        }
        let generation = revision
        let owner = relay, evidence = evidenceRevision
        preparing = scope.binding.bindingEpoch
        preparingBinding = scope.binding
        preparation = Task { @MainActor [weak self] in
            guard let self else { return }
            let admitted = { [weak self] in
                guard let self else { return false }
                return self.running && !Task.isCancelled && generation == self.revision &&
                    evidence == self.evidenceRevision && self.relay === owner && self.privacy.forwardingIntentAllowed
            }
            guard admitted(), let latest = await self.readSnapshot(), admitted(), scope.matches(latest) else { return }
            if scope.binding.configuration != self.configuration {
                guard let expected = self.configuration,
                      let configured = self.accepted(await owner.forwardingConfigure(
                        privacyGeneration: expected.privacyGeneration, admission: admitted), phase: "privacy_configuration"),
                      admitted(), self.configuration == expected else { return }
                self.preparation = nil
                self.preparing = nil
                self.preparingBinding = nil
                self.observe(configured)
                return
            }
            let outcome = await self.coordinator.reconcile(latest)
            guard self.running, generation == self.revision, !Task.isCancelled else { return }
            self.preparation = nil
            switch outcome {
            case .committed(let committed, let result):
                self.active = committed
                self.snapshot = result
                self.commitMedia(committed)
                if self.running, generation == self.revision, self.active == committed,
                   self.coordinator.isCurrent(committed), let intent = result.intent {
                    self.logState("committed", binding: committed.binding,
                        intent: intent, generation: generation)
                }
            case .blocked(let failure):
                print("[원격 오디오 준비] phase=media_preparation code=\(failure)")
                self.active = nil
                self.commitMedia(nil)
            case .waiting:
                self.active = nil
                self.commitMedia(nil)
            }
        }
    }

    func invalidate() {
        let binding = active?.binding ?? preparingBinding
        revision = UUID()
        if let binding { logState("invalidated", binding: binding, intent: nil, generation: revision) }
        preparation?.cancel()
        preparation = nil
        preparing = nil
        preparingBinding = nil
        active = nil
        coordinator.invalidate()
        protection.invalidate()
        participants.invalidate()
        fenceMedia()
        commitMedia(nil)
        if let binding {
            Task { @MainActor [relay] in _ = await relay.forwardingDisconnect(binding) }
        }
    }

    private func logState(_ event: String, binding: AudioForwardingBinding,
                          intent: AudioForwardingSnapshot.Intent?, generation: UUID) {
        var fields: [String: Any] = ["schemaVersion": 1, "event": event,
            "processId": ProcessInfo.processInfo.processIdentifier, "runtimeGeneration": generation.uuidString,
            "controllerBootId": binding.configuration.controllerBootId.uuidString,
            "privacyGeneration": binding.configuration.privacyGeneration.uuidString,
            "bindingEpoch": binding.bindingEpoch.uuidString, "operationId": binding.operationId.uuidString]
        if let intent {
            fields["inputDesired"] = intent.inputDesired
            fields["outputDesired"] = intent.outputDesired
            fields["sentryDesired"] = intent.sentryDesired
            fields["localMutedDesired"] = intent.localMutedDesired
        }
        if let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]),
           let json = String(data: data, encoding: .utf8) { print("[원격 오디오 상태] \(json)") }
    }

    func returnToLocal(admission: @escaping @MainActor () -> Bool) async -> Bool {
        guard running, recovering == nil, !recoveryNeeded, !recoveryBlocked, admission() else { return false }
        ownershipWillChange()
        responsibility = nil
        evidenceWillChange()
        guard !recoveryNeeded, recovering == nil, admission() else { return false }
        for (id, session) in sessions { retiringSessions[id] = session }
        sessions.removeAll()
        for session in Array(retiringSessions.values) {
            guard admission(), case .accepted = await relay.forwardingEvidence(peer: session.context.peer,
                connectionID: session.context.connectionID, operation: .detach, admission: admission),
                admission() else { return false }
            if retiringSessions[session.context.connectionID]?.generation == session.generation {
                retiringSessions.removeValue(forKey: session.context.connectionID)
            }
        }
        guard let current = await readSnapshot(), admission(),
              case .accepted(let cleared) = await relay.forwardingLocalReturn(
                expectedRevision: current.revision, admission: admission), admission(),
              cleared.intent == nil, cleared.binding == nil else { return false }
        snapshot = cleared
        invalidate()
        return true
    }

    func stop() {
        ownershipWillChange()
        responsibility = nil
        running = false
        polling?.cancel()
        polling = nil
        recovering?.cancel()
        recovering = nil
        enrollments.removeAll()
        evidenceRevision = UUID()
        invalidate()
        sessions.removeAll()
        retiringSessions.removeAll()
        relay.lost()
    }

    private func ownershipWillChange() {
        ownershipRevision = UUID()
        normalDisconnect = nil
        normalReturnWork?.cancel()
    }

    private func detachedSnapshot(_ value: AudioForwardingSnapshot, matches candidate: NormalDisconnect) -> Bool {
        value.binding == nil && value.intent?.pairedDeviceId == candidate.intent.pairedDeviceId &&
        value.intent?.intentId == candidate.intent.intentId && value.intent?.intentRevision == candidate.intent.intentRevision &&
        value.intent?.intentGeneration == candidate.intent.intentGeneration
    }

    private func recordResponsibility(_ value: AudioForwardingSnapshot, session: Session) {
        guard let intent = value.intent, intent.localMutedDesired, intent.pairedDeviceId == session.context.peer.id,
              session.context.connectionIsCurrent(), sessions[session.context.connectionID]?.generation == session.generation else { return }
        if responsibility?.matches(intent) != true || responsibility?.pairingGeneration != session.context.peer.pairingGeneration {
            responsibility = Responsibility(intent: intent, pairingGeneration: session.context.peer.pairingGeneration, sessions: [:])
        }
        responsibility?.sessions[session.context.connectionID] = session.generation
    }

    private func normalReturnCurrent(_ candidate: NormalDisconnect) -> Bool {
        running && recovering == nil && !recoveryNeeded && !recoveryBlocked && relay === candidate.relay &&
        normalDisconnect === candidate && ownershipRevision == candidate.ownership && candidate.detached &&
        !candidate.session.context.connectionIsCurrent() && sessions.isEmpty && enrollments.isEmpty && retiringSessions.isEmpty
    }

    private func scheduleNormalDisconnectReturn() {
        guard normalReturnID == nil, let candidate = normalDisconnect, normalReturnCurrent(candidate),
              let normalDisconnectReturn else { return }
        let request = UUID()
        normalReturnID = request
        normalReturnWork = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.normalReturnID == request {
                    self.normalReturnID = nil; self.normalReturnWork = nil
                    if self.normalDisconnect === candidate { self.normalDisconnect = nil }
                }
            }
            guard self.normalReturnCurrent(candidate), !Task.isCancelled,
                  let latest = await self.readSnapshot(), self.normalReturnCurrent(candidate),
                  self.detachedSnapshot(latest, matches: candidate) else { return }
            self.snapshot = latest
            let current: @MainActor () -> Bool = { [weak self] in
                self?.normalReturnID == request && self?.normalReturnCurrent(candidate) == true && !Task.isCancelled
            }
            guard current() else { return }
            _ = await normalDisconnectReturn(current)
        }
    }

    /// Normal disconnect never detaches other sessions or clears the durable Node intent.
    func quiesceForNormalDisconnect() async -> Bool {
        guard let candidate = normalDisconnect, normalReturnID != nil, normalReturnCurrent(candidate),
              !Task.isCancelled, let latest = await readSnapshot(), normalReturnCurrent(candidate),
              detachedSnapshot(latest, matches: candidate), !Task.isCancelled else { return false }
        snapshot = latest
        return true
    }
}

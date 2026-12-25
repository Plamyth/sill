import Foundation
import Darwin
import Security

/// 네트워크/로그 큐에서 await한다. CLI 대기는 전용 utility 큐에서만 수행한다.
/// 인스턴스당 진행 중인 조회와 자식 프로세스는 각각 최대 하나다.
final class TailnetDeviceAccess: @unchecked Sendable {
    enum Failure: String, Error, Equatable, Sendable {
        case invalidSource, busy, stopped, cancelled, deadlineExceeded
        case sensorFailure, outputLimit, malformedEvidence, backendNotRunning
        case machineAuthorizationUnavailable
        case snapshotChanged, differentUser, unauthorizedNode, expiredNode, addressMismatch
    }

    private enum Stage: String, Sendable {
        case statusBefore = "status-before", whois, statusAfter = "status-after", validation
    }

    private static let diagnosticQueue = DispatchQueue(label: "sill.tailnet-device-access.diagnostics", qos: .utility)

    private static func log(_ failure: Failure, at stage: Stage, sink: @escaping @Sendable (String) -> Void) {
        diagnosticQueue.async {
            sink("[TailnetDeviceAccess] stage=\(stage.rawValue) code=\(failure.rawValue)")
        }
    }

    private static var cliEnvironment: [String] {
        ["PATH=/usr/bin:/bin", "LANG=C", "LC_ALL=C", "HOME=" + NSHomeDirectory(), "TERM=dumb"]
    }

    private static let cliExecutable = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"

    struct Proof: Sendable {
        let principal: String
        let binding: OwnerBootstrapSocket.Binding?
        let sourceIP: String
        let localIPs: [String]
        let nodeExpiry: Date
        let validUntil: Date
        fileprivate let issuer: UUID
        fileprivate let deadline: UInt64
        fileprivate let now: @Sendable () -> UInt64

        var isUnexpired: Bool {
            now() < deadline && Date() < validUntil
        }
    }

    struct PublicProfile: Sendable {
        let nodeID: String
        let userID: UInt64
        let localIPs: [String]
        fileprivate let issuer: UUID
        fileprivate let deadline: UInt64
    }

    enum Command: Equatable, Sendable {
        case status
        case whois(String)

        var arguments: [String] {
            switch self {
            case .status: return ["status", "--json"]
            case .whois(let ip): return ["whois", "--json", ip]
            }
        }
    }

    typealias Check = @Sendable () throws -> Void
    typealias Read = @Sendable (Command, Check) throws -> Data
    typealias VerifiedRead = @Sendable (Command, Check, Check?) throws -> Data
    private enum Observation: Sendable {
        case proof(Proof)
        case publicProfile(PublicProfile)
    }
    private typealias Outcome = Result<Observation, Failure>
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "sill.tailnet-device-access", qos: .utility)
    private let issuer = UUID()
    private let read: VerifiedRead
    private let now: @Sendable () -> UInt64
    private let diagnosticSink: @Sendable (String) -> Void
    private var stopped = false
    private var active: Attempt?
    static let outputLimit = 512 * 1024
    static let requestBudget: UInt64 = 10_000_000_000
    static let preparationBudget: UInt64 = 8_000_000_000
    /// Under high Mac load, 3 Tailscale CLI invocations + 5 strict code-signature validations routinely exceed 2 s.
    /// Still strictly capped by `requestBudget` (10 s) while keeping every signature and snapshot check intact.
    static let observationBudget: UInt64 = 6_000_000_000

    convenience init() {
        self.init(read: { command, check, firstVerified in
            try Self.signedRead(command, check, firstVerified: firstVerified,
                                read: { try Self.readCLI($0, $1) }, validate: {
                try SignedHostExecutable.validate(path: Self.cliExecutable, identifier: "io.tailscale.ipn.macsys", team: "W5364U7YZB")
            })
        })
    }

    private init(read: @escaping VerifiedRead, now: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
                 diagnosticSink: @escaping @Sendable (String) -> Void = { print($0) }) {
        self.read = read
        self.now = now
        self.diagnosticSink = diagnosticSink
    }

    func independent() -> TailnetDeviceAccess { Self(read: read, now: now, diagnosticSink: diagnosticSink) }

    #if OWNER_BOOTSTRAP_CONTRACT
    /// 계약 검사만 가짜 센서 결과를 주입한다. 생산 초기화는 고정 CLI를 사용한다.
    convenience init(testingRead: @escaping Read, testingSignatureCheck: Check? = nil,
                     testingClock: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
                     testingObservationStarted: Check? = nil,
                     testingDiagnosticSink: (@Sendable (String) -> Void)? = nil) {
        self.init(read: { command, check, firstVerified in
            let started: Check?
            if let arm = firstVerified { started = { try arm(); try testingObservationStarted?() } }
            else { started = nil }
            return try Self.signedRead(command, check, firstVerified: started, read: testingRead,
                                       validate: testingSignatureCheck ?? {})
        }, now: testingClock, diagnosticSink: testingDiagnosticSink ?? { print($0) })
    }

    convenience init(testingVerifiedRead: @escaping VerifiedRead, testingClock: @escaping @Sendable () -> UInt64) {
        self.init(read: testingVerifiedRead, now: testingClock)
    }

    func expireForTesting() {
        lock.lock(); let attempt = active; lock.unlock()
        attempt?.expire()
    }

    static var testingCLIEnvironment: [String] { cliEnvironment }

    /// 외부 stop/cancel 호출이 반환한 뒤 사용한다. 센서 작업 다음에 진단 큐를 비운다.
    func drainDiagnosticsForTesting() async {
        await withCheckedContinuation { continuation in
            queue.async {
                Self.diagnosticQueue.async { continuation.resume() }
            }
        }
    }
    #endif

    func principal(for binding: OwnerBootstrapSocket.Binding) async -> Result<Proof, Failure> {
        guard let ip = Self.numericSource(binding.sourceIP) else {
            Self.log(.invalidSource, at: .validation, sink: diagnosticSink)
            return .failure(.invalidSource)
        }
        switch await query(ip: ip, binding: binding) {
        case .success(.proof(let proof)): return .success(proof)
        case .failure(let failure): return .failure(failure)
        case .success(.publicProfile): return .failure(.malformedEvidence)
        }
    }

    func publicProfile() async -> Result<PublicProfile, Failure> {
        switch await query(ip: nil, binding: nil) {
        case .success(.publicProfile(let profile)):
            guard !Task.isCancelled else { return .failure(.cancelled) }
            guard now() < profile.deadline else { return .failure(.deadlineExceeded) }
            return .success(profile)
        case .failure(let failure): return .failure(failure)
        case .success(.proof): return .failure(.malformedEvidence)
        }
    }

    private func query(ip: String?, binding: OwnerBootstrapSocket.Binding?) async -> Outcome {
        let attempt = Attempt(publicProfile: binding == nil, now: now, diagnosticSink: diagnosticSink)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                attempt.attach(continuation)
                start(attempt, ip: ip, binding: binding)
            }
        } onCancel: {
            attempt.finish(.failure(.cancelled))
        }
    }

    /// 이 센서의 진행 중인 조회와 발급한 proof를 무효화한다.
    func stop() {
        lock.lock()
        stopped = true
        let attempt = active
        lock.unlock()
        attempt?.finish(.failure(.stopped))
    }

    func isCurrent(_ proof: Proof) -> Bool { withCurrent(proof) { true } }

    func isCurrent(_ profile: PublicProfile) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return !stopped && profile.issuer == issuer && now() < profile.deadline
    }

    func withCurrent(_ proof: Proof, _ action: () -> Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, proof.issuer == issuer, proof.isUnexpired else { return false }
        return action()
    }

    private func start(_ attempt: Attempt, ip: String?, binding: OwnerBootstrapSocket.Binding?) {
        lock.lock()
        if stopped {
            lock.unlock()
            attempt.finish(.failure(.stopped))
            return
        }
        guard active == nil else {
            lock.unlock()
            attempt.finish(.failure(.busy))
            return
        }
        active = attempt
        lock.unlock()
        attempt.scheduleExpiry()
        queue.async { [self] in
            defer {
                lock.lock()
                active = nil
                lock.unlock()
            }
            do {
                let check: Check = { try attempt.check() }
                try check()
                let firstVerified: Check?
                if binding == nil { firstVerified = nil }
                else { firstVerified = { try attempt.observe() } }
                let beforeData = try read(.status, check, firstVerified)
                try attempt.checkObserving()
                let before = try Self.decode(Status.self, beforeData)
                try before.validate()
                try check()
                if binding == nil {
                    let profile = PublicProfile(nodeID: before.selfNode.ID, userID: before.selfNode.UserID,
                                                localIPs: before.selfNode.TailscaleIPs.compactMap(Self.numericSource),
                                                issuer: issuer, deadline: attempt.deadline)
                    lock.lock()
                    let wasStopped = stopped
                    lock.unlock()
                    attempt.finish(wasStopped ? .failure(.stopped) : .success(.publicProfile(profile)))
                    return
                }
                guard let source = ip else { throw Failure.invalidSource }
                attempt.setStage(.whois)
                let who = try Self.decode(WhoIs.self, read(.whois(source), check, nil))
                try check()
                attempt.setStage(.statusAfter)
                let after = try Self.decode(Status.self, read(.status, check, nil))
                try after.validate()
                attempt.setStage(.validation)
                guard before == after else { throw Failure.snapshotChanged }
                let expiry = try who.validate(source: source, user: before.selfNode.UserID,
                                              peer: after.peerEvidence(id: who.Node.StableID))
                try check()
                let deadline = attempt.deadline, current = now()
                guard current < deadline else { throw Failure.deadlineExceeded }
                let until = min(Date().addingTimeInterval(Double(deadline - current) / 1_000_000_000), expiry)
                let proof = Proof(principal: OwnerBootstrapRegistry.principal(user: who.Node.User, node: who.Node.StableID),
                                  binding: binding, sourceIP: source, localIPs: before.selfNode.TailscaleIPs.compactMap(Self.numericSource),
                                  nodeExpiry: expiry, validUntil: until, issuer: issuer,
                                  deadline: deadline, now: now)
                lock.lock()
                let wasStopped = stopped
                lock.unlock()
                attempt.finish(wasStopped ? .failure(.stopped) : .success(.proof(proof)))
            } catch let failure as Failure {
                attempt.finish(.failure(failure))
            } catch {
                attempt.finish(.failure(.sensorFailure))
            }
        }
    }

    static func numericSource(_ value: String) -> String? {
        guard value.utf8.count <= 64, !value.contains(where: { "[]%/".contains($0) }),
              let bytes = IPBytes.parse(value), !IPBytes.isLoopback(bytes) else { return nil }
        let overlay = IPBytes.isCarrierShared(bytes) || IPBytes.contains(
            network: [0xfd, 0x7a, 0x11, 0x5c, 0xa1, 0xe0] + [UInt8](repeating: 0, count: 10),
            bits: 48, address: bytes)
        return overlay ? IPBytes.text(bytes) : nil
    }

    private static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 256
            && value.utf8.allSatisfy { (33...126).contains($0) }
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        guard data.count <= outputLimit else { throw Failure.outputLimit }
        do {
            if let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let node = object["Node"] as? [String: Any], ["KeyExpiry", "Expired", "Sharer", "Tags", "UnsignedPeerAPIOnly", "IsJailed", "IsWireGuardOnly", "MachineAuthorized"].contains(where: { node[$0] is NSNull }) {
                throw Failure.malformedEvidence
            }
            return try JSONDecoder().decode(type, from: data)
        }
        catch let failure as Failure { throw failure }
        catch { throw Failure.malformedEvidence }
    }

    private struct Status: Decodable, Equatable {
        struct LocalNode: Decodable, Equatable {
            let ID: String
            let UserID: UInt64
            let TailscaleIPs: [String]
            let Expired: Bool?
            let Tags: [String]?
            let ShareeNode: Bool?
        }
        struct PeerNode: Decodable, Equatable {
            let ID: String?
            let UserID: UInt64?
            let TailscaleIPs: [String]?
            let InNetworkMap: Bool?
            let Online: Bool?
            let Expired: Bool?
            let ShareeNode: Bool?
        }
        let BackendState: String
        let selfNode: LocalNode
        let peers: [String: PeerNode]?
        enum CodingKeys: String, CodingKey { case BackendState; case selfNode = "Self"; case peers = "Peer" }

        func peerEvidence(id: String) -> PeerNode? {
            peers?.values.first { $0.ID == id }
        }

        func validate() throws {
            guard BackendState == "Running" else { throw Failure.backendNotRunning }
            guard TailnetDeviceAccess.validID(selfNode.ID), selfNode.UserID > 0 else { throw Failure.malformedEvidence }
            guard selfNode.Expired != true else { throw Failure.expiredNode }
            guard (selfNode.Tags ?? []).isEmpty, selfNode.ShareeNode != true else { throw Failure.unauthorizedNode }
            let ips = selfNode.TailscaleIPs.compactMap(TailnetDeviceAccess.numericSource)
            guard !ips.isEmpty, ips.count <= 8, ips.count == selfNode.TailscaleIPs.count,
                  Set(ips).count == ips.count else { throw Failure.malformedEvidence }
        }
    }

    private struct WhoIs: Decodable {
        struct UserProfileValue: Decodable { let ID: UInt64 }
        struct NodeValue: Decodable {
            let StableID: String
            let User: UInt64
            let MachineAuthorized: Bool?
            let Addresses: [String]
            let KeyExpiry: String?
            let Expired: Bool?
            let Sharer: UInt64?
            let Tags: [String]?
            let UnsignedPeerAPIOnly: Bool?
            let IsJailed: Bool?
            let IsWireGuardOnly: Bool?
        }
        let Node: NodeValue
        let UserProfile: UserProfileValue

        func validate(source: String, user: UInt64, peer: Status.PeerNode?) throws -> Date {
            guard Node.User == user, UserProfile.ID == user else { throw Failure.differentUser }
            // tailscale 1.106 whois JSON은 peer 노드에서 MachineAuthorized를 생략한다.
            // 부재 시에는 status Peer의 네트워크맵 포함 증거로 대체하고, 명시적 false는 거부한다.
            if Node.MachineAuthorized == nil {
                guard let peer, peer.ID == Node.StableID, peer.UserID == user,
                      peer.InNetworkMap == true, peer.Expired != true, peer.ShareeNode != true,
                      (peer.TailscaleIPs ?? []).contains(source)
                else { throw Failure.machineAuthorizationUnavailable }
            }
            guard Node.MachineAuthorized != false, TailnetDeviceAccess.validID(Node.StableID),
                  (Node.Sharer ?? 0) == 0, (Node.Tags ?? []).isEmpty,
                  Node.UnsignedPeerAPIOnly != true, Node.IsJailed != true,
                  Node.IsWireGuardOnly != true else { throw Failure.unauthorizedNode }
            guard Node.Expired != true else { throw Failure.expiredNode }
            let expiry: Date
            if Node.KeyExpiry == nil || Node.KeyExpiry == "0001-01-01T00:00:00Z" { expiry = .distantFuture }
            else {
                guard let keyExpiry = Node.KeyExpiry else { throw Failure.malformedEvidence }
                let grammar = "\\A[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](\\.[0-9]{1,9})?(Z|[+-]([01][0-9]|2[0-3]):[0-5][0-9])\\z"
                guard keyExpiry.utf8.count <= 40,
                      keyExpiry.range(of: grammar, options: .regularExpression) != nil else {
                    throw Failure.malformedEvidence
                }
                let civil = DateFormatter()
                civil.locale = Locale(identifier: "en_US_POSIX")
                civil.calendar = Calendar(identifier: .gregorian)
                civil.timeZone = TimeZone(secondsFromGMT: 0)
                civil.dateFormat = "yyyy-MM-dd"
                civil.isLenient = false
                guard civil.date(from: String(keyExpiry.prefix(10))) != nil else { throw Failure.malformedEvidence }
                let format = ISO8601DateFormatter()
                format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                let fractional = format.date(from: keyExpiry)
                format.formatOptions = [.withInternetDateTime]
                guard let parsed = fractional ?? format.date(from: keyExpiry), parsed.timeIntervalSince1970 > 0 else {
                    throw Failure.malformedEvidence
                }
                expiry = parsed
            }
            guard expiry > Date() else { throw Failure.expiredNode }
            var matched = false
            guard !Node.Addresses.isEmpty, Node.Addresses.count <= 32 else { throw Failure.addressMismatch }
            for prefix in Node.Addresses {
                let parts = prefix.split(separator: "/", omittingEmptySubsequences: false)
                guard parts.count == 2, let ip = TailnetDeviceAccess.numericSource(String(parts[0])),
                      let bytes = IPBytes.parse(String(parts[0])),
                      parts[1] == (bytes.count == 4 ? "32" : "128") else { throw Failure.addressMismatch }
                matched = matched || ip == source
            }
            guard matched else { throw Failure.addressMismatch }
            return expiry
        }
    }

    private final class Attempt: @unchecked Sendable {
        private enum State { case preparing, observing, finished(Outcome) }
        private let lock = NSLock()
        private var state: State
        private var deadlineValue: UInt64
        private let requestDeadline: UInt64
        private let now: @Sendable () -> UInt64
        private var continuation: CheckedContinuation<Outcome, Never>?
        private var stage: Stage = .statusBefore
        private let diagnosticSink: @Sendable (String) -> Void

        // 별도 미통합 정책 후보: 기존 request 전체 2초 정책과 동등하지 않다.
        init(publicProfile: Bool, now: @escaping @Sendable () -> UInt64,
             diagnosticSink: @escaping @Sendable (String) -> Void) {
            let started = now()
            requestDeadline = started + TailnetDeviceAccess.requestBudget
            deadlineValue = publicProfile ? requestDeadline : started + TailnetDeviceAccess.preparationBudget
            state = publicProfile ? .observing : .preparing
            self.now = now
            self.diagnosticSink = diagnosticSink
        }

        var deadline: UInt64 { lock.lock(); defer { lock.unlock() }; return deadlineValue }

        func scheduleExpiry() {
            let end = deadline, current = now()
            let remaining = end > current ? end - current : 0
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .nanoseconds(Int(remaining))) {
                self.expire()
            }
        }

        func expire() {
            lock.lock()
            let expired = now() >= deadlineValue
            lock.unlock()
            if expired { finish(.failure(.deadlineExceeded)) }
        }

        func observe() throws {
            lock.lock()
            do {
                try checkLocked()
                guard case .preparing = state else { throw Failure.malformedEvidence }
                let current = now()
                guard current < deadlineValue else { throw Failure.deadlineExceeded }
                deadlineValue = min(requestDeadline, current + TailnetDeviceAccess.observationBudget)
                state = .observing
                lock.unlock()
                scheduleExpiry()
            } catch {
                lock.unlock()
                finish(.failure(error as? Failure ?? .sensorFailure))
                throw error
            }
        }

        func checkObserving() throws {
            lock.lock(); defer { lock.unlock() }
            try checkLocked()
            guard case .observing = state else { throw Failure.malformedEvidence }
        }

        func setStage(_ stage: Stage) {
            lock.lock()
            self.stage = stage
            lock.unlock()
        }

        func attach(_ continuation: CheckedContinuation<Outcome, Never>) {
            lock.lock()
            if case .finished(let result) = state { lock.unlock(); continuation.resume(returning: result) }
            else { self.continuation = continuation; lock.unlock() }
        }

        func finish(_ outcome: Outcome) {
            lock.lock()
            if case .finished = state { lock.unlock(); return }
            let accepted: Outcome = now() >= deadlineValue
                ? .failure(.deadlineExceeded) : outcome
            state = .finished(accepted)
            let waiting = continuation
            continuation = nil
            let finishedStage = stage
            lock.unlock()
            waiting?.resume(returning: accepted)
            if case .failure(let failure) = accepted {
                TailnetDeviceAccess.log(failure, at: finishedStage, sink: diagnosticSink)
            }
        }

        func check() throws {
            lock.lock(); defer { lock.unlock() }
            try checkLocked()
        }

        private func checkLocked() throws {
            if case .finished(let result) = state {
                if case .failure(let failure) = result { throw failure }
                throw Failure.cancelled
            }
            guard now() < deadlineValue else { throw Failure.deadlineExceeded }
        }
    }

    private static func signedRead(_ command: Command, _ check: Check, firstVerified: Check?,
                                   read: @escaping Read, validate: Check) throws -> Data {
        try check()
        try validate()
        try firstVerified?()
        try check()
        let data = try read(command, check)
        try validate()
        try check()
        return data
    }

    /// 공식 실행파일을 전용 프로세스 그룹에서 실행한다. 호출 전후 서명은 signedRead가 검증한다.
    private static func readCLI(_ command: Command, _ check: Check) throws -> Data {
        let executable = cliExecutable
        var descriptors: [Int32] = [-1, -1]
        guard pipe(&descriptors) == 0 else { throw Failure.sensorFailure }
        defer { close(descriptors[0]); close(descriptors[1]) }
        guard fcntl(descriptors[0], F_SETFL, O_NONBLOCK) == 0 else { throw Failure.sensorFailure }
        for fd in descriptors {
            guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else { throw Failure.sensorFailure }
        }
        var actions: posix_spawn_file_actions_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw Failure.sensorFailure }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0,
              posix_spawn_file_actions_adddup2(&actions, descriptors[1], STDOUT_FILENO) == 0,
              posix_spawn_file_actions_adddup2(&actions, descriptors[1], STDERR_FILENO) == 0,
              posix_spawn_file_actions_addclose(&actions, descriptors[0]) == 0,
              posix_spawn_file_actions_addclose(&actions, descriptors[1]) == 0 else { throw Failure.sensorFailure }
        var attributes: posix_spawnattr_t?
        guard posix_spawnattr_init(&attributes) == 0 else { throw Failure.sensorFailure }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawnattr_setpgroup(&attributes, 0) == 0 else { throw Failure.sensorFailure }
        let argv = ([executable] + command.arguments).map { strdup($0) } + [nil]
        let envp = cliEnvironment.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        var pid: pid_t = 0
        try check()
        let spawned = argv.withUnsafeBufferPointer { args in
            envp.withUnsafeBufferPointer { env in
                posix_spawn(&pid, executable, &actions, &attributes,
                            UnsafeMutablePointer(mutating: args.baseAddress!),
                            UnsafeMutablePointer(mutating: env.baseAddress!))
            }
        }
        guard spawned == 0 else { throw Failure.sensorFailure }
        var reaped = false
        var status: Int32 = 0
        defer {
            if !reaped {
                kill(-pid, SIGKILL)
                while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
            }
        }
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            try check()
            let count = Darwin.read(descriptors[0], &buffer, buffer.count)
            if count > 0 {
                guard output.count + count <= outputLimit else { throw Failure.outputLimit }
                output.append(contentsOf: buffer.prefix(count))
                continue
            }
            guard count == 0 || errno == EAGAIN || errno == EINTR else { throw Failure.sensorFailure }
            if !reaped {
                let exited = waitpid(pid, &status, WNOHANG)
                if exited == pid { reaped = true }
                else if exited < 0 && errno != EINTR { throw Failure.sensorFailure }
            }
            if reaped {
                // 자식 종료 후 남은 pipe 바이트까지 읽고 JSON을 해석한다.
                let remaining = Darwin.read(descriptors[0], &buffer, buffer.count)
                if remaining > 0 {
                    guard output.count + remaining <= outputLimit else { throw Failure.outputLimit }
                    output.append(contentsOf: buffer.prefix(remaining))
                    continue
                }
                guard status == 0 else { throw Failure.sensorFailure }
                return output
            }
            usleep(5_000)
        }
    }
}

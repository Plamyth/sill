import Foundation
import StreamProtocol

@MainActor
final class ApplicationActivationController<Peer: Hashable> {
    typealias Activation = @MainActor (@escaping @MainActor () -> Bool) -> ApplicationActivationResult.Status
    typealias Completion = @MainActor (Activation?) -> Void

    private final class Record {
        let request: ActivateApplication
        let deadline: ContinuousClock.Instant
        var timeoutTask: Task<Void, Never>?
        var result: ApplicationActivationResult?
        init(_ request: ActivateApplication, deadline: ContinuousClock.Instant) {
            self.request = request
            self.deadline = deadline
        }
    }

    private var latest: Record?
    private var records: [Peer: [UUID: Record]] = [:]
    private let capacity: Int
    private let timeout: Duration
    init(capacity: Int = 4096, timeout: Duration = .seconds(10)) {
        precondition(capacity > 0 && timeout > .zero)
        self.capacity = capacity
        self.timeout = timeout
    }
    static var maxInflight: Int { 4 }

    func disconnect(_ peer: Peer) {
        guard let entries = records.removeValue(forKey: peer) else { return }
        for record in entries.values { record.timeoutTask?.cancel() }
    }

    func handle(_ request: ActivateApplication, from peer: Peer,
                current: @escaping @MainActor () -> Bool,
                open: (String, @escaping @MainActor () -> Bool, @escaping Completion) -> Void,
                reply: @escaping @MainActor (ApplicationActivationResult) -> Void) {
        func refused(_ note: String) {
            reply(ApplicationActivationResult(requestID: request.requestID, status: .refused, note: note))
        }
        if let existing = records[peer]?[request.requestID] {
            guard existing.request == request else { refused("같은 요청 ID의 내용이 다릅니다."); return }
            if let result = existing.result { reply(result) }
            return
        }
        let entries = records[peer] ?? [:]
        guard entries.count < capacity else { refused("이 연결의 앱 활성화 요청 한도에 도달했습니다."); return }
        let record = Record(request, deadline: ContinuousClock.now.advanced(by: timeout))
        records[peer, default: [:]][request.requestID] = record
        let finish: @MainActor (ApplicationActivationResult.Status, String?) -> Void = { [weak self, weak record] status, note in
            guard let self, let record, self.records[peer]?[request.requestID] === record, record.result == nil else { return }
            record.timeoutTask?.cancel()
            record.timeoutTask = nil
            let result = ApplicationActivationResult(requestID: request.requestID, status: status, note: note)
            record.result = result
            reply(result)
        }
        guard entries.values.filter({ $0.result == nil }).count < Self.maxInflight else {
            finish(.refused, "앱 활성화 요청이 처리 중입니다."); return
        }
        guard current() else { finish(.refused, "현재 연결에서 앱을 활성화할 수 없습니다."); return }
        latest = record
        let effectIsCurrent: @MainActor () -> Bool = { [weak self, weak record] in
            guard let self, let record, self.records[peer]?[request.requestID] === record, self.latest === record, record.result == nil,
                  ContinuousClock.now < record.deadline else { return false }
            return current() && ContinuousClock.now < record.deadline
        }
        record.timeoutTask = Task { [weak record] in
            guard let deadline = record?.deadline else { return }
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            finish(.failed, "앱 활성화 요청 시간이 초과되었습니다.")
        }
        open(request.bundleID, effectIsCurrent) { [weak self] activate in
            guard let self, self.records[peer]?[request.requestID] === record, record.result == nil else { return }
            guard ContinuousClock.now < record.deadline else {
                finish(.failed, "앱 활성화 요청 시간이 초과되었습니다."); return
            }
            guard self.latest === record, current() else { finish(.refused, "연결 또는 제어 권한이 변경되었습니다."); return }
            guard let activate else { finish(.failed, "앱을 열지 못했습니다."); return }
            let status = activate(effectIsCurrent)
            if ContinuousClock.now >= record.deadline {
                finish(.failed, "앱 활성화 요청 시간이 초과되었습니다.")
            } else { finish(status, nil) }
        }
    }
}

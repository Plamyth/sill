import Foundation
import StreamProtocol

@MainActor
final class ApplicationActivationController<Peer: Hashable> {
    private final class Record {
        let request: ActivateApplication
        var result: ApplicationActivationResult?
        init(_ request: ActivateApplication) { self.request = request }
    }

    private var records: [Peer: [UUID: Record]] = [:]
    private let capacity: Int
    init(capacity: Int = 4096) {
        precondition(capacity > 0)
        self.capacity = capacity
    }
    static var maxInflight: Int { 4 }

    func disconnect(_ peer: Peer) { records[peer] = nil }

    func handle(_ request: ActivateApplication, from peer: Peer,
                current: @escaping @MainActor () -> Bool,
                open: (String, @escaping @MainActor ((@MainActor () -> ApplicationActivationResult.Status)?) -> Void) -> Void,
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
        let record = Record(request)
        records[peer, default: [:]][request.requestID] = record
        func finish(_ status: ApplicationActivationResult.Status, _ note: String? = nil) {
            let result = ApplicationActivationResult(requestID: request.requestID, status: status, note: note)
            record.result = result
            reply(result)
        }
        guard entries.values.filter({ $0.result == nil }).count < Self.maxInflight else {
            finish(.refused, "앱 활성화 요청이 처리 중입니다."); return
        }
        guard current() else { finish(.refused, "현재 연결에서 앱을 활성화할 수 없습니다."); return }
        open(request.bundleID) { [weak self] activate in
            guard let self, self.records[peer]?[request.requestID] === record, record.result == nil else { return }
            guard current() else { finish(.refused, "연결 또는 제어 권한이 변경되었습니다."); return }
            guard let activate else { finish(.failed, "앱을 열지 못했습니다."); return }
            finish(activate())
        }
    }
}

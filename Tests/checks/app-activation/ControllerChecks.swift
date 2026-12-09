import Foundation
import StreamProtocol

@main struct ControllerChecks {
    @MainActor static func main() {
        typealias Completion = @MainActor ((@MainActor () -> ApplicationActivationResult.Status)?) -> Void
        let budget = 8
        let controller = ApplicationActivationController<Int>(capacity: budget)
        var opens = 0, focuses = 0
        var callbacks: [Completion] = []
        var results: [ApplicationActivationResult] = []
        var allowed = true
        func request(_ bundle: String = "com.example.app", id: UUID = UUID()) -> ActivateApplication {
            ActivateApplication(requestID: id, bundleID: bundle, generation: "generation", videoEpoch: UUID())
        }
        func send(_ request: ActivateApplication, peer: Int = 1) {
            controller.handle(request, from: peer, current: { allowed }, open: { _, completion in
                opens += 1; callbacks.append(completion)
            }, reply: { results.append($0) })
        }
        let first = request()
        send(first); send(first)
        precondition(opens == 1 && results.isEmpty)
        var conflict = first; conflict.bundleID = "com.example.other"
        send(conflict)
        precondition(results.last?.status == .refused && opens == 1)
        callbacks.removeFirst()({ focuses += 1; return .activated })
        precondition(focuses == 1 && results.last?.status == .activated)
        send(first)
        precondition(focuses == 1 && opens == 1 && results.last?.status == .activated)
        send(request()); allowed = false
        callbacks.removeFirst()({ focuses += 1; return .activated })
        precondition(focuses == 1 && results.last?.status == .refused)
        allowed = true; send(request()); callbacks.removeFirst()(nil)
        precondition(results.last?.status == .failed)
        send(request()); callbacks.removeFirst()({ focuses += 1; return .failed })
        precondition(results.last?.status == .failed)
        send(request()); controller.disconnect(1)
        callbacks.removeFirst()({ focuses += 100; return .activated })
        precondition(focuses == 2)
        let retained = request()
        send(retained)
        callbacks.removeFirst()({ focuses += 1; return .activated })
        for _ in 1..<budget {
            send(request()); callbacks.removeFirst()({ .activated })
        }
        let before = opens
        send(request()); send(retained)
        precondition(opens == before && results.last?.status == .activated)
        send(request(), peer: 2)
        precondition(opens == before + 1)
        callbacks.removeFirst()(nil)
        for _ in 0..<ApplicationActivationController<Int>.maxInflight { send(request(), peer: 3) }
        let busy = request(); send(busy, peer: 3)
        precondition(results.last?.status == .refused)
        while !callbacks.isEmpty { callbacks.removeFirst()(nil) }
        let afterBusy = opens
        send(busy, peer: 3)
        precondition(opens == afterBusy && results.last?.status == .refused)
        controller.disconnect(3)
        send(busy, peer: 3)
        precondition(opens == afterBusy + 1)
        print("PASS controller duplicate/conflict/revocation/failure/disconnect/capacity/inflight; fake authority only, OS effects 0")
    }
}

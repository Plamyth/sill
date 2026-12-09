import Foundation
import StreamProtocol

@main struct ControllerChecks {
    @MainActor static func main() async {
        typealias Completion = ApplicationActivationController<Int>.Completion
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
            controller.handle(request, from: peer, current: { allowed }, open: { _, _, completion in
                opens += 1; callbacks.append(completion)
            }, reply: { results.append($0) })
        }
        let first = request()
        send(first); send(first)
        precondition(opens == 1 && results.isEmpty)
        var conflict = first; conflict.bundleID = "com.example.other"
        send(conflict)
        precondition(results.last?.status == .refused && opens == 1)
        callbacks.removeFirst()({ _ in focuses += 1; return .activated })
        precondition(focuses == 1 && results.last?.status == .activated)
        send(first)
        precondition(focuses == 1 && opens == 1 && results.last?.status == .activated)
        send(request()); allowed = false
        callbacks.removeFirst()({ _ in focuses += 1; return .activated })
        precondition(focuses == 1 && results.last?.status == .refused)
        allowed = true; send(request()); callbacks.removeFirst()(nil)
        precondition(results.last?.status == .failed)
        send(request()); callbacks.removeFirst()({ _ in focuses += 1; return .failed })
        precondition(results.last?.status == .failed)
        send(request()); controller.disconnect(1)
        callbacks.removeFirst()({ _ in focuses += 100; return .activated })
        precondition(focuses == 2)
        let retained = request()
        send(retained)
        callbacks.removeFirst()({ _ in focuses += 1; return .activated })
        for _ in 1..<budget {
            send(request()); callbacks.removeFirst()({ _ in .activated })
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
        let expiring = ApplicationActivationController<Int>(timeout: .milliseconds(20))
        var held: [Completion] = [], timedResults: [ApplicationActivationResult] = []
        var lateEffects = 0
        func delayed(_ req: ActivateApplication, peer: Int = 8) {
            expiring.handle(req, from: peer, current: { true }, open: { _, _, done in held.append(done) }, reply: { timedResults.append($0) })
        }
        let stalled = (0..<4).map { _ in request() }
        for item in stalled { delayed(item) }
        try! await Task.sleep(for: .milliseconds(60))
        precondition(timedResults.count == 4 && timedResults.allSatisfy { $0.status == .failed })
        let followup = request(); delayed(followup)
        precondition(held.count == 5)
        for _ in 0..<4 { held.removeFirst()({ _ in lateEffects += 1; return .activated }) }
        precondition(lateEffects == 0 && timedResults.count == 4)
        held.removeFirst()({ current in precondition(current()); return .activated })
        try! await Task.sleep(for: .milliseconds(40))
        precondition(timedResults.count == 5 && timedResults.last?.status == .activated)
        delayed(stalled[0]); precondition(timedResults.count == 6 && timedResults.last?.status == .failed && held.isEmpty)
        delayed(request(), peer: 9)
        Thread.sleep(forTimeInterval: 0.04)
        held.removeFirst()({ _ in lateEffects += 1; return .activated })
        precondition(timedResults.last?.status == .failed && lateEffects == 0)
        let countAfterLate = timedResults.count
        try! await Task.sleep(for: .milliseconds(30))
        precondition(timedResults.count == countAfterLate)
        delayed(request(), peer: 10); expiring.disconnect(10)
        try! await Task.sleep(for: .milliseconds(40))
        held.removeFirst()({ _ in lateEffects += 1; return .activated })
        precondition(lateEffects == 0 && timedResults.count == countAfterLate)
        delayed(request(), peer: 11)
        held.removeFirst()({ current in
            Thread.sleep(forTimeInterval: 0.04)
            precondition(!current())
            return .refused
        })
        precondition(timedResults.last?.status == .failed)
        print("PASS monotonic timeout frees slots, late callback before/after timer has zero effects, success/disconnect suppress duplicate timeout replies")
        print("PASS controller duplicate/conflict/revocation/failure/disconnect/capacity/inflight; fake authority only, OS effects 0")
    }
}

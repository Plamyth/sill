import Foundation

var failures = 0, checks = 0
@MainActor func check(_ ok: Bool, _ what: String) { checks += 1; if !ok { failures += 1; print("FAIL \(what)") } }

@MainActor func run() async {
    let shared = SharedLook()
    var began = 0, running = 0, most = 0
    var gates: [CheckedContinuation<Void, Never>] = []
    func look(_ result: Bool = true) async -> Bool {
        await shared {
            began += 1; running += 1; most = max(most, running)
            await withCheckedContinuation { gates.append($0) }
            running -= 1
            return result
        }
    }
    func settle() async { for _ in 0..<20 { await Task.yield() } }
    let first = Task { await look() }; await settle()
    check(began == 1, "the first look begins at once")
    let rest = (0..<4).map { _ in Task { await look(false) } }; await settle()
    check(began == 1, "none begins while one is under way")
    gates.removeFirst().resume(); await settle()
    check(await first.value, "each caller gets its own look's result")
    check(began == 2 && most == 1, "the four that asked meanwhile share one look, begun after they asked; began \(began)")
    let late = Task { await look() }; await settle()
    check(began == 2, "one that asks while that look runs does not join it")
    gates.removeFirst().resume(); await settle()
    for t in rest { check(await t.value == false, "the shared result") }
    check(began == 3, "it gets a look of its own; began \(began)")
    gates.removeFirst().resume()
    check(await late.value, "and its result")
    print("shared-look: \(checks) checks, \(failures) failures"); exit(failures == 0 ? 0 : 1)
}
Task { @MainActor in await run() }
dispatchMain()

/// One look at a time, and one waiting. A display change asks for a look per display and phase; ScreenCaptureKit answers
/// overlapping looks together, after the slowest (five at once took over 7 s on 2026-12-25 at 19:59:12). A caller gets a
/// look that began after it asked: it joins the one that waits, never the one under way.
@MainActor
final class SharedLook {
    private var last: Task<Bool, Never>?
    private var waiting: Task<Bool, Never>?

    func callAsFunction(_ look: @escaping @MainActor () async -> Bool) async -> Bool {
        if let waiting { return await waiting.value }
        let before = last
        let task = Task { @MainActor in
            _ = await before?.value
            self.waiting = nil
            return await look()
        }
        waiting = task
        last = task
        return await task.value
    }
}

import AppKit

/// Sill's menu bar icon in a process of its own (Contents/Helpers/SillMenuIcon). AppKit makes a status item again on
/// every display as the displays change, and asks the window server for it on the main thread while that is busy with the
/// same change: two waits of about 3 s each at an iPad's reconnect (2026-12-25), before its first picture. In a process
/// that does nothing else they hold up only the icon. The menu stays the app's.
@MainActor
final class MenuIconProcess {
    static var executable: URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/SillMenuIcon")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    private let executable: URL
    private let onClick: @MainActor (CGPoint) -> Void
    /// It ended right after its start, `maxQuickEnds` times in a row: the app shows the icon itself.
    private let onGivenUp: @MainActor () -> Void
    private var input: FileHandle?
    private var look: MenuIconLook?
    private var quickEnds = 0
    private static let maxQuickEnds = 3
    private let writes = DispatchQueue(label: "sill.menu-icon", qos: .userInitiated)

    init(executable: URL, onClick: @escaping @MainActor (CGPoint) -> Void, onGivenUp: @escaping @MainActor () -> Void) {
        self.executable = executable
        self.onClick = onClick
        self.onGivenUp = onGivenUp
        start()
    }

    func show(_ look: MenuIconLook) {
        guard look != self.look else { return }
        self.look = look
        send(look)
    }

    private func send(_ look: MenuIconLook) {
        guard let input else { return }
        writes.async { try? input.write(contentsOf: look.line) }
    }

    private func start() {
        let process = Process(), toIcon = Pipe(), fromIcon = Pipe(), began = ContinuousClock.now
        process.executableURL = executable
        process.standardInput = toIcon          // it ends when this closes, however the app ends
        process.standardOutput = fromIcon
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.ended(after: ContinuousClock.now - began) }
        }
        do { try process.run() } catch {
            print("Menu bar icon: its process did not start (\(error)).")
            ended(after: .zero)
            return
        }
        input = toIcon.fileHandleForWriting
        if let look { send(look) }
        let clicks = fromIcon.fileHandleForReading
        Thread.detachNewThread { [weak self] in
            var rest = Data()
            while true {
                let more = clicks.availableData
                guard !more.isEmpty else { return }
                rest += more
                while let end = rest.firstIndex(of: 10) {
                    let line = String(decoding: rest[rest.startIndex..<end], as: UTF8.self)
                    rest = Data(rest[rest.index(after: end)...])
                    guard let point = MenuIconLook.click(line) else { continue }
                    // From the run loop, never the main queue: the menu runs a loop of its own (AppDelegate's rule).
                    RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated { self?.onClick(point) } }
                    CFRunLoopWakeUp(CFRunLoopGetMain())
                }
            }
        }
    }

    private func ended(after life: Duration) {
        input = nil
        quickEnds = life < .seconds(10) ? quickEnds + 1 : 0
        guard quickEnds < Self.maxQuickEnds else {
            print("Menu bar icon: its process keeps ending; the app shows the icon itself.")
            onGivenUp()
            return
        }
        start()
    }
}

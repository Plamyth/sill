import CoreGraphics
import Foundation

/// A display's capture started before a device's stream needs it: at the hello of the iPad the work screen rests for.
/// macOS's capture service goes through every process of the Mac at a start. Right after the displays turned, which is
/// when the work screen's capture used to start, that took 1.4 to 4.4 s (2026-12-25; 0.1 to 0.3 s otherwise), and a
/// running capture lives through the turn. Nothing it draws leaves here until the stream takes it (`Handoff`).
@MainActor
final class EarlyCapture<Capture: AnyObject> {
    /// What a capture is started with, as far as a stream's own start must match it to use it instead.
    struct Shape: Equatable {
        let display: UInt32
        let width: Int
        let height: Int
        let fps: Int
    }

    let shape: Shape
    private let capture: Capture
    private let starting: Task<Bool, Never>
    private let stop: (Capture) async -> Void
    private var open = true

    /// Not taken in `life`, it is stopped: the device went, or streams something else.
    init(_ capture: Capture, shape: Shape, life: Duration = .seconds(15),
         start: @escaping (Capture) async throws -> Void, stop: @escaping (Capture) async -> Void) {
        self.capture = capture
        self.shape = shape
        self.stop = stop
        starting = Task { @MainActor in
            do { try await start(capture); return true } catch { print("Early capture: did not start (\(error))."); return false }
        }
        Task { @MainActor in
            try? await Task.sleep(for: life)
            await self.drop()
        }
    }

    /// The running capture, the caller's to stop from now on; nil when it does not match `shape`, did not start or was
    /// given away or dropped before.
    func take(_ shape: Shape) async -> Capture? {
        guard open, shape == self.shape else { await drop(); return nil }
        open = false
        return await starting.value ? capture : nil
    }

    func drop() async {
        guard open else { return }
        open = false
        if await starting.value { await stop(capture) }
    }
}

/// Between a capture and whoever takes it: keeps the last frame, for a screen on which nothing moves gives no other, and
/// a stop, until there is someone to give them to.
final class CaptureHandoff<Frame>: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Frame?
    private var stopped = false
    private var onFrame: ((Frame) -> Void)?
    private var onStopped: (() -> Void)?

    func frame(_ frame: Frame) {
        lock.withLock { if let onFrame { onFrame(frame) } else { last = frame } }
    }

    func stop() {
        let tell = lock.withLock { stopped = true; last = nil; return onStopped }
        tell?()
    }

    /// Everything from here on goes to these, the kept frame first.
    func connect(onFrame: @escaping (Frame) -> Void, onStopped: @escaping () -> Void) {
        let gone = lock.withLock {
            self.onFrame = onFrame
            self.onStopped = onStopped
            if let last { onFrame(last) }
            last = nil
            return stopped
        }
        if gone { onStopped() }
    }
}

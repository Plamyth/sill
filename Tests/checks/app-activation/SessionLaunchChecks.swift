import Foundation
import StreamProtocol
@testable import SillHostCore

@MainActor final class InertCapture: PeerCaptureDriver {
    var onStopped: (() -> Void)?
    func resolve(source: StreamSource, display: DisplaySelection?, identity: String?, config: HostConfig,
                 viewport: Viewport?) async throws -> PeerCaptureDescription {
        PeerCaptureDescription(source: source, bounds: CGRect(x: 0, y: 0, width: 640, height: 480),
                               width: 640, height: 480, displayID: nil, windowPID: nil, title: "격리 화면")
    }
    func start(_ description: PeerCaptureDescription, epoch: VideoEpoch,
               output: @escaping (StreamMessage, UUID) -> Void) async throws {}
    func stop() async {}
    func requestKeyframe() {}
    func currentBounds() -> CGRect? { CGRect(x: 0, y: 0, width: 640, height: 480) }
}

@main struct SessionLaunchChecks {
    @MainActor static func main() async {
        let host = Coordinator(), connection = NWConnection()
        let id = ObjectIdentifier(connection)
        let lane = PeerStreamSession(driver: InertCapture(), configuration: { .standard }, inventory: { DisplayInventory() })
        host.connections[id] = connection; host.routes[id] = Route(); host.peerStreams[id] = lane
        host.active = .none
        let app = NSRunningApplication(); NSRunningApplication.apps = [app]
        SessionLock.shared.allowed = true
        NSWorkspace.shared.callbacks = []; NSWorkspace.shared.opens = 0
        func request() -> ActivateApplication {
            ActivateApplication(requestID: UUID(), bundleID: "com.example.app", generation: lane.generation, videoEpoch: lane.epoch?.id)
        }
        func settle(_ app: NSRunningApplication) async {
            NSWorkspace.shared.callbacks.removeFirst()(app, nil)
            for _ in 0..<30 { await Task.yield() }
        }
        precondition(lane.source == .none && lane.state.pending == nil && lane.epoch == nil && !lane.hasPendingLaunch)
        let originalGeneration = lane.generation, originalRevision = lane.selectionRevision
        host.send(request(), connection: connection); await settle(app)
        precondition(app.activations == 1 && host.server.sent.last?.status == .activated)
        let oldLaunch = lane.beginLaunch("com.example.legacy")
        precondition(lane.hasPendingLaunch && lane.state.pending == nil && lane.source == .none)
        host.send(request(), connection: connection)
        precondition(NSWorkspace.shared.opens == 1 && host.server.sent.last?.status == .refused)
        lane.finishLaunch(oldLaunch, windowID: nil)
        precondition(lane.hasPendingLaunch && lane.state.pending == nil)
        host.send(request(), connection: connection)
        precondition(NSWorkspace.shared.opens == 1 && host.server.sent.last?.status == .refused)
        lane.finishLaunch(oldLaunch, windowID: nil, failed: true)
        precondition(!lane.hasPendingLaunch && lane.generation == originalGeneration && lane.selectionRevision == originalRevision)
        host.send(request(), connection: connection); await settle(app)
        precondition(NSWorkspace.shared.opens == 2 && app.activations == 2)
        lane.select(SourceRequest(source: .window(55), origin: .human))
        for _ in 0..<50 { await Task.yield() }
        precondition(lane.source == .window(55) && lane.epoch != nil && !lane.hasPendingLaunch)
        let capturedEpoch = lane.epoch, capturedRevision = lane.selectionRevision
        host.send(request(), connection: connection)
        let pending = lane.beginLaunch("com.example.legacy")
        await settle(app)
        precondition(app.activations == 2 && host.server.sent.last?.status == .refused)
        host.send(request(), connection: connection)
        precondition(NSWorkspace.shared.opens == 3 && host.server.sent.last?.status == .refused)
        precondition(lane.epoch == capturedEpoch && lane.selectionRevision == capturedRevision)
        lane.finishLaunch(pending, windowID: nil, failed: true)
        await lane.close()
        print("PASS actual PeerStreamSession kind7 launchIntent/state.pending distinction; idle/window admission and callback fenced without cancelling old launch; fake authority/workspace/capture only, OS effects 0")
    }
}

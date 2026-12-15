import Foundation
import CoreGraphics
import StreamProtocol
@testable import SillHostCore

@main
@MainActor
struct DragOwnership {
    static func main() {
        let one = NSObject(), two = NSObject()
        let owner = ObjectIdentifier(one), other = ObjectIdentifier(two)
        let injector = InputInjector()
        injector.dryRun = true
        var events: [CGEvent] = []
        injector.observeDryRun = { events.append($0) }
        let source = CGRect(x: 0, y: 0, width: 500, height: 500)
        let epoch = VideoEpoch(generation: "fixture", source: .desktop,
            geometry: .init(x: 0, y: 0, width: 500, height: 500), width: 500, height: 500)
        func send(_ action: PointerAction, _ x: Double = 0.2, from id: ObjectIdentifier? = nil) {
            precondition(injector.dryRun)
            injector.apply(.pointer(action, x: x, y: 0.5), in: source, from: id ?? owner,
                protectedScope: .init(device: id ?? owner, epoch: epoch, isCurrent: { true }))
        }
        for (down, up) in [(PointerAction.leftDown, PointerAction.leftUp), (.rightDown, .rightUp)] {
            send(down)
            send(up)
            send(down)
            send(down == .leftDown ? .rightDown : .leftDown, 0.8, from: other)
            send(.move, 0.8, from: other)
            send(up == .leftUp ? .rightUp : .leftUp, 0.8, from: other)
            send(up, 0.8, from: other)
            send(.move, 0.4)
            send(.move)
            send(up)
            send(down)
            injector.releaseInput(of: owner)
            send(down)
            send(up)
            let types: [CGEventType] = down == .leftDown
                ? [.leftMouseDown, .leftMouseUp, .leftMouseDragged]
                : [.rightMouseDown, .rightMouseUp, .rightMouseDragged]
            if events.count != 10 { print("FAIL foreign opposite button interrupted drag", events.count); exit(1) }
            precondition(events.map(\.type) == [0,1,0,2,2,1,0,1,0,1].map { types[$0] })
            precondition(events.map { $0.getIntegerValueField(.mouseEventClickState) } == [1,1,2,2,2,2,1,1,1,1])
            precondition(events.map { $0.location.x } == [100,100,100,200,100,100,100,100,100,100])
            events.removeAll()
        }
        print("PASS both buttons: owner-only drag, counts, drop, disconnect")
        withExtendedLifetime((one, two)) {}
    }
}

import Foundation
import StreamProtocol

@main
struct PointerStrokeCheck {
    static func main() {
        let first = UUID(), next = UUID(), pad = UUID(), mouse = UUID()
        for (down, up) in [(PointerAction.leftDown, PointerAction.leftUp), (.rightDown, .rightUp)] {
            var stroke = PointerStroke()
            precondition(stroke.accept(down, permit: first, contact: pad))
            precondition(!stroke.canBegin(permit: first))
            precondition(stroke.canBegin(permit: next))
            for foreign in [PointerAction.move, .rightDown, .leftDown, .rightUp, .leftUp] {
                precondition(!stroke.accept(foreign, permit: first, contact: mouse))
            }
            precondition(stroke.accept(.move, permit: first, contact: pad))
            precondition(!stroke.accept(up == .leftUp ? .rightUp : .leftUp, permit: first, contact: pad))
            precondition(stroke.accept(up, permit: first, contact: pad))
            precondition(!stroke.accept(up, permit: first, contact: pad))
            precondition(stroke.canBegin(permit: first))
            precondition(stroke.accept(down, permit: first, contact: mouse))
            precondition(stroke.accept(down, permit: next, contact: pad))
            precondition(!stroke.accept(up, permit: next, contact: mouse))
            precondition(stroke.accept(up, permit: next, contact: pad))
        }
        print("PASS shared pointer ownership, button pairing and renewed permits")
    }
}

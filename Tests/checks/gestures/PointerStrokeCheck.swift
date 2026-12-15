import Foundation
import StreamProtocol

@main
struct PointerStrokeCheck {
    static func main() {
        let first = UUID(), next = UUID(), pad = UUID(), mouse = UUID()
        for (down, up) in [(PointerAction.leftDown, PointerAction.leftUp), (.rightDown, .rightUp)] {
            var firstSurface = PointerStroke.Contact(), secondSurface = PointerStroke.Contact()
            var gate = PointerStroke()
            precondition(firstSurface.accept(down, permit: first, stroke: &gate))
            precondition(!secondSurface.accept(down, permit: first, stroke: &gate))
            precondition(firstSurface.accept(up, permit: first, stroke: &gate))
            precondition(!secondSurface.accept(.move, permit: first, stroke: &gate))
            precondition(!secondSurface.accept(up, permit: first, stroke: &gate))
            precondition(secondSurface.accept(.move, permit: first, stroke: &gate))
            precondition(secondSurface.accept(down, permit: first, stroke: &gate))
            precondition(secondSurface.accept(up, permit: first, stroke: &gate))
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

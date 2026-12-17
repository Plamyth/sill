import CoreGraphics
import Foundation

/// Pointer lock on the iPad (docs/ccr-ipad-mac-parity-plan.md, P2): while Sill shows the Mac's screen with its menu
/// away, the iPad's own pointer is locked to the scene (`UIViewController.prefersPointerLocked`), so iPadOS draws no
/// pointer of its own and no edge of the screen raises the iPad's Dock. The trackpad's or mouse's relative motion,
/// buttons and scroll come from GameController's `GCMouse` and drive the Mac's pointer the way the on-screen trackpad
/// does (PadCursor). Pure: Foundation and CoreGraphics only (Tests/checks/pointer-lock); the glue is PointerLock.swift.
enum PointerLockPolicy {
    /// What the stream screen has when it asks.
    struct Situation: Equatable {
        /// An iPad (an iPhone keeps iPadOS's pointer as it was).
        var onIPad = true
        /// The app's main scene on the iPad's own screen: not a second scene, not the external display's.
        var mainScene = true
        /// A picture streams.
        var streaming = true
        /// Sill's menu is away (`ChromeLevel.hidden`).
        var menuHidden = true
        /// Something of Sill's is open (Settings, a drawer, a pull-down, the tour, a pairing, the canvas): its
        /// controls need iPadOS's pointer.
        var somethingOpen = false
    }

    /// Whether the scene asks for the lock. The system may still refuse it (Split View, Stage Manager): the glue
    /// reads `UIPointerLockState.isLocked` and keeps iPadOS's pointer paths until it is really locked.
    static func wants(_ s: Situation) -> Bool {
        s.onIPad && s.mainScene && s.streaming && s.menuHidden && !s.somethingOpen
    }

    /// One `GCMouse` move (`deltaX` right, `deltaY` up, in points) as a step of the Mac's pointer in frame fractions
    /// over a picture drawn `picture` points large: a point of the trackpad's travel is a point of the drawn picture,
    /// as iPadOS's own pointer moved over it. Nil with no picture.
    static func step(dx: Double, dy: Double, picture: CGSize) -> CGVector? {
        guard picture.width > 0, picture.height > 0 else { return nil }
        return CGVector(dx: dx / Double(picture.width), dy: -dy / Double(picture.height))
    }

    /// One `GCMouse` scroll (`x`, `y`, in points) as the wire's scroll deltas in frame fractions. A connected
    /// trackpad's or mouse's scroll comes already turned the way iPadOS's Natural Scrolling says, so Sill's Reverse
    /// Scrolling leaves it alone (ScrollDirection: `.trackpad`, `.wheel`). Nil with no picture or nothing moved.
    static func scroll(x: Double, y: Double, picture: CGSize) -> CGVector? {
        guard picture.width > 0, picture.height > 0, x != 0 || y != 0 else { return nil }
        return CGVector(dx: x / Double(picture.width), dy: y / Double(picture.height))
    }
}

/// The locked mouse's buttons: each change of a button's state is one down or one up, never two downs in a row; a move
/// while one is held is a drag on the Mac's side (the wire's move with the button down). Unlocking lets every held
/// button go, so none is left stuck down on the Mac.
struct LockedButtons: Equatable {
    enum Button: Equatable { case left, right }
    enum Edge: Equatable { case leftDown, leftUp, rightDown, rightUp }

    private(set) var left = false
    private(set) var right = false

    /// A move now drags.
    var dragging: Bool { left || right }

    /// `button` is now `pressed`: the edge to send, or nil when nothing changed.
    mutating func set(_ button: Button, pressed: Bool) -> Edge? {
        switch button {
        case .left:
            guard left != pressed else { return nil }
            left = pressed
            return pressed ? .leftDown : .leftUp
        case .right:
            guard right != pressed else { return nil }
            right = pressed
            return pressed ? .rightDown : .rightUp
        }
    }

    /// The lock ends: an up for each button still held.
    mutating func releaseAll() -> [Edge] {
        var edges: [Edge] = []
        if let up = set(.left, pressed: false) { edges.append(up) }
        if let up = set(.right, pressed: false) { edges.append(up) }
        return edges
    }
}

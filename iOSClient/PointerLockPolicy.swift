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
    /// over a picture drawn `picture` points large: the travel times `Acceleration.gain` at the move's speed (`dt`
    /// seconds since the last move; nil or not positive: the slow end), in points of the drawn picture. Nil with no
    /// picture. The cursor that adds the steps stops at the picture's edges (PadCursor.move), so an accelerated
    /// overshoot lands on the edge, where the filling picture's follow pans, never past it.
    static func step(dx: Double, dy: Double, dt: Double?, speed: Double = Acceleration.defaultSpeed, picture: CGSize) -> CGVector? {
        guard picture.width > 0, picture.height > 0 else { return nil }
        let g = Acceleration.gain(velocity: Acceleration.velocity(dx: dx, dy: dy, dt: dt), speed: speed)
        return CGVector(dx: g * dx / Double(picture.width), dy: -g * dy / Double(picture.height))
    }

    /// The locked pointer's acceleration (build 114): GCMouse's deltas are raw, with neither iPadOS's acceleration
    /// nor the Mac's tracking speed (the Mac takes absolute positions), so 1:1 felt slow. The shape is macOS's and
    /// libinput's: under `slow` points per second below 1× for precision, rising linearly to `top`× by `fast`, flat
    /// beyond; all of it times the Settings slider's factor. The numbers are a tuned guess, not a measured copy of
    /// Apple's tables: at the default (0.5, a MacBook trackpad at tracking speed 2 of 0…3 as the reference) a slow
    /// 50 pt/s move is 0.8×, a 600 pt/s sweep about 2×, a flick past 1500 pt/s 4×.
    enum Acceleration {
        /// Settings › This iPad › Pointer Speed, 0…1, stored under `key`.
        static let key = "Sill.pointerSpeed"
        static let title = "포인터 속도"
        static let footnote = "Sill 메뉴가 숨어 있을 때 연결한 트랙패드와 마우스로 움직이는 Mac 포인터의 빠르기입니다. 천천히 움직이면 정밀하게, 빠르게 움직이면 멀리 갑니다."
        static let defaultSpeed = 0.5
        static let slow = 100.0
        static let fast = 1500.0
        static let low = 0.8
        static let top = 4.0
        /// The slowest gap between two moves that still counts as one motion: a move after a pause is a slow one.
        static let longestGap = 0.1
        /// The shortest gap trusted (GCMouse can deliver two reports in one frame).
        static let shortestGap = 1.0 / 1000

        /// The slider's factor: 0.5× at 0, 1× at the default, 2× at 1 (a power of two either way).
        static func factor(speed: Double) -> Double { pow(2, (min(max(speed, 0), 1) - defaultSpeed) * 2) }

        /// Points per second of one move; 0 (the slow end) with no gap or after a pause.
        static func velocity(dx: Double, dy: Double, dt: Double?) -> Double {
            guard let dt, dt > 0, dt <= longestGap else { return 0 }
            return (dx * dx + dy * dy).squareRoot() / max(dt, shortestGap)
        }

        /// The gain at `velocity` points per second.
        static func gain(velocity: Double, speed: Double) -> Double {
            let ramp = min(max((velocity - slow) / (fast - slow), 0), 1)
            return factor(speed: speed) * (low + (top - low) * ramp)
        }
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

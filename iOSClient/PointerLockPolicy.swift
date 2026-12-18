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

    /// Settings › This iPad › Scroll Speed (build 116), 0…1, stored under `key`: a connected trackpad's and mouse's
    /// scroll, locked or not, apart from Pointer Speed. UIKit's scroll events come with iPadOS's own acceleration and
    /// only take the slider's factor; GCMouse's raw scroll (the lock's fallback, `LockedScroll`) takes `gain` as well.
    /// The curve is Acceleration's shape with a higher floor: a MacBook's trackpad scrolls a slow two-finger drag
    /// about 1:1 and throws a fast one far, then coasts. A tuned guess, like Acceleration's: at the default a slow
    /// scroll is 1.5×, a 600 pt/s one about 3.1×, a flick past 1500 pt/s 6×.
    enum ScrollSpeed {
        static let key = "Sill.scrollSpeed"
        static let title = "스크롤 속도"
        static let footnote = "연결한 트랙패드와 마우스로 Mac 화면을 스크롤하는 빠르기입니다. 포인터 속도와 따로 정합니다."
        static let defaultSpeed = 0.5
        static let low = 1.5
        static let top = 6.0
        /// The slider's value as stored.
        static var stored: Double { UserDefaults.standard.object(forKey: key) as? Double ?? defaultSpeed }

        /// The slider's factor: 0.5× at 0, 1× at the default, 2× at 1.
        static func factor(speed: Double) -> Double { Acceleration.factor(speed: speed) }

        /// GCMouse's raw scroll at `velocity` points per second: the curve times the slider's factor.
        static func gain(velocity: Double, speed: Double) -> Double {
            let ramp = min(max((velocity - Acceleration.slow) / (Acceleration.fast - Acceleration.slow), 0), 1)
            return factor(speed: speed) * (low + (top - low) * ramp)
        }
    }

    /// Where a scroll on the picture goes, a frame fraction. A finger's goes under the finger, locked or not, as a
    /// touch does anywhere on the glass (reference rows 8 and 10). A trackpad's, a wheel's and GCMouse's go at the Mac's
    /// pointer (`pointer`) while the pointer is locked, where iPadOS draws none and their own location means nothing
    /// (build 116). `under`: the place under the finger, or the scroll's own location; nil, nothing goes.
    static func scrollPlace(under: CGPoint?, pointer: CGPoint?, locked: Bool, finger: Bool) -> CGPoint? {
        if locked, !finger, let pointer { return pointer }
        return under
    }
}

/// GCMouse's scroll while the pointer is locked, as one gesture (build 116): GCMouse hands bare deltas, with no phases
/// and no momentum, so the first report begins a gesture, each later one changes it, and `quiet` seconds without one
/// end it with the speed it had, for the input view's coast (ScrollMomentum), as a UIKit scroll's lift does. Each
/// report is accelerated (ScrollSpeed.gain). Translations are in the drawn picture's points, added up since the began,
/// as a pan's are; GCMouse's scroll comes already turned the way iPadOS's Natural Scrolling says.
struct LockedScroll: Equatable {
    enum Step: Equatable {
        case began(CGPoint)
        case changed(CGPoint)
        case ended(velocity: CGPoint)
    }

    /// The silence that ends a gesture: a trackpad reports every few milliseconds while fingers move.
    static let quiet = 0.1

    private(set) var open = false
    private(set) var total = CGPoint.zero
    /// Points per second, smoothed over the last reports.
    private(set) var velocity = CGPoint.zero
    private var last: TimeInterval = 0

    /// One report at `now` (seconds). A report after the quiet ends the old gesture first.
    mutating func report(x: Double, y: Double, now: TimeInterval, speed: Double) -> [Step] {
        guard x != 0 || y != 0, x.isFinite, y.isFinite else { return [] }
        var steps: [Step] = []
        if let end = idle(now: now) { steps.append(end) }
        let dt: Double? = open ? now - last : nil
        let g = PointerLockPolicy.ScrollSpeed.gain(velocity: PointerLockPolicy.Acceleration.velocity(dx: x, dy: y, dt: dt), speed: speed)
        let d = CGPoint(x: g * x, y: g * y)
        last = now
        if !open {
            open = true
            total = d
            velocity = .zero
            steps.append(.began(total))
            return steps
        }
        let gap = max(dt ?? 0, PointerLockPolicy.Acceleration.shortestGap)
        let v = CGPoint(x: d.x / gap, y: d.y / gap)
        velocity = velocity == .zero ? v : CGPoint(x: (velocity.x + v.x) / 2, y: (velocity.y + v.y) / 2)
        total = CGPoint(x: total.x + d.x, y: total.y + d.y)
        steps.append(.changed(total))
        return steps
    }

    /// The end, once `quiet` has passed since the last report.
    mutating func idle(now: TimeInterval) -> Step? {
        guard open, now - last >= Self.quiet else { return nil }
        return close(velocity: velocity)
    }

    /// The lock ended mid-gesture: an end with no coast.
    mutating func cancel() -> Step? {
        guard open else { return nil }
        return close(velocity: .zero)
    }

    private mutating func close(velocity v: CGPoint) -> Step {
        open = false
        total = .zero
        velocity = .zero
        return .ended(velocity: v)
    }
}

/// Which of the locked pointer's two scrolls reaches the Mac (build 116). Apple documents nothing on whether UIKit
/// still hands a scene its trackpad's scroll events while the pointer is locked, so both are wired and the device
/// answers: once a UIKit scroll recognizer is asked to begin, UIKit's scroll (iPadOS's acceleration, phases, the
/// lift) is the one, for good, and GCMouse's scroll goes nowhere; until then GCMouse's does (LockedScroll). Never
/// both: the input view's one-scroll-at-a-time rule keeps them from overlapping, and a GCMouse gesture still open
/// when UIKit's first comes ends there.
struct LockedScrollPath: Equatable {
    enum Path: String { case uikit = "UIKit", gcmouse = "GCMouse" }

    private(set) var uikitDelivers = false
    /// The path last logged this lock, so the log says it once a lock.
    private var logged: Path?

    /// GCMouse's scroll may begin a gesture.
    var takesGCMouse: Bool { !uikitDelivers }

    /// UIKit handed a scroll event over while locked.
    mutating func uikitScrolled() { uikitDelivers = true }

    /// A gesture goes by `path`: true the first time this lock, for the log's one line.
    mutating func used(_ path: Path) -> Bool {
        guard logged != path else { return false }
        logged = path
        return true
    }

    /// A lock began or ended: the next gesture's path is logged again.
    mutating func lockChanged() { logged = nil }

    static func line(_ path: Path, speed: Double) -> String {
        switch path {
        case .uikit:
            return String(format: "locked scroll: UIKit continuous scroll events (iPadOS acceleration, phases, coast) ×%.2f", PointerLockPolicy.ScrollSpeed.factor(speed: speed))
        case .gcmouse:
            return String(format: "locked scroll: GCMouse scroll (gain %.2f…%.2f, end after %.0f ms quiet, coast)",
                          PointerLockPolicy.ScrollSpeed.gain(velocity: 0, speed: speed), PointerLockPolicy.ScrollSpeed.gain(velocity: .infinity, speed: speed), LockedScroll.quiet * 1000)
        }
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

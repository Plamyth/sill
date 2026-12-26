import CoreGraphics
import Foundation

/// A finger on the picture in Direct Touch, judged as macOS 27 judges a touch for an app that takes no touch
/// (TN3212, "Adopting gesture recognizers for Sidecar touch support", and the HIG's gesture table; build 113,
/// docs/macos27-touch-reference.md rows 1, 6, 8, 12, 13 and 55). One rule, the TN3212 state machine:
///
/// - a finger that lifts before `press` without moving `moveSlop` is a tap: a click;
/// - a finger that moves `moveSlop` before `press` is a scroll, with its phases and its coast (InputOverlay's pan);
/// - a finger held `press` without moving `moveSlop` is held: the Mac's pointer goes under it and a ring shows
///   that it is grabbed (`ringShown`). Lifted where it was, a right click at the lift; moved past `slop`, a left
///   drag from where it was pressed to where it lifts, which moves a window, drops a file or selects text.
///
/// `verdict` is that rule as a function of travel and time; InputOverlay's three recognizers carry it out with
/// these same numbers (the tap; the long press's `minimumPressDuration` `press` and `allowableMovement`
/// `moveSlop`; the pan, which UIKit begins at 10 pt, `EdgeRecognizers.panHysteresis`), and this struct keeps the
/// held finger's part. Issue #178's Hold, Then Drag (0.45 s, 8 pt) and the native long press are one state
/// here; build 113 moved the wait to the reference's 0.5 s (row 6) and the scroll slop to UIKit's 10 pt (row 55).
///
/// The native long press opens the menu while the finger is still down and turns into a drag if it then moves
/// (row 7). That needs Esc to close the menu before the drag, and an Esc where no menu opened goes to the app
/// (a full-screen video leaves full screen, a sheet cancels), so here the right click waits for the lift, the only
/// moment that tells it from a drag; the ring says the finger is held meanwhile.
///
/// Behind a switch of this device's own, Settings › This iPad (This iPhone) › Hold, Then Drag (`key`), on
/// unless turned off (`defaultOn`; Noah, 2026-11-20). Off, the hold is a right click at once, TN3212's
/// `rightMouseDown` at the hold, and the finger's moves and lift send nothing (`began(at:drags:)`).
///
/// Pure: CoreGraphics only, checked in Tests/checks/touch-judge. InputOverlay's long press feeds it, with the
/// switch as each hold begins (`StreamClient.holdThenDragOn`), and sends what it returns.
struct TouchHold {
    /// How long a finger is held before it is held (`UILongPressGestureRecognizer.minimumPressDuration`). The
    /// reference's starting value (row 6: no Apple document gives one; 0.5 s, to be tuned on glass).
    static let press: TimeInterval = 0.5
    /// How far a finger may move before `press` and still be a tap or a hold; past it, a scroll. UIKit's own pan
    /// hysteresis and long-press `allowableMovement` (10 pt), the reference's row 55.
    static let moveSlop: CGFloat = 10
    /// How far the held finger moves, in points, before it drags rather than right-clicks.
    static let slop: CGFloat = 8

    /// The decision of TN3212's rule for a finger that has moved at most `travel` points from where it landed,
    /// `elapsed` seconds after it landed, lifted or still down.
    enum Verdict: Equatable {
        /// Not yet decided: still down, under `press`, under `moveSlop`.
        case pending
        /// A click.
        case tap
        /// The Mac's scroll, phased, with its coast.
        case scroll
        /// Held: a right click at the lift, a drag if it moves (or a right click at once with the switch off).
        case hold
    }

    /// `travel` is the farthest the finger got from its landing before `press` (moving after it was held is the
    /// held finger's own business: `moved(to:)`).
    static func verdict(travel: CGFloat, elapsed: TimeInterval, lifted: Bool) -> Verdict {
        if travel > moveSlop { return .scroll }
        if elapsed >= press { return .hold }
        return lifted ? .tap : .pending
    }

    /// The coast after a flick, in velocity kept per millisecond: iOS's own normal deceleration rate
    /// (`UIScrollView.DecelerationRate.normal`, 0.998), the reference's row 9 starting point. ScrollMomentum
    /// takes it per tick of its display link (`decayPerTick`).
    static let momentumDecayPerMillisecond = 0.998
    static func decayPerTick(rate: Double) -> Double { pow(momentumDecayPerMillisecond, 1000 / rate) }

    /// The UserDefaults key of Hold, Then Drag (`@AppStorage` in the Settings panel). `-Sill.holdThenDrag 0`
    /// turns it off for one run, `1` on, in the normal app too. Never sent to the Mac.
    static let key = "Sill.holdThenDrag"
    /// The switch's default: on (Noah, 2026-11-20).
    static let defaultOn = true

    // MARK: Words

    /// The switch's title in the Settings panel.
    static let title = "길게 누른 후 드래그"
    /// Under the switch, on or off.
    static let footnote = "길게 누르면 손가락 아래에 작은 원이 나타납니다. 그대로 움직이면 창이나 파일, 선택 영역을 드래그하고, 움직이지 않고 떼면 오른쪽 클릭합니다. 이 설정을 끄면 길게 누르는 즉시 오른쪽 클릭합니다."

    /// What goes to the Mac, in the overlay's points.
    enum Send: Equatable {
        case leftDown(CGPoint)
        case move(CGPoint)
        case leftUp(CGPoint)
        case rightClick(CGPoint)
    }

    private var start: CGPoint?
    private var last = CGPoint.zero
    private(set) var isDragging = false

    var isHeld: Bool { start != nil }
    /// The grabbed ring shows under the finger: from the hold to the lift, while the finger can still drag.
    var ringShown: Bool { start != nil }

    /// The hold recognized at `point`, where the overlay has already put the Mac's pointer. With Hold, Then
    /// Drag off (`drags` false), a right click there at once, and nothing is held, so the finger's moves, its
    /// lift and a cancel send nothing; on, nothing yet: the moves and the lift decide.
    mutating func began(at point: CGPoint, drags: Bool) -> [Send] {
        guard drags else { return [.rightClick(point)] }
        start = point
        last = point
        return []
    }

    mutating func moved(to point: CGPoint) -> [Send] {
        guard let start else { return [] }
        last = point
        if isDragging { return [.move(point)] }
        guard hypot(point.x - start.x, point.y - start.y) > Self.slop else { return [] }
        isDragging = true
        return [.leftDown(start), .move(point)]
    }

    /// The lift: a drag's last move goes over the place it drops on before the button comes up, so the app under
    /// it sees the drag arrive there (row 13); a hold that never moved right-clicks where it was pressed.
    mutating func ended(at point: CGPoint) -> [Send] {
        guard let start else { return [] }
        defer { reset() }
        return isDragging ? [.move(point), .leftUp(point)] : [.rightClick(start)]
    }

    /// The hold was cancelled, or a three-finger stroke silenced it: a drag's button goes up where the
    /// finger was last, and nothing is clicked.
    mutating func cancelled() -> [Send] {
        guard start != nil else { return [] }
        defer { reset() }
        return isDragging ? [.leftUp(last)] : []
    }

    private mutating func reset() {
        start = nil
        isDragging = false
    }
}

/// Two taps that make a double click (rows 3, 4, 5 and 16): the Mac counts a second click within 0.35 s and 12 of
/// its points of the first (the host's `InputInjector.multiClickInterval` and `multiClickSlop`), and a finger never
/// lands twice on the same point. A tap within `interval` of the last and within `snap` points of it on the iPad
/// goes out where the last one did, so the Mac counts it. Pure, checked in Tests/checks/touch-judge.
struct TapSnap {
    static let interval: TimeInterval = 0.35
    /// A finger's spread on glass: what two taps on one word or one icon miss each other by.
    static let snap: CGFloat = 16

    static func aim(landing: CGPoint?, lift: CGPoint) -> CGPoint {
        guard let landing, hypot(lift.x - landing.x, lift.y - landing.y) <= TouchHold.moveSlop else { return lift }
        return CGPoint(x: landing.x + (lift.x - landing.x) * 0.25, y: landing.y + (lift.y - landing.y) * 0.25)
    }

    private var last: (point: CGPoint, at: TimeInterval)?

    /// Where a tap at `point`, recognized at `time`, goes out.
    mutating func place(_ point: CGPoint, at time: TimeInterval) -> CGPoint {
        if let last, time >= last.at, time - last.at <= Self.interval,
           hypot(point.x - last.point.x, point.y - last.point.y) <= Self.snap {
            self.last = (last.point, time)
            return last.point
        }
        last = (point, time)
        return point
    }
}

/// Two fingers tapped twice, the trackpad's smart zoom (row 21): a Mac that takes the pinch gets a pinch in that
/// doubles the content where the fingers are, and the next one gets it back (a pinch out by half); a Mac that does
/// not takes ⌘= and ⌘-, the zoom shortcuts. Pure.
struct SmartZoom {
    /// The pinch's steps: four, so an app that follows the pinch animates.
    static let steps = 4
    private(set) var zoomedIn = false

    /// The magnification each step sends, in `NSEvent.magnification`'s unit, and flips the state.
    mutating func toggle() -> [Double] {
        let total = zoomedIn ? -0.5 : 1.0
        zoomedIn.toggle()
        return Array(repeating: total / Double(Self.steps), count: Self.steps)
    }

    /// The shortcut for a Mac without the pinch: ⌘= (HID 0x2E) in, ⌘- (0x2D) out, and flips the state.
    mutating func key() -> UInt16 {
        defer { zoomedIn.toggle() }
        return zoomedIn ? 0x2D : 0x2E
    }
}

/// An iPad's fingers on the picture, by count (build 113, 2026-12-17, with iPadOS's multitasking and productivity
/// gestures turned off on the iPad): three fingers are iPadOS's own editing gestures, sent as the Mac's keys (pinch copy,
/// a second pinch within `doublePinch` cut, spread paste, swipe left undo, swipe right redo, a double tap undo); four
/// fingers are the Mac's system gestures, as macOS Trackpad settings' four-finger choices (up Mission Control, down App
/// Exposé, left and right Spaces, a thumb and three pinching Apps, spreading Show Desktop), which the host plays as
/// their shortcuts (GestureChords). A three-finger tap sends nothing: iPadOS's shortcut menu there would cover the picture
/// and every item of it already has its gesture. Pure, as a table: checked in Tests/checks/touch-judge.
struct FingerMap {
    enum Action: Equatable {
        case keys(SystemShortcuts.Shortcut)
        case mac(TrackpadGestures.Gesture)
    }
    static let doublePinch: TimeInterval = 0.6
    static let copy = SystemShortcuts.Shortcut(input: "c", modifiers: SystemShortcuts.command, usage: 0x06, name: "⌘C")
    static let cut = SystemShortcuts.Shortcut(input: "x", modifiers: SystemShortcuts.command, usage: 0x1B, name: "⌘X")
    static let paste = SystemShortcuts.Shortcut(input: "v", modifiers: SystemShortcuts.command, usage: 0x19, name: "⌘V")
    static let undo = SystemShortcuts.Shortcut(input: "z", modifiers: SystemShortcuts.command, usage: 0x1D, name: "⌘Z")
    static let redo = SystemShortcuts.Shortcut(input: "z", modifiers: SystemShortcuts.command | SystemShortcuts.shift, usage: 0x1D, name: "⌘⇧Z")

    /// The table: each count and gesture with what it does. A pinch's second within `doublePinch` is a cut (`action`).
    static let table: [(fingers: Int, gesture: TrackpadGestures.Gesture, action: Action)] = [
        (3, .pinch, .keys(copy)), (3, .spread, .keys(paste)),
        (3, .swipeLeft, .keys(undo)), (3, .swipeRight, .keys(redo)),
        (4, .swipeUp, .mac(.swipeUp)), (4, .swipeDown, .mac(.swipeDown)),
        (4, .swipeLeft, .mac(.swipeLeft)), (4, .swipeRight, .mac(.swipeRight)),
        (4, .pinch, .mac(.pinch)), (4, .spread, .mac(.spread)),
    ]
    /// Taps of three fingers: two, undo.
    static func tap(count: Int) -> SystemShortcuts.Shortcut? { count == 2 ? undo : nil }

    private var lastPinch: TimeInterval?

    /// What a decided stroke does: nil for a count and gesture the table has none of (three fingers up or down).
    mutating func action(for gesture: TrackpadGestures.Gesture, fingers: Int, at time: TimeInterval) -> Action? {
        guard let row = Self.table.first(where: { $0.fingers == fingers && $0.gesture == gesture }) else { return nil }
        guard fingers == 3 else { return row.action }
        if gesture == .pinch {
            if let last = lastPinch, time >= last, time - last <= Self.doublePinch { lastPinch = nil; return .keys(Self.cut) }
            lastPinch = time
            return row.action
        }
        lastPinch = nil
        return row.action
    }

    /// Settings' and the tour's one line, and where iPadOS's own gestures are turned off.
    static let line = "세 손가락은 편집(오므리기 복사·두 번 오려두기·벌리기 붙여넣기·좌우 쓸기 실행 취소와 다시 실행), 네 손가락은 Mac 화면 전환입니다."
    /// A connected trackpad's three and four fingers (build 116): iPadOS takes them before any app (app switching, the
    /// Home Screen), and no public API lets an app have them, so Settings says where the Mac's own go instead.
    static let trackpad = "트랙패드 세·네 손가락은 iPad가 먼저 씁니다. Mission Control ⌃↑ / Spaces ⌃←→ 키나 화면 네 손가락을 쓰세요."
    static let iPadSettings = "iPad 설정 › 멀티태스킹 및 제스처에서 멀티태스킹 제스처, 생산성 제스처, ‘모서리에서 손가락으로 쓸어넘기기’를 끄면 iPadOS가 가져가지 않습니다. 아래 왼쪽 모서리에서 조금 안쪽(가장자리에서 손가락 하나 반쯤)에서 대각선 위로 쓸면 Mac 스크린샷, 아래 오른쪽은 Mac 스크린샷 도구입니다. Stage Manager에서는 창 모서리의 크기 조절 손잡이가 가져가지 않도록 모서리 끝 대신 조금 안쪽에서 쓰세요."
}

/// One finger from a bottom corner of the picture, up and inward on the diagonal (build 113; iPadOS's "Corner swipe",
/// screenshot and Quick Note, which Sill asks the user to turn off): the Mac's screenshots. The bottom-left corner sends
/// ⌘⇧3, every Mac display to a file on its desktop (no public key takes one display alone: the shown display only, at
/// its own resolution and back to the iPad too, is the host's, the plan's H7); the bottom-right corner sends ⌘⇧5, the
/// Mac's screenshot tool (the Mac's Quick Note is 🌐Q, and no Globe key goes). It is judged inside the Dock's stroke
/// (DockScrub), which owns a finger landing in the bottom band: moving along the bottom stays the Dock's, the diagonal
/// gives the Dock's stroke up and takes the shot. Points are the picture view's. Pure: checked in Tests/checks/touch-judge.
enum CornerSwipe: Equatable {
    case screenshot, screenshotTool

    /// The corner's square, and how far the finger goes before it is judged.
    static let band: CGFloat = 60
    static let travel: CGFloat = 24
    /// How far in from each side the square starts (build 115): Stage Manager's resize handle sits at each bottom corner
    /// of the window and takes a finger that lands on it, and 114's size lock did not stop it. 44 pt is the handle's
    /// touch target, Apple's minimum for one (Human Interface Guidelines, Buttons: 44×44 pt), so the square, 44 to
    /// 104 pt in, is clear of it. Settings says so (FingerMap.iPadSettings).
    static let handle: CGFloat = 44

    /// Whether a finger landing at `point` is in a bottom corner's square, `handle` in from the side.
    static func inCorner(_ point: CGPoint, in size: CGSize) -> Bool {
        guard size.width > 2 * (handle + band), size.height > band, point.y >= size.height - band else { return false }
        return (point.x >= handle && point.x <= handle + band) || (point.x <= size.width - handle && point.x >= size.width - handle - band)
    }

    /// The finger that landed at `start` has moved by `moved`: the shot once it went `travel` up and inward between
    /// about 27° and 63° (neither axis under half the other); nil while it has not, or when it went another way.
    static func judge(start: CGPoint, moved: CGVector, in size: CGSize) -> CornerSwipe? {
        guard inCorner(start, in: size), hypot(moved.dx, moved.dy) >= travel, moved.dy < 0 else { return nil }
        let left = start.x < size.width / 2
        guard left ? moved.dx > 0 : moved.dx < 0 else { return nil }
        let x = abs(moved.dx), y = abs(moved.dy)
        guard x >= 0.5 * y, y >= 0.5 * x else { return nil }
        return left ? .screenshot : .screenshotTool
    }

    var shortcut: SystemShortcuts.Shortcut {
        self == .screenshot ? SystemShortcuts.all.first { $0.name == "⌘⇧3" }! : SystemShortcuts.all.first { $0.name == "⌘⇧5" }!
    }
    var notice: String { self == .screenshot ? "Mac 스크린샷을 찍었습니다(Mac 데스크탑에 저장)." : "Mac 스크린샷 도구를 열었습니다." }
    /// The left corner's notice on a Mac that takes the one-display screenshot (`MacParity.screenshot`, kind 52).
    static let requestedNotice = "보고 있는 Mac 화면을 찍는 중입니다. Mac 데스크탑에 저장하고 이 iPad로도 보냅니다."
}

/// One finger swiping in from an edge of the picture, the MacBook Pro's edge swipes (rows 28 and 29), while the
/// Mac's own screen fills the iPad: from the top edge down, the pointer goes to the top of the Mac's screen, where
/// a hidden menu bar shows; from the right edge in, a click on the menu bar's clock, which opens Notification
/// Center. The bottom edge is the Mac's Dock (DockScrub, row 27); the left edge is Stage Manager's. With the menu
/// away the top edge is deferred (FullScreenPolicy.deferredEdges), so these come before iPadOS's own top swipes. Pure.
enum MacEdgeSwipe: Equatable {
    case menuBar
    case notificationCenter
    /// The top edge's right quarter, down, on a Mac that takes the Globe key (`MacParity.globeKey`): 🌐C, the Mac's Control
    /// Center (row 30). On a Mac that does not, that quarter is the menu bar's like the rest of the top edge.
    case controlCenter

    /// How wide the top edge's Control Center part is, from the right, as a fraction of the pane.
    static let controlCenterFraction: CGFloat = 0.25

    /// How far in from an edge a finger may land and still swipe in from it, in points.
    static let band: CGFloat = 32

    /// The edge swipe a one-finger pan is, from where it landed (`start`) and how far it has gone (`travel`), in a
    /// pane of `size`; nil for a scroll. It goes away from the edge more than along it.
    static func judge(start: CGPoint, travel: CGVector, in size: CGSize, controlCenter: Bool = false) -> MacEdgeSwipe? {
        guard size.width > 0, size.height > 0 else { return nil }
        if start.y <= band, travel.dy > 0, travel.dy > abs(travel.dx) {
            return controlCenter && start.x >= size.width * (1 - controlCenterFraction) ? .controlCenter : .menuBar
        }
        if start.x >= size.width - band, travel.dx < 0, -travel.dx > abs(travel.dy) { return .notificationCenter }
        return nil
    }

    /// Where the clock is clicked, as a fraction of a frame of `videoSize` pixels: 30 pixels in from the right and
    /// 12 down, inside the clock at the menu bar's right end whether the frame is 1 or 2 pixels a point.
    static func clock(videoSize: CGSize) -> (x: Double, y: Double)? {
        guard videoSize.width > 60, videoSize.height > 24 else { return nil }
        return (Double(1 - 30 / videoSize.width), Double(12 / videoSize.height))
    }
}

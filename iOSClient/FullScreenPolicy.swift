import CoreGraphics
import Foundation

/// Full screen (docs/full-screen-plan.md): Sill's whole interface on the device hidden, so the Mac's picture
/// gets the screen, with nothing of Sill's left on it. Noah's design after trying the first build on his iPad
/// mini and iPhone 15 Pro (2026-11-12): Settings › Full Screen is the one way in ("remove the side swipe to
/// start full screen and just have it be invoked from the button in settings"); a swipe in from the left edge
/// brings the interface back, and so does a shake while Shake to Show Controls is on ("a toggle in settings to
/// enable/disable shake to revert"); and the ways back that need no hand at the edge (VoiceOver's action and
/// escape gesture, the pointer held at the edge, the interface coming back by itself whenever it is needed).
/// While the interface shows nothing of full screen listens to a touch.
///
/// The rules here, pure (Foundation and CoreGraphics only, with DuoPosture.swift's split and PhonePortraitLayout.swift
/// for the preview's cut; Tests/checks/full-screen): `ChromeLevel`, how much
/// shows; `EdgeSwipe`, which touch at the left edge is a swipe in and when it is let go; `EdgeReveal`, how far
/// the interface has come and whether it finishes or springs back; `RevealCut`, the preview's cut over the
/// picture's place in each layout; `EdgeDwell`, the pointer at the left edge; `FullScreenPolicy`, when it is offered, when the
/// interface comes back by itself, the shake, the hint, the Settings rows' place, where the picture goes, and
/// every word. The glue is RevealEdgePan.swift (the swipe in's recognizer on the window) and FullScreen.swift;
/// StreamScreen and PortraitStreamScreen draw it.

// MARK: - How much of the interface shows

/// How much of Sill's interface shows. One level: everything, or nothing but the picture (Noah, 2026-11-12).
/// His earlier idea (issue #279) has two upright: first the trackpad goes (the picture grows into its room,
/// #280), then the rest. That level would go between these two, its own raw value 1, and the two functions
/// below are the only places that step: a hide from `.shown` upright would give it, a hide from it `.hidden`;
/// the swipe in from `.hidden` gives it back, and from it `.shown`. Each layout draws the levels it knows
/// (StreamScreen's `chromeHidden`).
enum ChromeLevel: Int, Comparable, CaseIterable {
    /// Every control, as before.
    case shown = 0
    /// Nothing of Sill's: the picture alone, in `FullScreenPolicy.room`.
    case hidden = 2

    static func < (a: ChromeLevel, b: ChromeLevel) -> Bool { a.rawValue < b.rawValue }

    /// The level Settings › Full Screen leads to from this one.
    var afterHide: ChromeLevel { .hidden }

    /// The level the swipe in from the left edge (or a shake, an action, the pointer) leads to from this one.
    var afterReveal: ChromeLevel { .shown }
}

// MARK: - The show: a swipe in from the left edge

/// The swipe in's start (RevealEdgePan): which touch at the left edge of Sill's window is a swipe in, judged
/// as early as it can be, fed one touch's samples from its landing (x from the window's left edge, y down, t in
/// seconds). Sill's own rule, not the system's edge recognizer: on the window, UIScreenEdgePanGestureRecognizer
/// read the device's upright left edge as "left" whichever way it was held, and failed every swipe from the
/// interface's left edge on its side (Noah's iPad mini and iPhone 15 Pro, 2026-11-12); in the window's own
/// space this is the interface's left edge in every orientation.
///
/// One finger, alone, that lands within `band` of the left edge (or within the window's left safe-area inset,
/// where that is wider: an iPhone on its side keeps 59 pt clear of the picture there, and a thumb coming over
/// the bezel is first seen anywhere in it), and once it has moved `judgeAfter` sets off to the right, no
/// steeper than 45°. Anything else is let go and goes on to the Mac whole: a touch further in at its landing,
/// a second finger, a drag left, up or down, a finger still or not yet judged `decideWithin` after it landed.
/// The cost: a drag to the right that starts inside the band while the interface is hidden brings it in and
/// never reaches the Mac (the system's recognizer took only fingers that came over the bezel).
///
/// The numbers (docs/full-screen-plan.md, "The numbers"): `band` 24 pt, where Noah's swipes in were first seen
/// (0 to 9 pt upright, up to 21 pt at speed on the iPad on its side); `judgeAfter` 8 pt, before a pan's own
/// 10 pt, so a drag that is let go is not even late; `decideWithin` 0.3 s, before a long press's 0.45 s.
struct EdgeSwipe: Equatable {
    static let band: Double = 24
    static let judgeAfter: Double = 8
    static let decideWithin: Double = 0.3

    /// The band for a window whose left safe-area inset is `leftInset`.
    static func reach(leftInset: Double) -> Double { max(band, leftInset) }

    /// Why a touch is not a swipe in, for the console and the check.
    enum Reason: String, Equatable {
        /// It landed further in than the band.
        case outsideBand = "landed further in than the band"
        /// Another finger came down, or was down already.
        case secondTouch = "a second finger"
        /// It set off to the left, or straight up or down.
        case notRightward = "did not set off to the right"
        /// To the right, but steeper than 45°.
        case steep = "set off steeper than 45°"
        /// Not judged `decideWithin` after it landed (a still finger, a press).
        case tooLong = "had not set off by 0.3 s"
        /// It lifted before it was judged (a tap at the edge).
        case lifted = "lifted before it set off"
        /// The system took the touch.
        case cancelled = "cancelled"
    }

    enum Verdict: Equatable {
        case undecided
        case swipe
        case notASwipe(Reason)

        var decided: Bool { self != .undecided }
    }

    private(set) var landing: (x: Double, y: Double, t: Double)?
    private(set) var last: (x: Double, y: Double, t: Double)?
    private(set) var verdict: Verdict = .undecided

    init() {}

    static func == (a: EdgeSwipe, b: EdgeSwipe) -> Bool {
        a.verdict == b.verdict && a.landing?.x == b.landing?.x && a.landing?.y == b.landing?.y && a.landing?.t == b.landing?.t
    }

    /// One finger landed `x` from the left edge, with nothing else down (`alone`), in a window whose band is
    /// `band` (`EdgeSwipe.reach(leftInset:)`).
    mutating func began(x: Double, y: Double, t: Double, band: Double, alone: Bool = true) -> Verdict {
        guard verdict == .undecided, landing == nil else { return verdict }
        landing = (x, y, t)
        last = (x, y, t)
        if !alone { verdict = .notASwipe(.secondTouch) } else if x > band { verdict = .notASwipe(.outsideBand) }
        return verdict
    }

    /// It moved (each coalesced sample, in order): judged once it is `judgeAfter` from its landing on either
    /// axis.
    mutating func moved(x: Double, y: Double, t: Double) -> Verdict {
        guard verdict == .undecided, let landing else { return verdict }
        last = (x, y, t)
        if t - landing.t > Self.decideWithin { verdict = .notASwipe(.tooLong); return verdict }
        let dx = x - landing.x, dy = y - landing.y
        guard max(abs(dx), abs(dy)) >= Self.judgeAfter else { return verdict }
        if dx <= 0 { verdict = .notASwipe(.notRightward) } else if abs(dy) > dx { verdict = .notASwipe(.steep) } else { verdict = .swipe }
        return verdict
    }

    /// It lifted before it was judged.
    mutating func ended(x: Double, y: Double, t: Double) -> Verdict {
        guard verdict == .undecided, landing != nil else { return verdict }
        last = (x, y, t)
        verdict = .notASwipe(.lifted)
        return verdict
    }

    /// Another finger came down.
    mutating func another() -> Verdict {
        if verdict == .undecided { verdict = .notASwipe(.secondTouch) }
        return verdict
    }

    /// The system took the touch.
    mutating func cancelled() -> Verdict {
        if verdict == .undecided { verdict = .notASwipe(.cancelled) }
        return verdict
    }

    /// The clock, with no new sample: a finger not judged `decideWithin` after it landed is let go.
    mutating func tick(t: Double) -> Verdict {
        if verdict == .undecided, let landing, t - landing.t > Self.decideWithin { verdict = .notASwipe(.tooLong) }
        return verdict
    }

    /// The console's numbers: where it landed, where it was last seen, how long after (Debug builds, `reveal:`
    /// lines).
    var numbers: String {
        guard let landing, let last else { return "no samples" }
        return String(format: "landed %.1f pt from the left edge (y %.0f), last seen %.1f pt right and %.1f pt %@ of it, %.0f ms",
                      landing.x, landing.y, last.x - landing.x, abs(last.y - landing.y), last.y >= landing.y ? "below" : "above",
                      (last.t - landing.t) * 1000)
    }
}

/// The rest of the swipe in, once it has begun: the interface follows the finger, its progress the finger's
/// travel across the screen, and at the lift it finishes or springs back by distance and speed, as a
/// navigation's swipe back does. The travel is the pan's translation, which counts from where the pan began
/// (10 pt and more past the landing: 13 to 65 pt on Noah's devices), the feel he tried and kept.
enum EdgeReveal {
    /// The interface comes all the way by itself past a third of the screen's width (with the lift's speed
    /// carrying it on for `coast`)...
    static let share: Double = 1.0 / 3
    static let coast: Double = 0.15
    /// ...and never further than this: a third of an iPad's width, or of an iPhone's on its side, is further
    /// than a thumb at the edge reaches (Noah's devices, 2026-11-12: the first build's swipe in came in on the
    /// iPhone upright, 131 pt, and nowhere else: 284 pt on its side, 248 and 378 pt on the iPad mini).
    static let pull: Double = 80
    /// ...or at a flick in: this fast to the right, once it has moved `flickTravel`.
    static let flickSpeed: Double = 300
    static let flickTravel: Double = 12
    /// Moving back toward the edge at the lift this fast springs back, however far it came.
    static let backSpeed: Double = 200

    /// How far the interface has come in, 0…1: the finger's travel over the screen's width.
    static func progress(translation: Double, width: Double) -> Double {
        guard width > 0 else { return 0 }
        return min(max(translation / width, 0), 1)
    }

    /// How far the finger comes before the interface finishes by itself: a third of the width, `pull` at most.
    static func distance(width: Double) -> Double { min(share * width, pull) }

    /// At the lift: whether the interface comes the rest of the way in (true) or springs back out.
    static func finishes(translation: Double, velocity: Double, width: Double) -> Bool {
        guard width > 0 else { return false }
        if velocity <= -backSpeed { return false }
        if velocity >= flickSpeed, translation >= flickTravel { return true }
        return translation + coast * max(velocity, 0) >= distance(width: width)
    }
}

/// The swipe in's preview (StreamScreen's `revealPreview`) is the shown interface coming in with the finger over
/// the hidden picture. Until the controls land it draws them with the background they sit on and nothing of the
/// picture's place: no pane, rim, margin or room's black over the hidden picture (Noah,
/// 2026-11-12, on the try builds: "a bezel for the virtual display that shows above the controls as you swipe
/// in", "the bottom of it has a small black bar below it", "Ideally, no bezel gets rendered above or below the
/// controls until they are fully summoned", and on an iPhone upright "just a touch of black above the UI buttons
/// on iPhone in portrait to make it look uniform"). Each layout gives its place from its own geometry, never from
/// the picture: a pane at the video's shape is narrower or shorter than its room (an iPhone upright with Larger
/// Picture and a tall window showed the room's black beside it, 2026-11-12). The layouts draw nothing in the place
/// and their black only at `shown`, by construction: no mask over a drawn pane, which a measurement a frame late
/// let flash (Noah, on an iPhone on its side: "something quickly renders below the UI … very jarring").
/// - Landscape: everything under the top bar, which carries its own background (`Palette.bar`), so the cut ends
///   at its bottom edge, and the pane, its margin and the black round it all go.
/// - The halves (an iPad upright, the Duo's inner display upright, the laptop pose): everything over the
///   controls' block (`DuoPosture.PortraitSplit.controls`): the picture's half with the pane's margin, and the
///   laptop pose's fold. The block's own top margin, the black above the window bar, stays, as once they land.
/// - A phone upright and the Duo's cover upright (`PhonePortraitLayout`): everything over the bottom of the
///   picture's room (`picture`, Larger Picture's room too, whatever the video). The gap above row 1 stays black,
///   24 pt to the buttons, the shown layout's own.
enum RevealCut {
    /// Where the picture's place is in a layout: everything under a line (a bar's bottom edge), or over one
    /// (where the black the controls sit on begins).
    enum Place: Equatable {
        case under(CGFloat)
        case over(CGFloat)
    }

    /// Landscape: under the top bar, `barHeight` tall (StreamScreen's `BarMetrics.height`, the fold cleared).
    static func landscape(barHeight: CGFloat) -> Place { .under(barHeight) }
    /// The halves: over the controls' block.
    static func halves(_ split: DuoPosture.PortraitSplit) -> Place { .over(split.controls) }
    /// A phone upright: over the bottom of the picture's room.
    static func phone(_ layout: PhonePortraitLayout) -> Place { .over(layout.picture.maxY) }

    /// The cut in a preview of `size`: the place across the whole width, from its line to the far edge.
    static func cut(_ place: Place, in size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        switch place {
        case .under(let line):
            let top = min(max(line, 0), size.height)
            return CGRect(x: 0, y: top, width: size.width, height: size.height - top)
        case .over(let line):
            let bottom = min(max(line, 0), size.height)
            return CGRect(x: 0, y: 0, width: size.width, height: bottom)
        }
    }

    /// What the preview draws: the rest of it, the controls with the background they sit on (the upright layouts
    /// draw their black exactly here; landscape's bar carries its own).
    static func shown(_ place: Place, in size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        let cut = cut(place, in: size)
        switch place {
        case .under: return CGRect(x: 0, y: 0, width: size.width, height: cut.minY)
        case .over: return CGRect(x: 0, y: cut.maxY, width: size.width, height: size.height - cut.maxY)
        }
    }
}

// MARK: - The pointer pushed against the left edge

/// A trackpad's or mouse's pointer on an iPad, held against the left edge while the interface is hidden: it
/// comes back after `dwell` with the pointer at most `edge` from the edge, as iPadOS's own edges reveal what
/// they hold. iPadOS reports no push past the edge (the pointer stops there), so it is a dwell: the pointer
/// came to the edge and stayed. A Pencil's hover never counts.
struct EdgeDwell: Equatable {
    static let edge: Double = 1
    static let dwell: Double = 0.5

    /// Since when the pointer has been at the edge, nil while it is not.
    private(set) var since: Double?
    /// It fired this stay at the edge: the next needs the pointer to leave first.
    private(set) var fired = false

    /// The pointer is at `x` (from the screen's left edge) at `t`. True when the interface should come now
    /// (its `dwell` has run; the glue also asks `check` when no event comes, since a still pointer sends none).
    mutating func hover(x: Double, t: Double, pencil: Bool) -> Bool {
        guard !pencil, x <= Self.edge else {
            since = nil
            fired = false
            return false
        }
        if since == nil { since = t }
        return check(t: t)
    }

    /// The pointer left the picture, or the hover ended.
    mutating func ended() {
        since = nil
        fired = false
    }

    /// Whether the dwell has run by `t`; true once per stay.
    mutating func check(t: Double) -> Bool {
        guard let since, !fired, t - since >= Self.dwell else { return false }
        fired = true
        return true
    }
}

// MARK: - The keyboard's way in

/// ⌃⌥⌘S: the way in and out for Sill's interface from a hardware keyboard, beside the swipe in from the left edge
/// (docs/ccr-ipad-mac-parity-plan.md, P1). Three modifiers and the S of Sill, so it never collides with a Mac
/// shortcut a person types into the picture and iPadOS keeps none of it; the stream's input view takes it before
/// it would go to the Mac, and sends the Mac nothing for the S (InputOverlayView.forward).
enum SillMenuChord {
    /// The S key's USB HID usage.
    static let usage: UInt16 = 0x16
    /// UIKeyModifierFlags' bits (as `UInt64(key.modifierFlags.rawValue)` has them): ⇧ 0x20000, ⌃ 0x40000, ⌥ 0x80000,
    /// ⌘ 0x100000. Caps Lock and the keypad's bit never count.
    private static let counted: UInt64 = 0x20000 | 0x40000 | 0x80000 | 0x100000
    private static let wanted: UInt64 = 0x40000 | 0x80000 | 0x100000

    static func matches(usage: UInt16, modifiers: UInt64) -> Bool {
        usage == Self.usage && modifiers & counted == wanted
    }
}

// MARK: - Two fingers from the top (the iPad)

/// The iPad's way in and out for Sill's menu by hand (Noah, 2026-12-17): two fingers drawn down from the top edge of
/// the screen bring it in, two fingers pushed up put it away. Not the left edge any more: on an iPad that edge is
/// Stage Manager's. Two fingers on the picture are the Mac's scroll, so the way in starts only in a band along the
/// top (`band`, below the window's top inset): a two-finger drag that lands further down scrolls the Mac as before,
/// and one that lands in the band never reaches it. While the menu shows, a two-finger push up closes it wherever it
/// starts (the Mac's scroll gives way then); down or sideways it still scrolls. One finger is never this rule's, and
/// nothing happens while something is open over the stream (Settings, a drawer, a pull-down).
///
/// The recognizer (MenuSwipePan) holds a stroke only while it may still be this one: a landing below the band with the
/// menu away is let go at once (`holdsAtLanding`), so a tap on the Mac's Dock at the bottom of the screen waits for
/// nothing. A stroke it holds is judged once its two fingers' middle has moved `judgeAfter` (`judge`), and the menu
/// comes or goes at the lift past `distance`, or a quick flick past `flickTravel` (`completes`).
enum TwoFingerMenuSwipe {
    static let band: Double = 48
    /// Judged as soon as the swipe in from the left edge is, and let go as soon.
    static let judgeAfter = EdgeSwipe.judgeAfter
    static let decideWithin = EdgeSwipe.decideWithin
    /// How long after the first finger the second may land and still make it two.
    static let pairWithin: Double = 0.15
    static let distance: Double = 60
    static let flickTravel: Double = 20
    static let flickSpeed: Double = 400

    enum Verdict: Equatable {
        /// Bring the menu in.
        case open
        /// Put it away.
        case close
        /// Not the menu's: the Mac's scroll, as before.
        case macScroll
        /// Not two fingers, or something open: this rule says nothing.
        case notApplicable
    }

    /// The band under a window whose top inset is `topInset`.
    static func reach(topInset: Double) -> Double { band + max(topInset, 0) }

    /// Whether a finger landing `y` from the window's top is held while the stroke is judged: with the menu away only
    /// inside the band, so every touch below it (the Mac's Dock included) goes on at once.
    static func holdsAtLanding(_ level: ChromeLevel, y: Double, band: Double) -> Bool {
        level == .shown || y <= band
    }

    /// The stroke's verdict once its fingers' middle has moved `dx`, `dy` (down positive) from where they landed;
    /// `landingY` is the lower of the two landings, so both must be in the band to open. `hideAllowed`: a hide may
    /// start (FullScreenPolicy.hideAllowed); `panelOpen`: something is open over the stream.
    static func judge(_ level: ChromeLevel, hideAllowed: Bool, panelOpen: Bool, onIPad: Bool, fingers: Int,
                      landingY: Double, band: Double, dx: Double, dy: Double) -> Verdict {
        guard onIPad, fingers == 2, !panelOpen else { return .notApplicable }
        switch level {
        case .hidden:
            guard landingY <= band else { return .macScroll }
            return dy > 0 && abs(dx) <= dy ? .open : .macScroll
        case .shown:
            guard hideAllowed else { return .notApplicable }
            return dy < 0 && abs(dx) <= -dy ? .close : .macScroll
        }
    }

    /// At the lift: whether the stroke `verdict` judged finishes, by its travel and speed (down positive).
    static func completes(_ verdict: Verdict, travel: Double, velocity: Double) -> Bool {
        let t: Double, v: Double
        switch verdict {
        case .open: (t, v) = (travel, velocity)
        case .close: (t, v) = (-travel, -velocity)
        case .macScroll, .notApplicable: return false
        }
        return t >= distance || (t >= flickTravel && v >= flickSpeed)
    }
}

// MARK: - When, where, and the words

enum FullScreenPolicy {
    /// What the stream screen has when it asks.
    struct Situation: Equatable {
        /// Sill's window covers the screen (`offered`).
        var coversScreen = true
        /// A session streams a source (a window or the Desktop), its picture come.
        var streaming = true
        /// Something open over the stream: the Settings panel, the Apps drawer, the Menus pull-down, a
        /// thumbnail's lights, the Aa ruler.
        var somethingOpen = false
        /// The first-run tour on screen (or put aside under the pairing overlay).
        var tour = false
        /// Pair This iPad…'s overlay, or an outside link waiting to be confirmed.
        var pairing = false
        /// The locked Mac's cover: locked, another user's, unlocking (LockedMac.Shade).
        var lockCover = false
        /// The off-console view: another user's screen shown anyway, with its line (docs/off-console-plan.md).
        var offConsoleView = false
    }

    /// Why the interface comes back by itself.
    enum ShowReason: String, Equatable, CaseIterable {
        /// The tour points at the controls.
        case tour = "the tour"
        /// A pairing's code or an outside link's confirmation.
        case pairing = "a pairing"
        /// The Mac is locked or another user's: no picture, only its cover, and what to do is in the controls.
        case locked = "the Mac's cover"
        /// The off-console view's line says what the picture is.
        case offConsoleView = "the off-console view"
        /// Nothing streams: a window closed, nothing picked; what to stream is in the controls.
        case nothingStreams = "nothing streams"
        /// Sill's window no longer covers the screen (Split View, Stage Manager, Slide Over): its left edge is
        /// not the screen's, and iPadOS's windowing and the other app share it.
        case window = "the window no longer fills the screen"
    }

    /// Full screen is offered only while Sill's window covers the screen (within half a point): a window that
    /// does not reach the screen's edges shares its left edge with iPadOS's windowing (the window's own
    /// handles, Stage Manager's strip) and with the other app, where a swipe in would be a guess. The Settings
    /// row says so and is dimmed (open question 3).
    static func offered(window: CGRect, screen: CGRect) -> Bool {
        guard window.width > 0, window.height > 0 else { return false }
        return abs(window.minX - screen.minX) <= 0.5 && abs(window.minY - screen.minY) <= 0.5
            && abs(window.maxX - screen.maxX) <= 0.5 && abs(window.maxY - screen.maxY) <= 0.5
    }

    /// Why the interface must come back now, if it must (the first reason in `ShowReason`'s order), or nil.
    /// While hidden the stream screen asks at every change; a reason that holds also keeps a hide from
    /// starting (`hideAllowed`).
    static func mustShow(_ s: Situation) -> ShowReason? {
        if s.tour { return .tour }
        if s.pairing { return .pairing }
        if s.lockCover { return .locked }
        if s.offConsoleView { return .offConsoleView }
        if !s.streaming { return .nothingStreams }
        if !s.coversScreen { return .window }
        return nil
    }

    /// Whether the interface may hide now (Settings › Full Screen): nothing that would bring it straight back,
    /// and nothing open over the stream (the row closes the panel first).
    /// The screen edges whose system gestures wait for a second swipe while the menu is away (`defersSystemGestures`).
    /// An iPhone: the left edge, its swipe in. An iPad (build 112): the bottom edge, where the Mac's Dock is: a
    /// finger along it is the Mac's (DockScrub), and iPadOS's own Dock and home swipe come at the second swipe. And
    /// the top (after build 117): two fingers bring Sill's menu in from there, and one finger is the Mac's menu bar,
    /// Control Center and Notification Center (MacEdgeSwipe); left to iPadOS, its own Notification Center and Control
    /// Center took or held those strokes first. iPadOS's come at the second swipe, as a MacBook's own top is the Mac's.
    enum SystemEdge: Hashable { case leading, top, bottom }
    static func deferredEdges(hidden: Bool, onIPad: Bool) -> Set<SystemEdge> {
        guard hidden else { return [] }
        return onIPad ? [.top, .bottom] : [.leading]
    }

    static func hideAllowed(_ s: Situation) -> Bool {
        mustShow(s) == nil && !s.somethingOpen
    }

    // MARK: The keyboard's way in

    /// What the Sill chord does from `level`: brings the interface in while it is hidden; puts it away while it
    /// shows, if a hide may start; nothing while something that would bring it straight back is open.
    enum Summon: Equatable { case show, hide }

    static func summon(_ level: ChromeLevel, hideAllowed: Bool) -> Summon? {
        level != .shown ? .show : (hideAllowed ? .hide : nil)
    }

    // MARK: Closing the menu by hand

    // MARK: On and off (build 114)

    /// The iPad's menu is a switch: what a person brings in stays until they put it away (two fingers up, ⌃⌥⌘S,
    /// the bar's close button). A tap on the picture is always the Mac's click (build 111's tap to close is gone),
    /// and no input to the Mac puts it away. The connection's one hide (`autoHidePending`) waits only while no
    /// person has shown the menu: a person's showing ends it, as their opening anything does.
    static func connectionHidePending(_ pending: Bool, shownByPerson: Bool) -> Bool { pending && !shownByPerson }

    // MARK: Put away again

    /// An iPad's interface that came in by itself (`mustShow`: the Mac's cover, a window that does not fill the
    /// screen, nothing streaming) goes away again the moment nothing needs it: the switch was off, nobody turned
    /// it on, so it goes back to off (kept in build 114's on and off). One a person brought in (the
    /// swipe, ⌃⌥⌘S, Settings) stays until they put it away; `shownByItself` is false for it, and for anything
    /// they opened over an interface that came by itself.
    static func putAwayAgain(_ level: ChromeLevel, shownByItself: Bool, _ s: Situation) -> Bool {
        level == .shown && shownByItself && hideAllowed(s)
    }

    // MARK: The shake

    /// Shake to Show Controls (Settings › This iPad), a Bool on this device, on unless turned off.
    static let shakeKey = "Sill.shakeToShowControls"

    /// Whether a shake brings the interface back: while it is hidden and the switch is on. Off, a shake does
    /// nothing of Sill's.
    static func shakeShows(_ level: ChromeLevel, switchOn: Bool) -> Bool { level != .shown && switchOn }

    /// Whether iOS's Shake to Undo is off for the app: only while the interface is hidden and a shake is
    /// Sill's, so the shake never brings an Undo alert; otherwise it stays as it is.
    static func shakeToUndoOff(_ level: ChromeLevel, switchOn: Bool) -> Bool { shakeShows(level, switchOn: switchOn) }

    // MARK: The Settings rows

    /// Where Settings shows Full Screen and Shake to Show Controls: right after Frame Rate and its words while
    /// the Mac's settings show (Noah, 2026-11-12: "move the fullscreen and shake toggle up to be after the
    /// frame rate setting"), in This iPad's group while they do not (loading, or a Mac without them).
    enum RowsPlace: Equatable { case afterFrameRate, thisDevice }

    static func rowsPlace(macSettingsShown: Bool) -> RowsPlace { macSettingsShown ? .afterFrameRate : .thisDevice }

    // MARK: The hint

    /// The hint as the interface hides ("Swipe in from the left edge…"): the first `hintTimes` times on this
    /// device (`Sill.fullScreenHints`, a count), and every time with DEBUG `-SillFullScreenHint 1`. VoiceOver
    /// hears it every time, as an announcement. Never by itself on an iPad (AutoGuide.fullScreenHint): Settings'
    /// footnote says it there.
    static let hintTimes = 3
    static let hintSeconds: Double = 2.5

    static func showsHint(shownBefore: Int, forced: Bool, onIPad: Bool) -> Bool {
        forced || (AutoGuide.shows(.fullScreenHint, onIPad: onIPad) && shownBefore < hintTimes)
    }

    // MARK: The room

    /// The safe area's insets, CoreGraphics' way (top, left, bottom, right in points).
    struct Insets: Equatable {
        var top: CGFloat = 0
        var left: CGFloat = 0
        var bottom: CGFloat = 0
        var right: CGFloat = 0
    }

    /// Where the hidden interface's picture may go. `clearOfHousing` is the default (open question 5, with
    /// photos of the three for Noah).
    enum Room: String, Equatable, CaseIterable {
        /// The whole screen: under the Dynamic Island or the notch and the rounded corners.
        case screen
        /// The screen less the safe area's top, left and right (the Dynamic Island or the notch upright, the
        /// sensor housing's side sideways, the iPhone Duo cover's camera strip), down to the bottom edge
        /// under the home indicator, which fades (`persistentSystemOverlays(.hidden)`). On an iPad with the
        /// status bar hidden that is the whole screen.
        case clearOfHousing = "housing"
        /// The whole safe area: also clear of the home indicator.
        case safeArea = "safe"
    }

    /// The picture's room while hidden, in a space the size of the screen (`size`) whose safe area is
    /// `insets`. `topIsStatusBar`: the top inset is the status bar's alone (an iPad: no sensor housing at its
    /// top), which full screen hides, so it is never counted, even in the moment before the status bar has
    /// gone. `foldTop`: on the iPhone Duo's inner display upright in the laptop pose, where the fold's band
    /// begins; the picture stays above it, the deck below lies flat (nil anywhere else).
    static func room(size: CGSize, insets: Insets, choice: Room, topIsStatusBar: Bool = false, foldTop: CGFloat? = nil) -> CGRect {
        var top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0
        switch choice {
        case .screen: break
        case .clearOfHousing:
            top = insets.top; left = insets.left; right = insets.right
        case .safeArea:
            top = insets.top; left = insets.left; right = insets.right; bottom = insets.bottom
        }
        if topIsStatusBar { top = 0 }
        var rect = CGRect(x: left, y: top, width: max(0, size.width - left - right), height: max(0, size.height - top - bottom))
        if let foldTop, foldTop > rect.minY, foldTop < rect.maxY {
            rect.size.height = foldTop - rect.minY
        }
        return rect
    }

    /// The room the picture has with the controls hidden (`room`), measured from the stream screen's reader whether they
    /// show now or not: the whole window is the reader plus the safe area it keeps (`readerInsets`, its own: none while
    /// hidden, when it ignores every edge; the top, the sides and no bottom while the controls show), and the fold's top,
    /// in the reader's space, moves down by the top it keeps. The viewport's `room` (phase 2b of
    /// docs/virtual-desktop-plan.md): the controls, the drawer, Settings or the keyboard coming and going never change it,
    /// and a turn, a fold or a resized window does, so the Mac tells a turn from a tap on Full Screen by it (its Virtual
    /// Desktop is sized to the panel, the space the picture has, since 2026-11-24).
    static func hiddenRoom(reader: CGSize, readerInsets: Insets, insets: Insets, choice: Room, topIsStatusBar: Bool = false,
                           foldTop: CGFloat? = nil) -> CGRect {
        let whole = CGSize(width: reader.width + readerInsets.left + readerInsets.right,
                           height: reader.height + readerInsets.top + readerInsets.bottom)
        return room(size: whole, insets: insets, choice: choice, topIsStatusBar: topIsStatusBar,
                    foldTop: foldTop.map { $0 + readerInsets.top })
    }

    // MARK: Words

    enum Copy {
        /// The hint's two lines.
        static let hintTitle = "조작 버튼 숨김"
        static let hintLine = "왼쪽 가장자리에서 안쪽으로 쓸어넘기거나 ⌃⌥⌘S를 누르면 다시 표시됩니다."
        /// The iPad's: two fingers from the top (TwoFingerMenuSwipe).
        static let iPadHintLine = "두 손가락으로 화면 위쪽 가장자리에서 아래로 쓸어내리거나 ⌃⌥⌘S를 누르면 다시 표시됩니다."
        static func hint(onIPad: Bool) -> String { onIPad ? iPadHintLine : hintLine }
        /// VoiceOver, every time it hides.
        static let announcement = "Sill의 조작 버튼이 숨겨졌습니다. ‘조작 버튼 표시’ 동작이나 이스케이프 제스처로 다시 표시할 수 있습니다."
        /// VoiceOver, when they come back.
        static let shownAnnouncement = "Sill의 조작 버튼이 다시 표시되었습니다."
        /// The hidden picture as one element, for VoiceOver, Switch Control and Voice Control.
        static func pictureLabel(mac: String) -> String { "\(mac) 화면입니다. Sill의 조작 버튼이 숨겨져 있습니다." }
        static let action = "조작 버튼 표시"
        /// Voice Control's names for it.
        static let inputLabels = ["조작 버튼 표시", "Sill 표시"]
        /// Settings › This iPad › Full Screen.
        static let rowTitle = "전체 화면"
        static let rowHint = "Sill의 조작 버튼을 숨깁니다."
        static let footnote = "Sill의 조작 버튼을 숨기고 화면만 표시합니다. 왼쪽 가장자리에서 안쪽으로 쓸어넘기거나 ⌃⌥⌘S를 누르면 다시 표시됩니다."
        static let iPadFootnote = "Sill의 조작 버튼을 숨기고 화면만 표시합니다. " + iPadHintLine
        /// Settings › This iPad › Shake to Show Controls, and the line under it.
        static let shakeTitle = "흔들어서 조작 버튼 표시"
        static func shakeFootnote(device: String) -> String { "\(device)를 흔들어도 조작 버튼이 다시 표시됩니다." }
        /// The iPad's way to close the open menu: by hand, or ⌃⌥⌘S for a pointer's user.
        static let closeLine = "열린 메뉴는 닫을 때까지 그대로 있습니다. 두 손가락으로 위로 쓸어올리거나 ⌃⌥⌘S를 누르거나 메뉴의 닫기 버튼으로 닫습니다."
        /// The iPad bar's close button (build 114).
        static let closeButton = "닫기"
        static let closeButtonLabel = "Sill 메뉴 닫기"
        /// Settings' line under Full Screen: the iPad's says how to open and close the menu.
        static func settingsFootnote(onIPad: Bool) -> String { onIPad ? iPadFootnote + " " + closeLine : footnote }
        /// Under the row while Sill's window does not fill the screen.
        static let notOffered = "Sill이 화면 전체를 채울 때 전체 화면을 사용할 수 있습니다."
        /// The tour's iPad card (build 114): the window held at the screen's size while a Mac is on it (SceneSizeLock).
        static let stageManagerLine = "Stage Manager에서도 Mac에 연결된 동안에는 Sill이 화면 전체를 씁니다. 연결을 끊으면 다른 앱과 나란히 둘 수 있습니다."
    }
}

// MARK: - The window held at the screen's size (build 114)

/// While the iPad's main scene shows a Mac on its own screen, Sill's window is held at that screen's size, so
/// Stage Manager's corner handle cannot shrink it and the bottom corners and the Dock stay the Mac's (corner
/// swipes, DockScrub). iOS has one public lever for it: `UIWindowScene.sizeRestrictions` (UISceneSizeRestrictions,
/// "preferred" limits the system may not honour; nil where the system has no resizable scenes). Its minimum and
/// maximum both become the screen's size; nothing else is asked (GeometryPreferences.iOS carries orientations
/// only). Disconnected, the connection screen, another window of Sill's, or the main scene on an external display:
/// the system's own limits come back, and Sill sits beside other apps again.
enum SceneSizeLock {
    struct Limits: Equatable {
        var minimum: CGSize
        var maximum: CGSize
    }

    struct Situation: Equatable {
        var onIPad: Bool
        /// The app's main scene (not a second window of Sill's: StreamClient.isSecondaryScene).
        var mainScene: Bool
        /// The scene sits on an external display (HEVCDisplayView.externalScreenID).
        var externalScreen: Bool
        /// A Mac's session is on screen (ContentView shows StreamScreen only while connected).
        var connected: Bool
    }

    static func locks(_ s: Situation) -> Bool { s.onIPad && s.mainScene && !s.externalScreen && s.connected }

    /// The limits the scene should carry now: the screen's size both ways while locked, read again at every
    /// turn and display change, or `released` (the system's own, as first read).
    static func limits(_ s: Situation, screen: CGSize, released: Limits) -> Limits {
        guard locks(s), screen.width > 0, screen.height > 0 else { return released }
        return Limits(minimum: screen, maximum: screen)
    }
}

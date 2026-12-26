import Foundation
import AppKit
import Carbon.HIToolbox
import QuartzCore
import CoreGraphics
import ApplicationServices
import Darwin
import os
import StreamProtocol

/// Turns client input into CGEvents aimed at the streamed source.
///
/// The client sends positions as fractions of the video frame (0…1); everything here maps them
/// onto `rect`, the source's current screen rectangle in CG global coordinates (points, top-left
/// origin — the same space CGEvent uses), so the phone never learns anything about Mac geometry
/// and a window that moves or resizes just changes `rect`.
///
/// Threading: main actor. Input arrives on the network queue and hops here through the
/// coordinator, and posting CGEvents from the main thread is fine.
///
/// Every post of a pointer or scroll event is noted in the PointerWatch just before it happens
/// (`watch`), so the pointer moving under it reads as Sill's own motion, not the Mac's. A synthetic
/// host posts nothing (`dryRun`). A device's key held down repeats here, as the Mac's own keyboard
/// repeats a key (KeyRepeat: posted events never repeat by themselves).
@MainActor
final class InputInjector {
    /// One device's downs of the same button within this time and distance are a double (then triple) click.
    private static var multiClickInterval: TimeInterval { NSEvent.doubleClickInterval }
    private static let multiClickSlop: CGFloat = 12

    struct ProtectedPointerScope {
        let device: KeyStrokes.Device
        let epoch: VideoEpoch
        let isCurrent: () -> Bool

        func matches(_ other: Self) -> Bool { device == other.device && epoch == other.epoch }
    }

    private struct ButtonState {
        var owner: KeyStrokes.Device?
        var presented = false
        var protectedScope: ProtectedPointerScope?
        var isDown: Bool { owner != nil }
        var clicks: Int64 = 1
        var lastDownAt: CFTimeInterval = -1_000
        var lastDownPoint: CGPoint = .zero
        var sessionPoint: CGPoint?
        var lastDownDevice: KeyStrokes.Device?
    }

    /// `.hidSystemState` merges with the real HID state, so a modifier physically held on the Mac
    /// still applies to an injected click. Keyboard events below set their flags explicitly anyway.
    private let source: CGEventSource? = {
        let source = CGEventSource(stateID: .hidSystemState)
        source?.userData = HostSentryPlatform.remoteEventTag
        return source
    }()
    private var lastMoveArrival: CFTimeInterval = 0   // jitter probe, see apply()
    private var left = ButtonState()
    private var right = ButtonState()

    var canTapDock: Bool {
        let flags = isolatesPhysicalInput ? lastKeyFlags : CGEventSource.flagsState(.hidSystemState).rawValue
        return !left.isDown && !right.isDown && !penButton.isDown && flags & Self.modifierBits == 0
    }
    /// An Apple Pencil's left button, apart from kind 8's: as with Sidecar's Pencil, its down goes
    /// whoever else holds the button, and its stroke drags until its own up (PenTablet).
    private var penButton = ButtonState()

    /// The Mac's pointer (docs/pointer-visibility-plan.md §4.5): told just before each post of a
    /// pointer or scroll event, never after. The network queue reads the pointer while this posts,
    /// so a read could fall between the post taking effect and a note made after it, and take
    /// Sill's own move for the Mac's; that matters most for a held click, posted a second or more
    /// after it was read, when the arrival's settle is long over. Keys and text note nothing: they
    /// do not move the pointer.
    var watch: PointerWatch?
    /// A synthetic host (the plan's Q10): every event that would be posted is counted (`in.dry`,
    /// one per post: a pointer or scroll event one, a typed character or a Return two) and none
    /// reaches the Mac, since the test pattern is not the screen; the per-type counters stay at
    /// zero and no Accessibility reminder prints. With the TEST ONLY scripted pointer a pointer
    /// event moves that pointer to its position instead (PointerWatch.sillMoved(to:)).
    var dryRun = false
    /// TEST ONLY (SILL_TEST_INPUT_LOG=1, a synthetic host, which posts nothing: `testInputLog`): each
    /// event a dry run would post is printed, a keyboard event with the flags it was made with ("Test
    /// input: key 49 up (none)"), a pointer or scroll event with those the last keyboard event would
    /// have left in the HID state table, which it would start from ("Test input: left mouse down
    /// (none) at 756,474", a button's with where it goes): what a device's keys leave for its next
    /// click, without posting anything; and the check a key's up arms (`KeyUpCheck`). A scroll event
    /// says its point deltas, phase and place ("Test input: scroll dy 12 dx 0, gesture changed (none)
    /// at 756,474"), so a test reads which way a device's scroll went (positive dy moves the content
    /// down) and where it lands. A held key's repeat says so ("Test input: key 123 repeat (option)"),
    /// and its start says when the repeats come ("Test input: key 123 repeats after 0.50 s, every 0.033 s").
    var testLog = false
    /// The flags of the last keyboard event posted (a dry run's: that would have been), which the HID
    /// state table holds by KeyStrokes' inference: the check after a key's up reads the table against
    /// it, and the TEST ONLY log gives it to each pointer event.
    private var lastKeyFlags: UInt64 = 0
    /// Where the last pointer event went: a synthetic host's pointer, which it never reads.
    private var lastPointerLocation: CGPoint = .zero
    /// The streamed source's display's own pixel scale (StreamCoordinator sets it as each pipeline
    /// starts; nil for the test pattern): a position lands at most on that display's last pixel row
    /// and column (InputLanding).
    var displayScale: CGFloat?

    // MARK: Entry point

    /// One device's input. `device` is its connection, whose keys KeyStrokes keeps down until they
    /// come up or it leaves (`releaseInput`). Buttons also belong to their pressing device.
    /// `rect` is the streamed source's rectangle, or `.null` for
    /// input with nowhere to land that still goes (`isUpOfSomethingDown`: StreamCoordinator), a
    /// button's up then going where the pointer is.
    func apply(_ event: InputEvent, in rect: CGRect, from device: KeyStrokes.Device,
               protectedScope: ProtectedPointerScope? = nil, displayScale: CGFloat? = nil) {
        let previousTablet = postingTablet
        postingTablet = tabletDevices.contains(device)
        defer { postingTablet = previousTablet }
        let previousScale = self.displayScale
        if protectedScope != nil { self.displayScale = displayScale }
        defer { self.displayScale = previousScale }
        let previous = postingScope
        postingScope = isolatesPhysicalInput ? protectedScope : nil
        defer { postingScope = previous }
        if !dryRun { remindAboutAccessibilityIfNeeded() }
        switch event {
        case .pointer(let action, let x, let y):
            // Jitter probe: how evenly do pointer moves arrive? A Pencil or trackpad drag should
            // land every 8–16 ms; buckets above that are the stutter the device user feels.
            if action == .move {
                let now = CACurrentMediaTime()
                let gap = now - lastMoveArrival
                lastMoveArrival = now
                if gap < 1.0 {
                    if gap > 0.100 { Stats.shared.bump("in.gap>100ms") }
                    else if gap > 0.050 { Stats.shared.bump("in.gap>50ms") }
                    else if gap > 0.025 { Stats.shared.bump("in.gap>25ms") }
                }
            }
            // Presented displays share the single system cursor. Keep legacy, unscoped
            // per-button sessions compatible, but never steal a presented drag.
            if action == .leftDown || action == .rightDown {
                guard (action == .leftDown ? left : right).owner == nil else { Stats.shared.bump("in.downHeld"); return }
                let other = action == .leftDown ? right : left
                if let owner = other.owner, owner != device,
                   protectedScope != nil || other.presented { return }
            }
            pointer(action, at: point(x, y, in: rect), from: device)
            if action == .leftDown, left.owner == device { left.presented = protectedScope != nil }
            if action == .rightDown, right.owner == device { right.presented = protectedScope != nil }
        case .scroll(let x, let y, let dx, let dy):
            if let owner = scrollScope {
                guard let protectedScope, owner.matches(protectedScope), owner.isCurrent() else { return }
            }
            if isolatesPhysicalInput, scrollScope == nil { scrollScope = protectedScope }
            scroll(at: point(x, y, in: rect), dx: dx * rect.width, dy: dy * rect.height)
        case .text(let string):
            type(string, from: device)
        case .scrollGesture(let phase, let x, let y):
            if phase == .began, !protectedScrollPending { scrollScope = nil }
            if let owner = scrollScope {
                guard let protectedScope, owner.matches(protectedScope), owner.isCurrent() else { return }
            }
            scrollGesture(phase, at: point(x, y, in: rect), from: device)
        case .key(let hidUsage, let down, let modifiers):
            if hidUsage == 0x90, postingTablet, kznDevices.contains(device) {
                if down, modifiers == 0, !rect.isEmpty, let scope = protectedScope,
                   scope.device == device, scope.isCurrent() { toggleKoreanInput() }
                return
            }
            key(hidUsage: hidUsage, down: down, modifiers: modifiers, from: device)
        case .magnify(let phase, let x, let y, let amount):
            guard !rect.isNull, !rect.isInfinite, !rect.isEmpty,
                  [rect.minX, rect.minY, rect.width, rect.height].allSatisfy({ $0.isFinite }) else { return }
            pinch(.magnify, phase, at: point(x, y, in: rect), value: amount, from: device, scope: protectedScope)
        case .rotate(let phase, let x, let y, let degrees):
            guard !rect.isNull, !rect.isInfinite, !rect.isEmpty,
                  [rect.minX, rect.minY, rect.width, rect.height].allSatisfy({ $0.isFinite }) else { return }
            pinch(.rotate, phase, at: point(x, y, in: rect), value: degrees, from: device, scope: protectedScope)
        case .globe(let hidUsage):
            globe(hidUsage: hidUsage)
        }
    }

    /// Where a device's position lands on the Mac: its fraction of `rect`, held to the rectangle's
    /// last pixel row and column (InputLanding: a device's bottom edge, y = 1, is `rect.maxY`, the row
    /// past the last); with no source to place it on (`.null`), where the pointer is now.
    private func point(_ x: Double, _ y: Double, in rect: CGRect) -> CGPoint {
        if rect.isNull { return pointerNow() }
        return InputLanding.point(x: x, y: y, in: rect, displayScale: displayScale)
    }

    /// Where the Mac's pointer is: read (no permission) on a host that posts; on a synthetic host,
    /// which never reads the real pointer, where its last pointer event went.
    private func pointerNow() -> CGPoint {
        if !dryRun, let location = CGEvent(source: nil)?.location { return location }
        return lastPointerLocation
    }

    /// The one place an event reaches the Mac: posted, or in a dry run only counted. True when it
    /// was posted.
    var isolatesPhysicalInput = false {
        // Protection ended: a button pressed under it ends now, so its scope never outlives it (a held protected
        // button let only ups through, so every later move and click was dropped until an up that never came).
        didSet { if oldValue, !isolatesPhysicalInput { endProtectedButtons() } }
    }
    var protectedPointerEgress: ((CGEvent, ProtectedPointerScope?) -> Bool)?
    private var postingScope: ProtectedPointerScope?
    // A hardware keyboard/mouse switch can own the HID stream for another computer.
    // A paired tablet controls this Mac's login session, including button releases.
    var kznDevices = Set<KeyStrokes.Device>()
    // USB HID LANG1 (Hangul/English). A session CGEvent cannot reliably invoke
    // the system input-source shortcut while the physical keyboard is shared.
    private func toggleKoreanInput() {
        guard !dryRun, !isolatesPhysicalInput, postingScope == nil, !IsSecureEventInputEnabled(),
              AXIsProcessTrusted(), let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        else { return }
        func identifier(_ source: TISInputSource) -> String? {
            guard let value = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
            return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
        }
        let korean = "com.apple.inputmethod.Korean.2SetKorean"
        let english = "com.apple.keylayout.ABC"
        guard let active = identifier(current), active == korean || active == english else { return }
        let next = active == korean ? english : korean
        let query = [kTISPropertyInputSourceID as String: next] as CFDictionary
        guard let matches = TISCreateInputSourceList(query, false)?.takeRetainedValue() as? [TISInputSource],
              let target = matches.first, TISSelectInputSource(target) == noErr else { return }
        Stats.shared.bump("in.language")
    }

    var tabletDevices = Set<KeyStrokes.Device>()
    private var postingTablet = false

    // Watchdog, repeat and disconnect callbacks run outside the original apply call.
    private func post(_ event: CGEvent, tablet: Bool) -> Bool {
        let previous = postingTablet
        postingTablet = tablet
        defer { postingTablet = previous }
        return post(event)
    }
    private var scrollScope: ProtectedPointerScope?
    private(set) var protectedScrollPending = false

    #if DEBUG
    var observeDryRun: ((CGEvent) -> Void)?
    #endif

    private func post(_ event: CGEvent) -> Bool {
        OwnPosts.posted(keyDown: event.type == .keyDown)
        if Self.isKeyboard(event.type) { lastKeyFlags = event.flags.rawValue & (KeyStrokes.capsLock | Self.modifierBits) }
        if (isolatesPhysicalInput || postingScope != nil) && !Self.isKeyboard(event.type) { event.flags = CGEventFlags(rawValue: lastKeyFlags) }
        if dryRun {
            #if DEBUG
            observeDryRun?(event)
            #endif
            if testLog { logTest(event) }
            Stats.shared.bump("in.dry")
            return false
        }
        guard event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()),
              HostSentryPlatform.stampEventSource(event, source: source, tag: HostSentryPlatform.remoteEventTag) else { return false }
        if (isolatesPhysicalInput || postingScope != nil) && !Self.isKeyboard(event.type) && (event.type != .mouseMoved || event.getIntegerValueField(.mouseEventSubtype) == Int64(CGEventMouseSubtype.tabletPoint.rawValue)) {
            return protectedPointerEgress?(event, postingScope) == true
        }
        // Keep protected input and authentication filters on their original routes.
        let session = postingTablet && !isolatesPhysicalInput && postingScope == nil
        event.post(tap: session ? .cgSessionEventTap : .cghidEventTap)
        return true
    }

    private static func isKeyboard(_ type: CGEventType) -> Bool { type == .keyDown || type == .keyUp || type == .flagsChanged }

    /// TEST ONLY: one line for an event a dry run would have posted (`testLog`).
    private func logTest(_ event: CGEvent) {
        let what: String
        switch event.type {
        case .keyDown, .keyUp, .flagsChanged:
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            let repeated = event.type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            what = "key \(key) " + (repeated ? "repeat" : event.type == .keyDown ? "down" : event.type == .keyUp ? "up" : "flags changed")
            print("Test input: \(what) (\(KeyStrokes.names(lastKeyFlags)))")
            return
        case .mouseMoved: what = "pointer move"
        case .leftMouseDown: what = "left mouse down"
        case .leftMouseUp: what = "left mouse up"
        case .leftMouseDragged: what = "left mouse drag"
        case .rightMouseDown: what = "right mouse down"
        case .rightMouseUp: what = "right mouse up"
        case .rightMouseDragged: what = "right mouse drag"
        case .scrollWheel: what = Self.scrollTestText(event)
        case Self.gestureEventType:
            // A pinch or a turn (`postGesture`): its value, its phase (1 began, 2 changed, 4 ended) and where.
            let rotate = event.getIntegerValueField(Self.gestureSubtypeField) == Self.subtype(.rotate)
            what = rotate ? "rotate \(event.getDoubleValueField(Self.rotationField))"
                : "magnify \(event.getDoubleValueField(Self.magnificationField))"
            print("Test input: \(what) (phase \(event.getIntegerValueField(Self.gesturePhaseField))) "
                  + "at \(Int(event.location.x.rounded())),\(Int(event.location.y.rounded()))")
            return
        case .tabletProximity:
            print("Test input: pen \(event.getIntegerValueField(.tabletProximityEventEnterProximity) != 0 ? "enters" : "leaves")")
            return
        default: what = "event \(event.type.rawValue)"
        }
        // A button's event says where it goes: a button's up with no source goes where the pointer is.
        // So does a scroll event: the window under its location is the one it scrolls, every event of
        // a gesture (`postScroll`).
        let placed = event.type != .mouseMoved
        let at = placed ? " at \(Int(event.location.x.rounded())),\(Int(event.location.y.rounded()))" : ""
        // A pen's point says its pressure and tilt, as the event carries them, and how far back the stroke
        // clock timed it (PenClock: a point of a stroke whose samples came in a burst is timed as drawn).
        var pen = ""
        if event.type != .scrollWheel, event.getIntegerValueField(.mouseEventSubtype) == Int64(CGEventMouseSubtype.tabletPoint.rawValue) {
            pen = String(format: " pen %.3f tilt %.2f,%.2f", event.getDoubleValueField(.tabletEventPointPressure),
                         event.getDoubleValueField(.tabletEventTiltX), event.getDoubleValueField(.tabletEventTiltY))
            if event.timestamp != 0 {
                let back = (Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) - Double(event.timestamp)) / 1_000_000
                pen += String(format: ", timed %.1f ms back", max(back, 0))
            }
        }
        print("Test input: \(what) (\(KeyStrokes.names(lastKeyFlags)))\(at)\(pen)")
    }

    /// TEST ONLY: a scroll event as the log gives it, "scroll dy 12 dx 0, gesture changed": its point
    /// deltas, vertical first as the event's axes are (`postScroll`'s wheel1 and wheel2, the device's dy
    /// and dx in points: positive moves the content down or right), and where it is in a gesture: its
    /// scroll phase (began, changed, ended), its momentum phase (the coast's begin, continue, end), or
    /// neither (a wheel's plain delta).
    private static func scrollTestText(_ event: CGEvent) -> String {
        let dy = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        let dx = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2)
        let phase: String
        switch (event.getIntegerValueField(.scrollWheelEventScrollPhase), event.getIntegerValueField(.scrollWheelEventMomentumPhase)) {
        case (Int64(CGScrollPhase.began.rawValue), _): phase = "gesture began"
        case (Int64(CGScrollPhase.changed.rawValue), _): phase = "gesture changed"
        case (Int64(CGScrollPhase.ended.rawValue), _): phase = "gesture ended"
        case (_, Int64(CGMomentumScrollPhase.begin.rawValue)): phase = "coast began"
        case (_, Int64(CGMomentumScrollPhase.continuous.rawValue)): phase = "coast"
        case (_, Int64(CGMomentumScrollPhase.end.rawValue)): phase = "coast ended"
        case (0, 0): phase = "wheel"
        case (let scroll, let momentum): phase = "phase \(scroll)/\(momentum)"
        }
        return "scroll dy \(dy) dx \(dx), \(phase)"
    }

    /// TEST ONLY: SILL_TEST_INPUT_LOG, read once at the coordinator's start. "1" on a synthetic host
    /// (which posts nothing) turns the log on; anything else, or any other host, is ignored with one
    /// line. Nothing prints without the variable.
    static func testInputLog(synthetic: Bool, environment env: [String: String]) -> (on: Bool, line: String?) {
        guard let value = env["SILL_TEST_INPUT_LOG"], !value.isEmpty else { return (false, nil) }
        guard synthetic else { return (false, "SILL_TEST_INPUT_LOG ignored: only a --synthetic host takes it.") }
        guard value == "1" else { return (false, "SILL_TEST_INPUT_LOG=\(value) ignored: 1 turns it on.") }
        return (true, "Test input log: each event this host would post is printed; a --synthetic host posts none.")
    }

    // MARK: A pinch and a turn (PinchGestures)

    /// The trackpad's magnify and rotate gestures have no public CGEvent constructor. Each is the window
    /// server's gesture event (NSEventTypeGesture, 29) with its subtype (8 magnify, 5 rotate), its value
    /// (field 113, the magnification; field 114, the turn in degrees) and a phase around it (field 132:
    /// 1 began, 2 changed, 4 ended), the fields AppKit reads for `NSEvent.magnification` and
    /// `NSEvent.rotation`: private numbers, as `SymbolicHotKeys` and the virtual display are private API.
    /// The magnify's were tried by the PR's author on macOS 27.2 (Maps, Safari, Figma); the rotate's are
    /// the same table's and wait for a device test (docs/steps/2026-11-19-ready-261.md).
    private static let gestureEventType = CGEventType(rawValue: 29)!
    private static let gestureSubtypeField = CGEventField(rawValue: 110)!
    private static let magnificationField = CGEventField(rawValue: 113)!
    private static let rotationField = CGEventField(rawValue: 114)!
    private static let gesturePhaseField = CGEventField(rawValue: 132)!
    private static func subtype(_ kind: PinchGestures.Kind) -> Int64 { kind == .magnify ? 8 : 5 }
    private static func phaseValue(_ phase: PinchPhase) -> Int64 {
        switch phase { case .began: return 1; case .changed: return 2; case .ended: return 4 }
    }
    /// What a device's pinch and turn have open on the Mac, and where (PinchGestures, pure).
    private var pinches = PinchGestures()
    private var pinchWatchdog: Task<Void, Never>?
    private var pinchScope: ProtectedPointerScope?
    private var pinchProtected = false
    private var tabletPinch = false
    private var postedPinches: [PinchGestures.Kind: PinchGestures.Post] = [:]
    private var pinchFailed = false

    private func pinch(_ kind: PinchGestures.Kind, _ phase: PinchPhase, at location: CGPoint, value: Double,
                       from device: KeyStrokes.Device, scope: ProtectedPointerScope?) {
        guard let scope, scope.device == device, scope.isCurrent() else { return }
        if let held = pinchScope {
            guard held.matches(scope), held.isCurrent(), !pinchFailed else { return }
        } else {
            pinchScope = scope
            pinchProtected = isolatesPhysicalInput
            tabletPinch = postingTablet && !pinchProtected
        }
        let previous = postingScope
        postingScope = pinchProtected ? pinchScope : nil
        defer { postingScope = previous }
        let step = pinches.apply(kind, phase, value: value, at: location, pointer: pointerNow())
        for p in step.ending { if !postGesture(p) { pinchFailed = true; releasePinches(); return } }
        if let to = step.movePointerTo { pointer(.move, at: to, from: device) }
        for p in step.posts { if !postGesture(p) { pinchFailed = true; releasePinches(); return } }
        if postedPinches.isEmpty { pinchScope = nil; pinches = PinchGestures() }
        rearmPinchWatchdog()
    }

    @discardableResult private func postGesture(_ p: PinchGestures.Post) -> Bool {
        guard let scope = pinchScope,
              (p.phase == .ended && postedPinches[p.kind] != nil) || scope.isCurrent(),
              let event = CGEvent(source: source) else { return false }
        event.type = Self.gestureEventType
        event.location = p.at
        event.setIntegerValueField(Self.gestureSubtypeField, value: Self.subtype(p.kind))
        event.setIntegerValueField(Self.gesturePhaseField, value: Self.phaseValue(p.phase))
        event.setDoubleValueField(p.kind == .magnify ? Self.magnificationField : Self.rotationField, value: p.value)
        let previous = postingScope
        postingScope = pinchProtected ? scope : nil
        defer { postingScope = previous }
        watch?.sillMoved(to: p.at)
        lastPointerLocation = p.at
        let attempted = post(event, tablet: tabletPinch)
        guard attempted || dryRun else { return false }
        if p.phase == .ended { postedPinches[p.kind] = nil }
        else { postedPinches[p.kind] = p }
        if attempted { Stats.shared.bump(p.kind == .magnify ? "in.magnify" : "in.rotate") }
        return true
    }

    private func releasePinches() {
        pinchWatchdog?.cancel(); pinchWatchdog = nil
        for kind in PinchGestures.Kind.allCases {
            if let p = postedPinches[kind] { postGesture(.init(kind, .ended, 0, at: p.at)) }
        }
        if postedPinches.isEmpty {
            pinchScope = nil; pinches = PinchGestures(); pinchFailed = false
        }
    }

    private func rearmPinchWatchdog() {
        pinchWatchdog?.cancel()
        guard !postedPinches.isEmpty else { pinchWatchdog = nil; return }
        pinchWatchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(PinchGestures.idleTimeout * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.releasePinches()
        }
    }

    // MARK: Pointer

    private func pointer(_ action: PointerAction, at requested: CGPoint, from device: KeyStrokes.Device) {
        // A release can arrive before WindowServer updates the hardware cursor, or
        // after the peer has left. Keep the accepted position and route of its own button.
        var location = requested
        let previousTablet = postingTablet
        defer { postingTablet = previousTablet }
        if !isolatesPhysicalInput && (action == .leftUp || action == .rightUp) {
            let held = action == .leftUp ? left : right
            if held.owner == device, let at = held.sessionPoint {
                location = at
                postingTablet = true
            }
        }
        let previousScope = postingScope
        defer { postingScope = previousScope }
        let type: CGEventType
        let button: CGMouseButton
        var clicks: Int64 = 1
        let previousLeft = left, previousRight = right
        if !isolatesPhysicalInput, left.protectedScope != nil || right.protectedScope != nil {
            guard action == .leftUp || action == .rightUp else { return }
        }
        if isolatesPhysicalInput, action == .move {
            let held = left.owner == device ? left.protectedScope : right.owner == device ? right.protectedScope : nil
            if left.isDown || right.isDown {
                guard let held, let current = postingScope, held.matches(current), held.isCurrent() else { return }
            }
        }

        switch action {
        case .move:
            // A move with a button held is a drag; sending .mouseMoved instead would break
            // text selection and window dragging.
            if left.owner == device {
                type = .leftMouseDragged; button = .left; clicks = left.clicks
            } else if right.owner == device {
                type = .rightMouseDragged; button = .right; clicks = right.clicks
            } else {
                guard !left.isDown, !right.isDown else { return }
                type = .mouseMoved; button = .left
            }
        case .leftDown:
            guard left.owner == nil else { return }
            beginClick(&left, at: location, from: device)
            type = .leftMouseDown; button = .left; clicks = left.clicks
        case .leftUp:
            guard left.owner == device else { return }
            type = .leftMouseUp; button = .left; clicks = left.clicks   // the up carries the down's count
        case .rightDown:
            guard right.owner == nil else { return }
            beginClick(&right, at: location, from: device)
            type = .rightMouseDown; button = .right; clicks = right.clicks
        case .rightUp:
            guard right.owner == device else { return }
            type = .rightMouseUp; button = .right; clicks = right.clicks
        }

        if isolatesPhysicalInput || left.protectedScope != nil || right.protectedScope != nil {
            switch action {
            case .leftDown: left.protectedScope = postingScope
            case .rightDown: right.protectedScope = postingScope
            case .leftUp: postingScope = left.protectedScope
            case .rightUp: postingScope = right.protectedScope
            case .move: break
            }
        }
        guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: location, mouseButton: button) else {
            left = previousLeft; right = previousRight
            return
        }
        if type != .mouseMoved { event.setIntegerValueField(.mouseEventClickState, value: clicks) }
        // One synthetic "finger": a constant event number keeps a down/drag/up sequence coherent.
        event.setIntegerValueField(.mouseEventNumber, value: 0)
        watch?.sillMoved(to: location)   // before the post (see `watch`); a dry run moves the scripted pointer
        lastPointerLocation = location
        let attempted = post(event)
        if attempted { Stats.shared.bump("in.pointer") }
        if attempted || dryRun {
            if postingTablet && !isolatesPhysicalInput {
                if type == .leftMouseDown || type == .leftMouseDragged { left.sessionPoint = location }
                if type == .rightMouseDown || type == .rightMouseDragged { right.sessionPoint = location }
            }
            // A drag that returns to the starting point must not arm the next click.
            if type == .leftMouseDragged || type == .leftMouseUp { endSequenceIfMoved(&left, to: location) }
            if type == .rightMouseDragged || type == .rightMouseUp { endSequenceIfMoved(&right, to: location) }
        }
        let posted = attempted || dryRun
        if !posted, action == .leftDown || action == .rightDown { Stats.shared.bump("in.downRefused") }
        switch action {
        case .leftDown: Self.settle(&left, before: previousLeft, down: true, posted: posted)
        case .rightDown: Self.settle(&right, before: previousRight, down: true, posted: posted)
        case .leftUp: Self.settle(&left, before: previousLeft, down: false, posted: posted)
        case .rightUp: Self.settle(&right, before: previousRight, down: false, posted: posted)
        case .move: break
        }
    }

    /// A button's record after its event went out or did not: a down that did not go out is undone, and an up ends the
    /// record whether or not it went out. An up kept the button down when its post was refused (Sentry's egress), so
    /// every later down of any device was refused and every move was a drag, and the device's own disconnect could not
    /// end it either: its up was refused the same way.
    private static func settle(_ state: inout ButtonState, before: ButtonState, down: Bool, posted: Bool) {
        if down {
            if !posted { state = before }
        } else {
            state.owner = nil
            state.sessionPoint = nil
            state.protectedScope = nil
        }
    }

    /// Every button pressed under protection goes up where the pointer is (`isolatesPhysicalInput` turned off).
    private func endProtectedButtons() {
        if let device = left.owner, left.protectedScope != nil { pointer(.leftUp, at: pointerNow(), from: device) }
        if let device = right.owner, right.protectedScope != nil { pointer(.rightUp, at: pointerNow(), from: device) }
    }

    private var penTablet = PenTablet()
    private var penClock = PenClock()
    var penClockArrival = false
    private var penIdle: Task<Void, Never>?
    private var penScope: ProtectedPointerScope?
    private var penProtected = false
    private var tabletPen = false
    private var penInProximity = false
    private var penFailed = false
    private var penLocation = CGPoint.zero

    func pen(_ input: PenInput, in rect: CGRect, from device: KeyStrokes.Device,
             protectedScope: ProtectedPointerScope? = nil, displayScale: CGFloat? = nil) {
        if penStillGoes(input, from: device), rect.isNull { releasePen(); return }
        guard let scope = protectedScope, scope.device == device, scope.isCurrent(),
              !rect.isNull, !rect.isInfinite, !rect.isEmpty,
              [rect.minX, rect.minY, rect.width, rect.height].allSatisfy({ $0.isFinite }), let input = input.checked() else { return }
        if let held = penScope {
            guard held.matches(scope), held.isCurrent(), !penFailed else { return }
        } else {
            penScope = scope; penProtected = isolatesPhysicalInput
            tabletPen = tabletDevices.contains(device) && !penProtected
        }
        let previousScale = self.displayScale
        self.displayScale = displayScale
        defer { self.displayScale = previousScale }
        if !dryRun { remindAboutAccessibilityIfNeeded() }
        let posts = penTablet.take(input, from: device, now: CFAbsoluteTimeGetCurrent())
        let enteredAt = input.samples?.first.map { point($0.x, $0.y, in: rect) } ?? penLocation
        for item in posts {
            let accepted: Bool
            switch item {
            case .enter: accepted = postPenProximity(true, at: enteredAt)
            case .leave: accepted = postPenProximity(false, at: penLocation)
            case .move(let place, let pen):
                accepted = postPenPoint(.move, at: point(place.x, place.y, in: rect), pen: pen,
                    time: pen.tipDown && !penClockArrival ? penClock.during(pen, now: Self.eventClock()) : nil)
            case .down(let place, let pen):
                accepted = postPenPoint(.leftDown, at: point(place.x, place.y, in: rect), pen: pen,
                    time: penClockArrival ? nil : penClock.down(pen, now: Self.eventClock()))
            case .up(let place, let pen):
                accepted = postPenPoint(.leftUp, at: place.map { point($0.x, $0.y, in: rect) } ?? penLocation,
                    pen: pen, time: penClockArrival ? nil : penClock.during(pen, now: Self.eventClock()))
                if accepted { penClock.end() }
            }
            if !accepted { penFailed = true; releasePen(); return }
        }
        if !penInProximity && penButton.owner == nil { clearPen() }
        armPenIdle()
    }

    func penStillGoes(_ input: PenInput, from device: KeyStrokes.Device? = nil) -> Bool {
        guard let device, penScope?.device == device else { return false }
        return PenTablet.stillGoes(input, tipDown: penButton.owner == device)
    }

    @discardableResult private func postPenProximity(_ entering: Bool, at location: CGPoint) -> Bool {
        guard let scope = penScope, entering ? scope.isCurrent() : penInProximity,
              entering || penButton.owner == nil,
              let event = PenEvents.proximity(entering: entering, source: source) else { return false }
        event.location = location
        let previous = postingScope
        postingScope = penProtected ? scope : nil
        defer { postingScope = previous }
        let attempted = post(event, tablet: tabletPen)
        guard attempted || dryRun else { return false }
        penInProximity = entering
        penLocation = location
        if attempted { Stats.shared.bump("in.penProximity") }
        return true
    }

    private func postPenPoint(_ action: PointerAction, at location: CGPoint, pen: PenPoint, time: Double?) -> Bool {
        guard let scope = penScope, penInProximity,
              action == .leftUp ? penButton.owner == scope.device : scope.isCurrent() else { return false }
        let previousButton = penButton
        let type: CGEventType
        switch action {
        case .move: type = pen.tipDown ? .leftMouseDragged : .mouseMoved
        case .leftDown:
            guard penButton.owner == nil else { return false }
            beginClick(&penButton, at: location, from: scope.device)
            type = .leftMouseDown
        case .leftUp: type = .leftMouseUp
        default: return false
        }
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location, mouseButton: .left) else {
            penButton = previousButton; return false
        }
        event.setIntegerValueField(.mouseEventClickState, value: penButton.clicks)
        event.setIntegerValueField(.mouseEventNumber, value: 0)
        PenEvents.stamp(event, with: pen)
        if let time { event.timestamp = PenClock.timestamp(time) }
        let previous = postingScope
        postingScope = penProtected ? scope : nil
        defer { postingScope = previous }
        watch?.sillMoved(to: location)
        let attempted = post(event, tablet: tabletPen)
        guard attempted || dryRun else { penButton = previousButton; return false }
        if action == .leftUp { penButton.owner = nil }
        penLocation = location
        lastPointerLocation = location
        if attempted { Stats.shared.bump("in.pen") }
        return true
    }

    private func releasePen() {
        penIdle?.cancel(); penIdle = nil
        if penButton.owner != nil {
            guard postPenPoint(.leftUp, at: penLocation, pen: .init(pressure: 0, tipDown: false), time: nil) else { return }
        }
        if penInProximity && !postPenProximity(false, at: penLocation) { return }
        clearPen()
    }

    private func clearPen() {
        penScope = nil; penFailed = false; penTablet = PenTablet(); penClock.end()
    }

    private static func eventClock() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000 }

    private func armPenIdle() {
        guard penIdle == nil, penTablet.leavesIn(now: CFAbsoluteTimeGetCurrent()) != nil else { return }
        penIdle = Task { [weak self] in
            while let self, let wait = self.penTablet.leavesIn(now: CFAbsoluteTimeGetCurrent()) {
                guard !Task.isCancelled else { return }
                if wait <= 0 { self.releasePen(); return }
                try? await Task.sleep(for: .seconds(wait))
            }
            self?.penIdle = nil
        }
    }

    /// Whether this input is the up of a key or a button the Mac has down, which still goes when the
    /// input has nowhere to land (DroppedInput, StreamCoordinator): its down was posted, its up has
    /// not been.
    func isUpOfSomethingDown(_ event: InputEvent, from device: KeyStrokes.Device) -> Bool {
        DroppedInput.stillGoes(event, keyDown: { usage in
            keys.isDown(usage) || KeyStrokes.virtualKeys[usage].flatMap { keyReleaseDebts[$0]?.owner } == device
        }, leftDown: left.owner == device, rightDown: right.owner == device)
    }

    private func endSequenceIfMoved(_ state: inout ButtonState, to location: CGPoint) {
        if hypot(location.x - state.lastDownPoint.x, location.y - state.lastDownPoint.y) > Self.multiClickSlop {
            state.lastDownDevice = nil
        }
    }

    private func beginClick(_ state: inout ButtonState, at location: CGPoint, from device: KeyStrokes.Device) {
        let now = CACurrentMediaTime()
        let moved = hypot(location.x - state.lastDownPoint.x, location.y - state.lastDownPoint.y)
        if state.lastDownDevice == device && now - state.lastDownAt <= Self.multiClickInterval && moved <= Self.multiClickSlop {
            state.clicks += 1            // 2 = double-click, 3 = triple, and on up from there
        } else {
            state.clicks = 1
        }
        state.owner = device
        state.lastDownDevice = device
        state.lastDownAt = now
        state.lastDownPoint = location
    }

    // MARK: Scroll

    /// `dx`/`dy` are already in points of the source rectangle, with the protocol's natural sign:
    /// positive dy means the content should move down the screen.
    ///
    /// That matches kCGScrollWheelEventDeltaAxis1 as-is: a positive axis-1 delta is "scroll up",
    /// i.e. the viewport moves toward the top of the document and the content slides down — the
    /// same result as a natural-scrolling trackpad swipe downwards. Axis 2 works the same way
    /// (positive scrolls left, so the content slides right), so neither value is negated. The
    /// system's natural-scrolling preference flips the hardware driver's deltas, not ours, so a
    /// synthetic event means the same thing whichever way the Mac is set.
    ///
    /// Inside a gesture the delta is stamped with the phase the Mac expects from a trackpad (see
    /// `ScrollState`); outside one it goes out exactly as before, a bare pixel wheel event.
    private func scroll(at location: CGPoint, dx: Double, dy: Double) {
        // The wheel fields are whole points. Carry the rounding remainder into the next event, or
        // a slow drag (and the end of every momentum tail) made of sub-point steps scrolls nothing.
        // Int(Double) traps on NaN, infinity and anything past Int's range, so a malformed delta
        // from the wire is dropped and a huge one clamped before converting.
        guard dx.isFinite, dy.isFinite else { return }
        let limit = Double(Int32.max)
        let exact = CGPoint(x: dx + scrollRemainder.x, y: dy + scrollRemainder.y)
        let wheel1 = min(max(exact.y.rounded(), -limit), limit)
        let wheel2 = min(max(exact.x.rounded(), -limit), limit)
        scrollRemainder = CGPoint(x: exact.x - wheel2, y: exact.y - wheel1)
        if abs(scrollRemainder.x) >= 1 || abs(scrollRemainder.y) >= 1 { scrollRemainder = .zero }  // after a clamp
        let w1 = Int32(wheel1), w2 = Int32(wheel2)

        switch scrollState {
        case .handoff:
            return
        case .idle:
            postScroll(at: location, wheel1: w1, wheel2: w2, phase: nil, momentum: nil)
        case .gesture(let begun):
            if postScroll(at: location, wheel1: w1, wheel2: w2,
                          phase: begun ? .changed : .began, momentum: nil) || dryRun {
                scrollState = .gesture(begun: true)
            }
        case .momentum(let begun):
            if postScroll(at: location, wheel1: w1, wheel2: w2,
                          phase: nil, momentum: begun ? .continuous : .begin) || dryRun {
                scrollState = .momentum(begun: true)
            }
        }
        lastScrollLocation = location
        rearmScrollWatchdog()
        if !dryRun { Stats.shared.bump("in.scroll") }
    }

    /// Where the scroll gesture in progress is. One at a time: the client has one scroll surface
    /// in use, and its gestures never overlap (it ends momentum before beginning a new gesture).
    ///
    /// A Mac trackpad scroll is not a stream of wheel ticks but a phased gesture, and AppKit keys
    /// its behaviour off the phases: it rubber-bands past an edge only while a gesture is under
    /// way, springs back on Ended unless momentum follows, and treats momentum events as the
    /// coast after lift-off. The client brackets its deltas with `.scrollGesture` messages; this
    /// turns them into the phase fields:
    ///
    ///   began          → nothing yet; the first delta goes out as kCGScrollPhaseBegan (1)
    ///   deltas         → kCGScrollPhaseChanged (2)
    ///   ended          → one zero-delta event, kCGScrollPhaseEnded (4)
    ///   momentumBegan  → nothing yet; the first delta is kCGMomentumScrollPhaseBegin (1)
    ///   deltas         → kCGMomentumScrollPhaseContinue (2), scroll phase 0
    ///   momentumEnded  → one zero-delta event, kCGMomentumScrollPhaseEnd (3)
    ///
    /// A boundary with no delta inside it (a gesture that never moved) posts nothing, so the Mac
    /// never sees an Ended without its Began.
    private enum ScrollState {
        case handoff
        case idle                     // bare wheel deltas: an older client, or a lone tick
        case gesture(begun: Bool)     // fingers down; begun once the Began event is out
        case momentum(begun: Bool)    // fingers up, client-generated coast
    }

    private var scrollState = ScrollState.idle
    private var scrollRemainder = CGPoint.zero
    /// Where the last scroll event went, for the closing event the watchdog posts.
    private var lastScrollLocation = CGPoint.zero
    private var scrollWatchdog: Task<Void, Never>?

    /// A gesture or coast whose closing message never comes (the client dropped off mid-scroll)
    /// would leave the Mac's content stretched past its edge indefinitely. If a gesture goes this
    /// long with no traffic it is closed here. Fingers resting mid-scroll send nothing, so the
    /// gesture limit is generous; momentum ticks at 60 Hz, so a half-second gap means it died.
    private static let gestureIdleTimeout: Double = 2
    private static let momentumIdleTimeout: Double = 0.5

    private var tabletScroll: KeyStrokes.Device?
    private func scrollGesture(_ phase: ScrollPhase, at location: CGPoint, from device: KeyStrokes.Device) {
        Stats.shared.bump("in.scrollPhase")
        switch phase {
        case .began:
            closeScroll(at: location)   // defensive: anything still open ends first
            guard !protectedScrollPending else { return }
            scrollScope = postingScope
            tabletScroll = postingTablet && !isolatesPhysicalInput ? device : nil
            scrollState = .gesture(begun: false)
            scrollRemainder = .zero
        case .ended:
            if case .gesture(begun: true) = scrollState {
                postScroll(at: location, wheel1: 0, wheel2: 0, phase: .ended, momentum: nil)
            }
            if !protectedScrollPending {
                scrollState = scrollScope == nil ? .idle : .handoff
            }
        case .momentumBegan:
            if isolatesPhysicalInput || scrollScope != nil {
                guard case .handoff = scrollState, let scope = scrollScope,
                      let current = postingScope, scope.matches(current), scope.isCurrent() else {
                    if !protectedScrollPending { scrollState = .handoff }
                    return
                }
            } else {
                closeScroll(at: location)
            }
            guard !protectedScrollPending else { return }
            tabletScroll = postingTablet && !isolatesPhysicalInput ? device : nil
            scrollState = .momentum(begun: false)
        case .momentumEnded:
            if case .momentum(begun: true) = scrollState {
                postScroll(at: location, wheel1: 0, wheel2: 0, phase: nil, momentum: .end)
            }
            if !protectedScrollPending { scrollState = .idle; scrollScope = nil }
        }
        if phase == .ended || phase == .momentumEnded { tabletScroll = nil }
        lastScrollLocation = location
        rearmScrollWatchdog()
    }

    /// Posts the closing event for whatever phase is open, then goes idle.
    private func closeScroll(at location: CGPoint) {
        switch scrollState {
        case .gesture(begun: true):
            postScroll(at: location, wheel1: 0, wheel2: 0, phase: .ended, momentum: nil)
        case .momentum(begun: true):
            postScroll(at: location, wheel1: 0, wheel2: 0, phase: nil, momentum: .end)
        default:
            break
        }
        if !protectedScrollPending {
            scrollState = .idle
            tabletScroll = nil
            scrollScope = nil
        }
    }

    private func rearmScrollWatchdog() {
        scrollWatchdog?.cancel()
        let timeout: Double
        switch scrollState {
        case .idle, .handoff: scrollWatchdog = nil; return
        case .gesture: timeout = Self.gestureIdleTimeout
        case .momentum: timeout = Self.momentumIdleTimeout
        }
        // Main actor, inherited from this method: the state it touches is never shared.
        scrollWatchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.scrollWentQuiet()
        }
    }

    /// Closes the open phase on the Mac but keeps the gesture's shape, un-begun: if the client
    /// was only resting and deltas resume, they start a fresh Began (or momentum Begin) rather
    /// than continuing a phase the Mac has already seen end.
    private func scrollWentQuiet() {
        let state = scrollState
        closeScroll(at: lastScrollLocation)
        guard !protectedScrollPending else { return }
        switch state {
        case .gesture: scrollState = .gesture(begun: false)
        case .momentum: scrollState = .momentum(begun: false)
        case .idle, .handoff: break
        }
        Stats.shared.bump("in.scrollTimeout")
    }

    /// One scroll-wheel CGEvent. With neither phase set it is the plain pixel wheel event this
    /// injector always sent; with either, the trackpad fields go on top.
    ///
    /// What the pixel-unit constructor already fills in (checked by reading the fields back):
    /// IsContinuous = 1, PointDeltaAxis1/2 = wheel1/2, DeltaAxis1/2 = a line count, and
    /// FixedPtDeltaAxis1/2 = the same motion in *lines* (pixels / 10, 16.16 fixed point — 7 px
    /// reads back as 0.7). So:
    ///   • IsContinuous and PointDelta are set explicitly anyway: they are what makes this a
    ///     precise trackpad scroll to AppKit (`hasPreciseScrollingDeltas`, `scrollingDeltaY`), and
    ///     the gesture must not depend on a constructor default.
    ///   • FixedPtDelta is deliberately left as the constructor made it. It backs NSEvent's legacy
    ///     line-based `deltaY`; writing the point deltas there would inflate that tenfold for
    ///     every app still reading it. (`setDoubleValueField` would do the 16.16 conversion if it
    ///     ever needs setting — CGEventField exposes all of these in Swift, nothing is missing.)
    @discardableResult
    private func postScroll(at location: CGPoint, wheel1: Int32, wheel2: Int32,
                            phase: CGScrollPhase?, momentum: CGMomentumScrollPhase?) -> Bool {
        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                  wheel1: wheel1, wheel2: wheel2, wheel3: 0) else { return false }
        // A scroll event carries its own location; without it the scroll lands wherever the
        // cursor happens to be rather than under the client's finger. Every event, the closing
        // zero-delta ones included, so the whole gesture is routed to the same window.
        event.location = location
        if phase != nil || momentum != nil {
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: Int64(wheel1))
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(wheel2))
            // Exactly one of the two is non-zero: momentum events carry scroll phase 0.
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase?.rawValue ?? 0))
            event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: Int64(momentum?.rawValue ?? 0))
        }
        // Whether a scroll event posted with a location moves the cursor is not known: the note
        // comes first either way (see `watch`).
        watch?.sillMoved()
        let previous = postingScope
        if isolatesPhysicalInput || scrollScope != nil { postingScope = scrollScope }
        defer { postingScope = previous }
        let ending = phase == .ended || momentum == .end
        let attempted = post(event, tablet: ending ? tabletScroll != nil : postingTablet)
        if isolatesPhysicalInput || scrollScope != nil {
            if attempted { protectedScrollPending = !ending && (phase != nil || momentum != nil) }
            if !protectedScrollPending && phase != .ended { scrollScope = nil }
        }
        return attempted
    }

    // MARK: Text

    private func type(_ string: String, from device: KeyStrokes.Device) {
        noteSecureInput()
        // A device types text with none of its modifier keys down: any it still holds goes up first
        // (KeyStrokes.text), as the characters carry no flags either.
        let owners = keyOwners
        post(keys.text(from: device), owners: owners)
        for character in string {
            switch TypedText.step(for: character) {
            case .returnKey: tap(virtualKey: 36)        // Return ("\n", "\r", "\r\n")
            case .tabKey: tap(virtualKey: 48)           // Tab
            case .backspaceKey: tap(virtualKey: 51)     // Delete (backspace)
            case .unicode(let units):
                // Virtual key 0 with a Unicode string: the character arrives whatever the Mac's
                // keyboard layout is, which is what a software keyboard on the phone means.
                guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { continue }
                down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                up.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                // No modifiers, explicitly: the character carries its own case, and an event made
                // from this source after a ⌘Space (the Spotlight key) could otherwise inherit ⌘,
                // which Spotlight's field ignores (typing into Spotlight did nothing, 2026-09-23).
                down.flags = []
                up.flags = []
                _ = post(down)
                _ = post(up)
            }
            if !dryRun { Stats.shared.bump("in.text") }
        }
    }

    private func tap(virtualKey: CGKeyCode) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: down) else { continue }
            event.flags = []       // plain Return, Tab, Delete: never a leftover modifier
            _ = post(event)
        }
    }

    // MARK: Keys

    /// Which Mac key each device key is, the flags each event carries, and the keys down (KeyStrokes,
    /// pure): a key's up leaves only what modifier keys still hold, so no chord leaves its modifiers
    /// in the HID state table that the next click and scroll start from.
    private var keys = KeyStrokes()
    private var configuredCraftEgress: HostConfiguredCraftEgress?
    var configuredCraftReady: Bool { configuredCraftEgress != nil }

    func configureCraftEgress(focus: @escaping @MainActor (HostConfiguredCraftTarget) -> Bool) {
        configuredCraftEgress = HostConfiguredCraftEgress(resolve: { [weak self] in self?.configuredCraftTarget() },
            foreground: { [weak self] target in self?.configuredCraftForeground(target) == true }, focus: focus,
            prepare: { [weak self] target, strokes in self?.prepareConfiguredCraft(target, strokes: strokes) },
            beforeFlags: { [weak self] in self?.lastKeyFlags ?? 0 })
    }

    func executeConfiguredCraft(_ plan: HostConfiguredCraftExecution, current: @escaping @MainActor () -> Bool,
                                admission: HostConfiguredCraftEgress.Admission) async -> Bool {
        await configuredCraftEgress?.execute(plan, current: current, admission: admission) == true
    }

    private func configuredCraftTarget() -> HostConfiguredCraftTarget? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex")
        guard apps.count == 1, let app = apps.first, !app.isTerminated, app.activationPolicy == .regular else { return nil }
        let pid = app.processIdentifier
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_uid == getuid(), info.pbi_status != 5,
              info.pbi_start_tvsec > 0 else { return nil }
        return HostConfiguredCraftTarget(pid: pid, startSeconds: info.pbi_start_tvsec,
                                         startMicroseconds: info.pbi_start_tvusec)
    }

    private func configuredCraftForeground(_ target: HostConfiguredCraftTarget) -> Bool {
        configuredCraftTarget() == target && NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid
    }

    private func prepareConfiguredCraft(_ target: HostConfiguredCraftTarget, strokes: [KeyStroke]) -> HostConfiguredCraftEgress.Sink? {
        guard !dryRun, isolatesPhysicalInput, keys.down.isEmpty, keyReleaseDebts.isEmpty,
              configuredCraftForeground(target), strokes.count == 2 else { return nil }
        let events = strokes.compactMap { CGEvent(keyboardEventSource: source, virtualKey: $0.virtualKey, keyDown: $0.down) }
        guard events.count == strokes.count else { return nil }
        for (event, stroke) in zip(events, strokes) {
            event.flags = CGEventFlags(rawValue: stroke.flags)
            guard event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()),
                  HostSentryPlatform.stampEventSource(event, source: source, tag: HostSentryPlatform.remoteEventTag) else { return nil }
            event.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(target.pid))
        }
        return { [weak self] stroke in
            guard let self, !self.dryRun, self.configuredCraftTarget() == target,
                  !stroke.down || (self.isolatesPhysicalInput && self.configuredCraftForeground(target)) else { return false }
            let event = events[stroke.down ? 0 : 1]
            guard event.getIntegerValueField(.eventSourceUserData) == HostSentryPlatform.remoteEventTag,
                  event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) else { return false }
            if stroke.down && Task.isCancelled { return false }
            event.postToPid(target.pid)
            self.lastKeyFlags = stroke.flags & (KeyStrokes.capsLock | Self.modifierBits)
            return true
        }
    }
    /// macOS's Secure Event Input (a password field, Terminal's Secure Keyboard Entry, a sudo prompt): while another
    /// process holds it, keys a device types may not land. Counted (`in.secureInput`) and said at most once a minute with
    /// its holder, so a device test reads why typing did nothing (2026-12-18 17:19–17:27 a sudo prompt held it while
    /// the iPad typed, and the log said nothing).
    private var secureInputSaidAt: CFTimeInterval = -.infinity
    private func noteSecureInput() {
        guard !dryRun, let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              let pid = (session["kCGSSessionSecureInputPID"] as? NSNumber)?.int32Value, pid > 0, pid != getpid() else { return }
        Stats.shared.bump("in.secureInput")
        let now = CACurrentMediaTime()
        guard now - secureInputSaidAt > 60 else { return }
        secureInputSaidAt = now
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "a process"
        print("Input: macOS's Secure Event Input is on, held by \(name) (pid \(pid)); keys a device types may not land until it lets go.")
    }
    private var tabletKeys = Set<UInt16>()
    private var keyReleaseDebts: [UInt16: (owner: KeyStrokes.Device, stroke: KeyStroke)] = [:]
    private var keyOwners: [UInt16: KeyStrokes.Device] {
        Dictionary(uniqueKeysWithValues: keys.down.compactMap { usage, owner in
            KeyStrokes.virtualKeys[usage].map { ($0, owner) }
        })
    }

    private func key(hidUsage: UInt16, down: Bool, modifiers: UInt64, from device: KeyStrokes.Device) {
        if down { noteSecureInput() }
        if let key = KeyStrokes.virtualKeys[hidUsage], let debt = keyReleaseDebts[key] {
            guard !down, debt.owner == device else { return }
        }
        let owners = keyOwners
        guard let strokes = keys.key(usage: hidUsage, down: down, modifiers: modifiers, from: device) else {
            Stats.shared.bump("in.unknownKey")
            return
        }
        post(strokes, owners: owners)
    }

    /// Posts KeyStrokes' events in order, each made from `source` with exactly its flags (a modifier's
    /// own keycode makes a flags-changed event), and has each up checked a quarter of a second later
    /// (KeyUpCheck: the table read just before each down, a read that needs no permission).
    private func post(_ strokes: [KeyStroke], letGo: Bool = false,
                      owners: [UInt16: KeyStrokes.Device] = [:]) {
        for stroke in strokes {
            if !stroke.down, let owner = owners[stroke.virtualKey] {
                keyReleaseDebts[stroke.virtualKey] = (owner, stroke)
            }
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: stroke.virtualKey, keyDown: stroke.down) else { continue }
            event.flags = CGEventFlags(rawValue: stroke.flags)
            // A dry run reads no table: what it would hold is the last event's flags, none of them the Mac's own.
            let table = stroke.down && !dryRun && !isolatesPhysicalInput ? CGEventSource.flagsState(.hidSystemState).rawValue : lastKeyFlags
            let check = upCheck.posting(stroke, table: table, posted: lastKeyFlags)
            let tablet = stroke.down ? postingTablet && !isolatesPhysicalInput : tabletKeys.contains(stroke.virtualKey)
            let attempted = post(event, tablet: tablet)
            if attempted { Stats.shared.bump(letGo ? "in.keyLetGo" : "in.key") }
            if attempted || dryRun {
                if stroke.down && tablet { tabletKeys.insert(stroke.virtualKey) }
                else { tabletKeys.remove(stroke.virtualKey) }
                if !stroke.down { keyReleaseDebts[stroke.virtualKey] = nil }
            }
            guard let check else { continue }
            if !dryRun { checkKeyModifiersLeft(check.id, key: stroke.virtualKey); continue }
            // A dry run's table is its own: the check reads it at once, and it holds nothing it should not.
            _ = upCheck.read(check.id, table: lastKeyFlags, posted: lastKeyFlags, held: keys.heldFlags)
            if testLog { print("Test input: key \(stroke.virtualKey) up: the table read again in 0.25 s for \(KeyStrokes.names(check.cleared))") }
        }
    }

    /// A device left: its keys and buttons go up, a button where the pointer is now.
    /// Another device's buttons stay down. Key releases count as `in.keyLetGo` when posted.
    func releaseInput(of device: KeyStrokes.Device) {
        let previousTablet = postingTablet
        postingTablet = tabletDevices.contains(device)
        defer { postingTablet = previousTablet }
        if left.lastDownDevice == device { left.lastDownDevice = nil }
        if right.lastDownDevice == device { right.lastDownDevice = nil }
        if penScope?.device == device { releasePen() }
        if pinchScope?.device == device { releasePinches() }
        if scrollScope?.device == device || tabletScroll == device { closeScroll(at: lastScrollLocation) }
        post(keyReleaseDebts.values.filter { $0.owner == device }.map {
            KeyStroke(virtualKey: $0.stroke.virtualKey, down: false, flags: keys.heldFlags)
        }, letGo: true)
        let owners = keyOwners
        post(keys.release(device), letGo: true, owners: owners)
        if left.owner == device { pointer(.leftUp, at: pointerNow(), from: device) }
        if right.owner == device { pointer(.rightUp, at: pointerNow(), from: device) }
    }

    /// The host is going: a pinch or a turn a device left open ends (PinchGestures.releaseAll), every key
    /// any device holds down goes up (KeyStrokes.releaseAll), then a button still down, where the pointer
    /// is, so nothing a device pressed outlives Sill on the Mac.
    func releaseAll() {
        left.lastDownDevice = nil
        right.lastDownDevice = nil
        releasePen()
        releasePinches()
        configuredCraftEgress?.releaseOwnedDebts()
        if scrollScope != nil || tabletScroll != nil { closeScroll(at: lastScrollLocation) }
        post(keyReleaseDebts.values.map {
            KeyStroke(virtualKey: $0.stroke.virtualKey, down: false, flags: keys.heldFlags)
        }, letGo: true)
        let owners = keyOwners
        post(keys.releaseAll(), letGo: true, owners: owners)
        if let device = left.owner { pointer(.leftUp, at: pointerNow(), from: device) }
        if let device = right.owner { pointer(.rightUp, at: pointerNow(), from: device) }
    }

    func prepareRelease() -> Bool {
        releaseAll()
        return !hasPendingInput
    }

    var hasPendingInput: Bool {
        penInProximity || penButton.isDown || !postedPinches.isEmpty || !keys.down.isEmpty || !keyReleaseDebts.isEmpty || left.isDown || right.isDown || protectedScrollPending || configuredCraftEgress?.hasDebt == true
    }

    /// Shift, control, option and command: the modifiers that change a click or a scroll.
    private static let modifierBits = KeyStrokes.shift | KeyStrokes.control | KeyStrokes.option | KeyStrokes.command
    /// Each key down on the Mac with the modifiers its down put in the table: what its up should take
    /// out, for `checkKeyModifiersLeft`.
    private var upCheck = KeyUpCheck()
    /// Said once a run: a key's up left modifiers set.
    private var saidKeyModifiersLeft = false

    /// A quarter of a second after a key's up that should have taken modifiers out of the HID state
    /// table (check `id`, KeyUpCheck.posting), the table is read again (a read, no permission): what
    /// it still holds of them, that no key down on the Mac holds and no key posted since carried
    /// (KeyUpCheck.read), is counted, `in.keyModifiersLeft`, and said the first time with the key. A
    /// key's up is meant to put the table back (KeyStrokes, inferred); a device test shows at once if
    /// it does not. As the gestures' chords do (docs/trackpad-gestures-plan.md §7.3, their
    /// `checkModifiersLeft`).
    private func checkKeyModifiersLeft(_ id: Int, key: UInt16) {
        // Main actor, inherited from this method, as the scroll watchdog's.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let self else { return }
            let still = self.upCheck.read(id, table: CGEventSource.flagsState(.hidSystemState).rawValue,
                                          posted: self.lastKeyFlags, held: self.keys.heldFlags)
            guard still != 0 else { return }
            Stats.shared.bump("in.keyModifiersLeft")
            guard !self.saidKeyModifiersLeft else { return }
            self.saidKeyModifiersLeft = true
            print("Keys: a quarter of a second after a device's key \(key) came up, this Mac's modifier keys still read "
                  + "\(KeyStrokes.names(still)) (not before it went down); a click or a scroll may act as if they were held "
                  + "until a key is typed.")
        }
    }

    // MARK: Key repeat

    /// The held key that repeats (KeyRepeat, pure): the last key a device pressed, after the Mac's
    /// Delay Until Repeat and at its Key Repeat Rate, until it comes up, another key goes down, its
    /// device goes quiet or leaves, or input has nowhere to land.
    private var repeating = KeyRepeat()
    /// Steps the repeat at the times it names while a key is held (`repeatChanged`): one at a time.
    private var repeatTask: Task<Void, Never>?
    /// The press the task steps for (its key and when it went down): another starts the task afresh.
    private var repeatScheduled: (key: UInt16, pressedAt: Double)?
    /// When a device was last heard from (StreamServer.lastHeard, set by the coordinator; the same
    /// clock as `clock`): a held key repeats only while its device is (KeyRepeat.silence). Unset, as
    /// in the checks' glue, every device counts as heard now.
    var heardFrom: ((KeyStrokes.Device) -> Double?)?
    /// Where a repeat would land now (the coordinator's, KeyRepeat.Landing). Unset: on the source.
    var repeatLanding: (() -> KeyRepeat.Landing)?
    /// The lock's reading now (the coordinator's: SessionLock's gate; LockPolicy). Off console nothing is
    /// posted but the up of what a device holds down; locked, no gesture's shortcut and no key repeat.
    /// Unset: as ever.
    var lockReading: (() -> LockPolicy.Reading)?

    /// The repeat's clock: seconds of system uptime (StreamServer.lastHeard's).
    static func clock() -> Double { ProcessInfo.processInfo.systemUptime }

    /// The Mac's own Delay Until Repeat and Key Repeat Rate (System Settings › Keyboard), as NSEvent
    /// reads them now (0.5 s and 1/30 s on the Mac this was built on), or nil when they say no repeat.
    private static func macTiming() -> KeyRepeat.Timing? {
        KeyRepeat.timing(delay: NSEvent.keyRepeatDelay, interval: NSEvent.keyRepeatInterval)
    }

    /// No key repeats any more (text, a gesture's shortcut, the host's end; and the coordinator's:
    /// input with nowhere to land, a switch dropping what was held). The key stays down on the Mac
    /// until its up comes.
    func stopRepeating() {
        repeating.stop()
        repeatChanged()
    }

    /// The held key may have changed (pressed, up, replaced, stopped): the task steps for a new press,
    /// or ends. A modifier's change to the same press needs nothing: each step reads what it carries.
    private func repeatChanged() {
        let now = repeating.held.map { (key: $0.virtualKey, pressedAt: $0.pressedAt) }
        if let now, let was = repeatScheduled, was.key == now.key, was.pressedAt == now.pressedAt { return }
        repeatScheduled = now
        repeatTask?.cancel()
        repeatTask = nil
        guard now != nil else { return }
        if testLog, let held = repeating.held {
            print("Test input: key \(held.virtualKey) repeats after \(String(format: "%.2f", held.timing.delay)) s, every "
                  + "\(String(format: "%.3f", held.timing.interval)) s")
        }
        // Main actor, inherited from this method, as the scroll watchdog's.
        repeatTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = self?.repeatStep() else { return }
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
    }

    /// One step of the held key's repeat now (KeyRepeat.step): a repeat posted or not, and how long
    /// until the next; nil when nothing repeats any more.
    private func repeatStep() -> Double? {
        // A locked Mac repeats no key (LockPolicy): the coordinator stops the repeat at the lock, and a
        // step that comes first finds the gate.
        if lockReading?().locked == true {
            repeating.stop()
            repeatScheduled = nil
            repeatTask = nil
            return nil
        }
        let now = Self.clock()
        var heard: Double? = now
        if let held = repeating.held, let heardFrom { heard = heardFrom(held.device) }
        switch repeating.step(at: now, heard: heard, landing: repeatLanding?() ?? .lands, holding: keys.heldFlags) {
        case .idle:
            repeatScheduled = nil
            repeatTask = nil
            return nil
        case .wait(let until):
            return max(0.001, until - now)
        case .post(let virtualKey, let flags, let next):
            postRepeat(virtualKey: virtualKey, flags: flags)
            return max(0.001, next - Self.clock())
        }
    }

    /// The held key's down again with the autorepeat flag (kCGKeyboardEventAutorepeat: NSEvent's
    /// isARepeat), as the Mac's keyboard repeats a key, carrying the flags KeyRepeat gives. Not a new
    /// down: KeyStrokes and the check after its up keep the down they have. `in.keyRepeat`, or in a dry
    /// run `in.dry` and, TEST ONLY, its line.
    private func postRepeat(virtualKey: UInt16, flags: UInt64) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: virtualKey, keyDown: true) else { return }
        event.flags = CGEventFlags(rawValue: flags)
        event.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        if post(event, tablet: tabletKeys.contains(virtualKey)) { Stats.shared.bump("in.keyRepeat") }
    }

    // MARK: Gestures

    /// A trackpad gesture's shortcut (kind 28, docs/trackpad-gestures-plan.md §7.3): the key down
    /// with exactly the flags the Mac stored for it (GestureChords), fn included, which the key path
    /// above cannot carry, and the key up. Keycodes 160 and 131 are the Mission Control and
    /// Launchpad keys of Apple keyboards, which no HID usage from a device names. Accessibility, as
    /// all input. The coordinator calls it only on a host that advertises; a dry run posts nothing
    /// here either.
    ///
    /// The key up carries the flags the HID system's state table held before the chord, not the
    /// chord's (KeyStrokes.chord): what the devices' modifier keys hold, and the Mac's own keyboard.
    /// Events posted from `source` leave their flags in that table (CGEventSource.h: its
    /// "accumulated information on modifier flag state … placed in effect by posting events"), and
    /// every pointer and scroll event made from `source` afterwards starts from them: a key up with
    /// control and fn would make the device's next tap a control-click (a context menu) and its next
    /// scroll a control-scroll (the screen zooms where Accessibility's zoom uses control), as the
    /// Spotlight key's ⌘ once reached the text typed after it (`type`). The shortcut acts on the key
    /// down. `checkModifiersLeft` says so in the log if the table still holds the chord's modifiers.
    func chord(keyCode: UInt16, flags: UInt64, from device: KeyStrokes.Device? = nil) {
        let previousTablet = postingTablet
        postingTablet = device.map { tabletDevices.contains($0) } ?? false
        defer { postingTablet = previousTablet }
        // No gesture's shortcut at a locked Mac (LockPolicy): the coordinator refuses it first.
        if lockReading?().locked == true { Stats.shared.bump("in.locked"); return }
        if !dryRun { remindAboutAccessibilityIfNeeded() }
        let before = isolatesPhysicalInput ? lastKeyFlags : CGEventSource.flagsState(.hidSystemState).rawValue
        let strokes = KeyStrokes.chord(virtualKey: keyCode, flags: flags, before: before)
        // Both made before either is posted, so a key never goes down without its up.
        let events = strokes.compactMap { CGEvent(keyboardEventSource: source, virtualKey: $0.virtualKey, keyDown: $0.down) }
        guard events.count == strokes.count else { return }
        for (event, stroke) in zip(events, strokes) { event.flags = CGEventFlags(rawValue: stroke.flags) }
        let posted = post(events[0])
        _ = post(events[1])
        stopRepeating()                 // the chord is a key pressed after the held one
        guard posted else { return }
        Stats.shared.bump("in.gesture")
        checkModifiersLeft(chord: flags, before: before)
    }

    /// A Globe shortcut (`InputEvent.globe`): `KeyStrokes.globe`'s events in order, each made before any is
    /// posted so the Globe never goes down without its up. A usage with no Mac key (and not 0, the Globe alone)
    /// posts nothing and is counted.
    func globe(hidUsage: UInt16) {
        let companion = hidUsage == 0 ? nil : KeyStrokes.virtualKeys[hidUsage]
        guard hidUsage == 0 || companion != nil else { Stats.shared.bump("in.unknownKey"); return }
        let before = CGEventSource.flagsState(.hidSystemState).rawValue
        let strokes = KeyStrokes.globe(virtualKey: companion, before: before)
        let events = strokes.compactMap { CGEvent(keyboardEventSource: source, virtualKey: $0.virtualKey, keyDown: $0.down) }
        guard events.count == strokes.count else { return }
        for (event, stroke) in zip(events, strokes) {
            event.flags = CGEventFlags(rawValue: stroke.flags)
            if stroke.virtualKey == KeyStrokes.globeKey { event.type = .flagsChanged }   // the Function key is a modifier's own event
        }
        var posted = false
        for event in events { posted = post(event) || posted }
        stopRepeating()
        if posted { Stats.shared.bump("in.globe") }
    }

    /// Said once a run: a chord left modifiers set that were not set before it.
    private var saidModifiersLeft = false

    /// A quarter of a second after a posted chord, the HID state table is read again (a read, which
    /// needs no permission): a modifier the chord carried (shift, control, option, command or fn)
    /// that is set now and was not before is counted, `in.gestureModifiersLeft`, and said the first
    /// time. A device test (docs/trackpad-gestures-plan.md §9.5, P2) then shows at once whether the
    /// key up put the table back.
    private func checkModifiersLeft(chord: UInt64, before: UInt64) {
        let carried = chord & GestureChords.modifierBits & ~before
        guard carried != 0 else { return }
        // Main actor, inherited from this method, as the scroll watchdog's.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let self else { return }
            let left = CGEventSource.flagsState(.hidSystemState).rawValue & carried
            guard left != 0 else { return }
            Stats.shared.bump("in.gestureModifiersLeft")
            guard !self.saidModifiersLeft else { return }
            self.saidModifiersLeft = true
            print("Gestures: after a gesture's shortcut this Mac's modifier keys still read \(GestureChords.modifierNames(left)) "
                  + "(not before it); a click or a scroll may act as if they were held until a key is typed.")
        }
    }

    // MARK: Accessibility permission

    private static var lastReminder: CFAbsoluteTime = 0

    /// Without Accessibility trust the window server drops every event we post, silently: no
    /// error, no callback, just a cursor that never moves. Ask once at startup, and say plainly
    /// which app has to be ticked (the permission belongs to whatever launched this process).
    static func ensureAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
        if AXIsProcessTrustedWithOptions(options) { return }
        print("""
        Input needs Accessibility permission, and it is not granted yet: CGEvents will be \
        dropped silently until it is.
        System Settings › Privacy & Security › Accessibility, then enable \(launchingAppName()) \
        (the app this host was launched from — Terminal, iTerm, or the Claude app's terminal — \
        not SillHost itself). Restart the host afterwards.
        """)
    }

    /// One line every 30 s while input is arriving and still going nowhere, so the phone tapping
    /// at a dead Mac is visible in the host's log instead of looking like a network problem.
    private func remindAboutAccessibilityIfNeeded() {
        guard !AXIsProcessTrusted() else { return }
        let now = CFAbsoluteTimeGetCurrent()
        guard now - Self.lastReminder > 30 else { return }
        Self.lastReminder = now
        print("Input is arriving but Accessibility is still off: enable \(Self.launchingAppName()) "
              + "in System Settings › Privacy & Security › Accessibility.")
    }

    /// The parent process, which is the app the permission actually attaches to. Launched by
    /// LaunchServices (Finder, `open`, a login item) the parent is launchd and the permission
    /// belongs to the app bundle itself: name it ("Sill") rather than "launchd".
    private static func launchingAppName() -> String {
        if getppid() == 1, let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String {
            return "\"\(name)\""
        }
        let fallback = "the app that launched this host"
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, ProcessInfo.processInfo.processIdentifier]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return fallback }
        let parent = info.kp_eproc.e_ppid
        var buffer = [CChar](repeating: 0, count: 1024)
        guard proc_name(parent, &buffer, UInt32(buffer.count)) > 0 else { return fallback }
        let name = String(cString: buffer)
        return name.isEmpty ? fallback : "\"\(name)\""
    }
}

/// When Sill last posted an event, and a key down, on the system's uptime (run 9 of PR #400): InputInjector notes each
/// before it posts (a dry run too: what it would have posted), so the darkening never takes a device's input for a
/// person's at the Mac where no observer can see whose it is: a key the window server counted under secure input
/// (DarkenPolicy.hiddenKey) and VoiceOver turning on (DarkenPolicy's `voiceOver`). Read from any thread.
enum OwnPosts {
    private struct Times { var any: Double? = nil; var key: Double? = nil }
    private static let times = OSAllocatedUnfairLock(initialState: Times())

    static func posted(keyDown: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        times.withLock { t in
            t.any = now
            if keyDown { t.key = now }
        }
    }

    /// Seconds since Sill last posted anything, nil for never.
    static func sinceAny() -> Double? {
        let now = ProcessInfo.processInfo.systemUptime
        return times.withLock { $0.any.map { now - $0 } }
    }

    /// Seconds since Sill last posted a key down, nil for never.
    static func sinceKey() -> Double? {
        let now = ProcessInfo.processInfo.systemUptime
        return times.withLock { $0.key.map { now - $0 } }
    }
}

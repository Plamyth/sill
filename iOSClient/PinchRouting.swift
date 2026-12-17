import Foundation

/// Who a two-finger pinch belongs to, and the Settings panel's two rows that decide it: Pinch, Zoom Picture or
/// Zoom on ‹Mac›, and under Zoom on ‹Mac› the switch Rotate on ‹Mac› (issue #260; PR #261 by mrandika, which
/// sent the pinch to the Mac; the review of 2026-11-18, which added the turn and the rows' words). Both this
/// device's own, stored in UserDefaults and never sent; `-Sill.pinchZoomsMac 1` and `-Sill.rotateOnMac 1`
/// set them for one run.
///
/// - Zoom Picture, an iPhone's default (an iPad's is Zoom on ‹Mac› from build 113), is as before: two fingers on the picture zoom it on this device, up to 5×
///   (StreamZoom), and nothing goes to the Mac. A pinch on a trackpad (the on-screen one, Trackpad mode's over the
///   picture, or one connected to an iPad) does what it did: the on-screen trackpad's two fingers scroll, and a
///   connected trackpad's pinch goes nowhere.
/// - Zoom on ‹Mac›, for a Mac whose window list says `pinch` (`Pinch.generation`), sends every pinch to the
///   Mac as its own trackpad's (`InputEvent.magnify`): fingers on the picture at the point between them,
///   a trackpad's where the pointer is. With Rotate on ‹Mac› on, two fingers turning go too
///   (`InputEvent.rotate`). The picture is never zoomed then: a zoom made before is undone as the choice
///   changes (StreamScreen), as nothing could undo it after.
/// - A Mac that does not take the pinch (a Sill for Mac before it) is sent neither, whatever is stored: the
///   picture zooms there, and the row is dimmed and says to update Sill on the Mac. What is stored stays
///   for the next Mac that takes it.
///
/// Who decides a stroke of fingers, the Mac's scroll or the pinch, is StreamZoom.Stroke's one rule, the
/// same for the picture and the Mac (`Stroke.Target`): two fingers at 1× scroll unless they pinch first,
/// or, with Rotate on ‹Mac›, turn first; a stroke is one or the other, so the Mac never gets a scroll and
/// a pinch at once. A connected trackpad's pinch and turn are iPadOS's transform events, which carry no
/// touch, so a click of that trackpad or the Apple Pencil is never held back by them.
///
/// Pure (Tests/checks/pinch-routing).
enum PinchRouting {
    /// Where a pinch comes from.
    enum Source: CaseIterable, Equatable, Sendable {
        /// Fingers on the picture (the stream's input view).
        case fingers
        /// Fingers on a trackpad of Sill's own: the on-screen trackpad, or Trackpad mode's laid over the picture (#222).
        case pad
        /// A trackpad connected to an iPad: its pinch and turn, at iPadOS's pointer.
        case pointer
    }

    enum Owner: Equatable, Sendable {
        /// The picture on this device zooms (StreamZoom); nothing is sent to the Mac.
        case picture
        /// The Mac gets the pinch (`InputEvent.magnify`), and with Rotate on ‹Mac› the turn (`.rotate`); the
        /// picture is left as it is.
        case mac
        /// Neither: a trackpad's pinch under Zoom Picture, or on a Mac that cannot take it. The on-screen
        /// trackpad's two fingers scroll, as they always did.
        case none
    }

    /// UserDefaults' key for Pinch: true is Zoom on ‹Mac›. The pull request's own key, kept.
    static let zoomOnMacKey = "Sill.pinchZoomsMac"
    /// What Pinch is until it is chosen. An iPad: Zoom on ‹Mac› (build 113), as a MacBook Pro's pinch zooms what is under
    /// the fingers (docs/macos27-touch-reference.md row 19, TN3212); the picture's own zoom stays a choice in Settings, and
    /// a Mac that cannot take the pinch still zooms the picture. An iPhone: Zoom Picture, as before (Noah, 2026-11-18:
    /// new behaviour is off unless turned on), its screen too small to work the Mac's at 1×.
    static func zoomOnMacDefault(onIPad: Bool) -> Bool { onIPad }
    /// UserDefaults' key for Rotate on ‹Mac›.
    static let rotateKey = "Sill.rotateOnMac"
    /// Off unless turned on, as the Mac keeps Rotate a checkbox of its own in its Trackpad settings.
    static let rotateDefault = false

    /// Who a pinch from `source` belongs to, with Pinch at Zoom on ‹Mac› (`zoomOnMac`) or not, for a Mac that
    /// takes the pinch (`macTakesPinch`: its window list says `pinch` 1 or more) or not.
    static func owner(_ source: Source, zoomOnMac: Bool, macTakesPinch: Bool) -> Owner {
        if zoomOnMac && macTakesPinch { return .mac }
        return source == .fingers ? .picture : .none
    }

    /// Whether two fingers from `source` turning go to the Mac as well: only with its pinch, and Rotate on ‹Mac› on.
    static func turns(_ source: Source, zoomOnMac: Bool, rotate: Bool, macTakesPinch: Bool) -> Bool {
        rotate && owner(source, zoomOnMac: zoomOnMac, macTakesPinch: macTakesPinch) == .mac
    }

    /// The window list's `pinch` as the device keeps it (`StreamClient.hostPinch`): a Mac takes the pinch at
    /// generation 1 or later.
    static func macTakes(_ pinch: Int?) -> Bool { (pinch ?? 0) >= 1 }

    /// A switch as UserDefaults holds it: the panel's Bool, a number, or a launch argument's string ("1",
    /// "YES", "true"); anything else, nothing included, `standard`.
    static func on(stored: Any?, standard: Bool) -> Bool {
        switch stored {
        case let flag as Bool: return flag
        case let number as NSNumber: return number.boolValue
        case let text as String: return NSString(string: text).boolValue
        default: return standard
        }
    }

    /// Pinch as stored now (`-Sill.pinchZoomsMac 1` too). An iPad's pinch is always the Mac's (build 113, PadPinch):
    /// what it zooms there is the magnifier's to say, and the row is not shown.
    static func zoomOnMacStored(onIPad: Bool) -> Bool {
        onIPad || on(stored: UserDefaults.standard.object(forKey: zoomOnMacKey), standard: zoomOnMacDefault(onIPad: onIPad))
    }
    /// Rotate on ‹Mac› as stored now (`-Sill.rotateOnMac 1` too).
    static var rotateStored: Bool {
        on(stored: UserDefaults.standard.object(forKey: rotateKey), standard: rotateDefault)
    }

    // MARK: The Settings panel's rows

    /// What Pinch's control shows: Zoom on ‹Mac› only while it is what happens (stored, and the Mac takes the
    /// pinch); for a Mac that cannot take it, Zoom Picture, dimmed, whatever is stored, since the picture
    /// zooms there.
    static func shownZoomOnMac(stored: Bool, macTakesPinch: Bool) -> Bool { stored && macTakesPinch }
    /// The control can be changed: only for a Mac that takes the pinch.
    static func enabled(macTakesPinch: Bool) -> Bool { macTakesPinch }
    /// Rotate on ‹Mac›'s row shows under Zoom on ‹Mac›, for a Mac that takes the pinch.
    static func rotateRowShown(zoomOnMac: Bool, macTakesPinch: Bool) -> Bool { zoomOnMac && macTakesPinch }

    static let title = "두 손가락 확대·축소"
    static let zoomPictureTitle = "화면 확대"
    /// The Mac's segment: "Zoom on ‹Mac›" with a name of at most `segmentNameLimit` characters, "Zoom on the Mac"
    /// past it, as a segmented control neither wraps nor shrinks and a long name would push it off the panel.
    static func zoomOnMacTitle(mac: String) -> String { "\(mac.count <= segmentNameLimit ? mac : "Mac")에서 확대" }
    static let segmentNameLimit = 12
    static func rotateTitle(mac: String) -> String { "\(mac)에서 회전" }

    /// Under Pinch, for ‹Mac› (its name, or "the Mac") and this ‹device› ("iPad" or "iPhone"): what each choice
    /// does (the review's words, 2026-11-18); for a Mac that cannot take the pinch, what to update.
    static func footnote(mac: String, device: String, macTakesPinch: Bool) -> String {
        guard macTakesPinch else { return "앱에 확대·축소 동작을 보내려면 \(mac)의 Sill을 업데이트하세요." }
        return "화면 확대는 이 \(device)에서만 원격 화면을 최대 5배까지 확대합니다. \(mac)에서 확대를 선택하면 지도, Safari, 미리보기 등에서 두 손가락이 닿은 곳의 내용을 확대하거나 축소합니다. 트랙패드에서는 포인터 위치에 적용됩니다."
    }

    /// Under Rotate on ‹Mac› (the review's words).
    static let rotateFootnote = "미리보기, 사진, 지도 등 회전을 지원하는 앱에서 두 손가락을 돌리면 해당 위치의 내용이 회전합니다."
}

/// The Mac's pinch and turn a surface has open (InputOverlayView.sendMac): for each of the two, who opened it
/// (a stroke of fingers, or a connected trackpad) and where, as a frame fraction. So a change or an end goes only
/// while its began is out and from the source that began it, every event of a gesture at its began's place, and
/// a second gesture of one source joins the first's place, as one hand's pinch that turns. Pure.
struct MacPinchSent: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case magnify, rotate }
    enum Source: Equatable, Sendable { case stroke, pointer }
    struct Open: Equatable, Sendable { var source: Source; var x: Double; var y: Double }
    private(set) var open: [Kind: Open] = [:]

    var isOpen: Bool { !open.isEmpty }
    /// Where a gesture `source` already has open is, for another of its own to begin at.
    func place(_ source: Source) -> (x: Double, y: Double)? {
        for kind in [Kind.magnify, .rotate] { if let o = open[kind], o.source == source { return (o.x, o.y) } }
        return nil
    }
    /// Where `kind` is, while `source` has it open; nil otherwise (its change and end then go nowhere).
    func at(_ kind: Kind, _ source: Source) -> (x: Double, y: Double)? {
        guard let o = open[kind], o.source == source else { return nil }
        return (o.x, o.y)
    }
    /// `kind` began from `source` at `p` (one of another source left open is the Mac's to end: PinchGestures ends
    /// it as this one begins).
    mutating func began(_ kind: Kind, _ source: Source, at p: (x: Double, y: Double)) { open[kind] = Open(source: source, x: p.x, y: p.y) }
    mutating func ended(_ kind: Kind) { open[kind] = nil }
    /// The Mac no longer takes the pinch (another session): nothing is open as far as this surface is concerned.
    mutating func forget() { open = [:] }
}

/// An iPad's pinch on its main scene (build 113; docs/macos27-touch-reference.md row 19, the user's 2026-12-17 choice):
/// always the Mac's, never the picture's. Which of the Mac's zooms it works:
/// - Sill's magnifier on (the menu's 돋보기, `MacMagnifier`): the Mac's Accessibility Zoom, ⌥⌘= in and ⌥⌘- out, one key
///   a `PinchKeys.step` of the pinch. The Mac's zoom follows its pointer, so two fingers dragging scroll as ever.
/// - Off, for a Mac that takes the pinch: the app's own zoom, as a trackpad's magnify where the fingers are.
/// - Off, for a Mac that does not: the app's zoom shortcuts, ⌘= in and ⌘- out.
/// The picture's own zoom (StreamZoom) stays for the iPhone and the other scenes. Pure, checked in Tests/checks/touch-judge.
enum PadPinch: Equatable {
    case macZoomKeys
    case appMagnify
    case appZoomKeys

    static func route(magnifierOn: Bool, macTakesPinch: Bool) -> PadPinch {
        if magnifierOn { return .macZoomKeys }
        return macTakesPinch ? .appMagnify : .appZoomKeys
    }

    /// The shortcut a step of the pinch sends on `route`, in (`zoomIn`) or out, as SystemShortcuts sends a keyboard's:
    /// nil for the magnify.
    static func key(_ route: PadPinch, zoomIn: Bool) -> SystemShortcuts.Shortcut? {
        switch route {
        case .macZoomKeys: return zoomIn ? SystemShortcuts.macZoomIn : SystemShortcuts.macZoomOut
        case .appZoomKeys: return zoomIn ? SystemShortcuts.appZoomIn : SystemShortcuts.appZoomOut
        case .appMagnify: return nil
        }
    }
}

/// A pinch turned into zoom keys (PadPinch): its magnification added up since it began, one key for each `step` of it,
/// in while it spreads and out while it pinches. Pure.
struct PinchKeys: Equatable {
    /// A quarter of the size: a pinch from one finger's width to a hand's sends three or four.
    static let step = 0.25
    private(set) var total = 0.0
    private var sent = 0

    mutating func began() { total = 0; sent = 0 }

    /// The keys for a change of `amount`: +1 for each step in, -1 for each step out, in order.
    mutating func changed(_ amount: Double) -> [Int] {
        guard amount.isFinite else { return [] }
        total += amount
        let due = Int((total / Self.step).rounded(.towardZero))
        var out: [Int] = []
        while sent < due { sent += 1; out.append(1) }
        while sent > due { sent -= 1; out.append(-1) }
        return out
    }
}

/// Sill's magnifier (the iPad menu's 돋보기): it turns the Mac's Accessibility Zoom on and off with ⌥⌘8, the Mac's own
/// shortcut, which the Mac takes only while System Settings › Accessibility › Zoom › "Use keyboard shortcuts to zoom" is on
/// (off on a Mac as shipped; a host that turns it on is the plan's H6). The iPad cannot read the Mac's zoom, so `on` is
/// what Sill last sent. Where that switch is, Settings' footnote says; nothing comes up to say it (build 115, AutoGuide). Pure.
struct MacMagnifier: Equatable {
    /// ⌥⌘8, the keyboard's own (SystemShortcuts.macZoomToggle).
    static let toggle = SystemShortcuts.macZoomToggle

    private(set) var on = false
    /// The Mac has said what its zoom is (`mac(zoomOn:)`, H6d): from then `on` is its word, never a guess.
    private(set) var reported = false

    /// The button: flips `on`, as ⌥⌘8 goes. Once the Mac reports, it only asks: the answer comes back as `zoomOn`, so a
    /// Mac whose zoom shortcuts are off never shows a zoom that is not there.
    mutating func toggle() { if !reported { on.toggle() } }

    /// The Mac's `MacState.zoomOn`; nil (an older host, or a field it left out) changes nothing.
    mutating func mac(zoomOn: Bool?) {
        guard let zoomOn else { return }
        reported = true
        on = zoomOn
    }

    /// One short line, when the person asks for zoom of a Mac whose zoom shortcuts are off; else nil.
    static func hotkeysOffLine(zoomHotkeys: Bool?) -> String? {
        zoomHotkeys == false ? "Mac의 ‘키보드 단축키를 사용하여 확대/축소’가 꺼져 있어 돋보기가 켜지지 않습니다." : nil
    }

    /// The indicator's tap or the toggle's off: off, as sent.
    mutating func turnOff() { on = false }

    static let buttonTitle = "돋보기"
    static let indicator = "돋보기 켜짐 · 끄기"
    static let guide = "Mac에서 확대되지 않으면 Mac의 시스템 설정 › 손쉬운 사용 › 확대/축소에서 ‘키보드 단축키를 사용하여 확대/축소’를 켜세요."
    static let footnote = "두 손가락을 벌리거나 오므리면 Mac에서 손가락 아래 내용이 확대되거나 축소됩니다. Sill 메뉴의 돋보기를 켜면 Mac의 손쉬운 사용 확대/축소를 켜고, 그동안 두 손가락 핀치로 Mac 화면 전체의 배율을 조절합니다. " + guide
}

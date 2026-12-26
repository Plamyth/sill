import Foundation

/// The shortcuts iPadOS keeps for itself before an app hears them (build 112, Noah: "cmd + space바 누르면 맥에서
/// 스폿라이트가 켜져야할텐데 … 아이패드가 먼저 선점해가버리는데"): ⌘Space (Spotlight), ⌘Tab and ⌘⇧Tab (the app
/// switcher), ⌘H (Home), ⌘⌥D (the Dock), ⌘⇧3, ⌘⇧4 and ⌘⇧5 (screenshots). InputOverlayView asks for each with a key
/// command that wants priority over the system's behavior, on an iPad too; while the pointer is locked GameController's
/// keyboard hears them as well. Whether iPadOS lets either have them is the device's to show (`SystemShortcuts.log`);
/// this is the attempt.
///
/// Each goes to the Mac as its key down and up at once, with its modifiers, so no key is ever left held on the Mac.
/// `Gate` keeps one press heard by both channels from going twice. Pure: checked in Tests/checks/system-shortcuts.
enum SystemShortcuts {
    /// The modifier bits, as UIKeyModifierFlags and KeyModifiers give them.
    static let shift: UInt64 = 1 << 17
    static let control: UInt64 = 1 << 18
    static let option: UInt64 = 1 << 19
    static let command: UInt64 = 1 << 20
    /// The modifiers a chord is told by: Caps Lock and the rest left out.
    static let chordMask: UInt64 = shift | control | option | command

    struct Shortcut: Equatable {
        /// The key command's input (UIKit names a character).
        let input: String
        let modifiers: UInt64
        /// The key a US keyboard types it with: what goes to the Mac.
        let usage: UInt16
        /// How the diagnostic names it.
        let name: String
    }

    static let all: [Shortcut] = [
        Shortcut(input: " ", modifiers: command, usage: 0x2C, name: "⌘Space"),
        Shortcut(input: "\t", modifiers: command, usage: 0x2B, name: "⌘Tab"),
        Shortcut(input: "\t", modifiers: command | shift, usage: 0x2B, name: "⌘⇧Tab"),
        Shortcut(input: "h", modifiers: command, usage: 0x0B, name: "⌘H"),
        Shortcut(input: "d", modifiers: command | option, usage: 0x07, name: "⌘⌥D"),
        Shortcut(input: "3", modifiers: command | shift, usage: 0x20, name: "⌘⇧3"),
        Shortcut(input: "4", modifiers: command | shift, usage: 0x21, name: "⌘⇧4"),
        Shortcut(input: "5", modifiers: command | shift, usage: 0x22, name: "⌘⇧5"),
        // The Mac's Accessibility Zoom (build 113, Noah: "맥단축키로 해줘 아이패드 그 단축키도"), which iPadOS's own Zoom
        // would take: on and off, in, out, and smooth images. Sill's 돋보기 and its pinch send the same (MacMagnifier, PadPinch).
        macZoomToggle, macZoomIn, macZoomOut,
        Shortcut(input: "\\", modifiers: command | option, usage: 0x31, name: "⌥⌘\\"),
    ]
    static let macZoomToggle = Shortcut(input: "8", modifiers: command | option, usage: 0x25, name: "⌥⌘8")
    static let macZoomIn = Shortcut(input: "=", modifiers: command | option, usage: 0x2E, name: "⌥⌘=")
    static let macZoomOut = Shortcut(input: "-", modifiers: command | option, usage: 0x2D, name: "⌥⌘-")
    /// An app's own zoom, which iPadOS leaves to the app: for a Mac that takes no pinch (PadPinch), not asked for.
    static let appZoomIn = Shortcut(input: "=", modifiers: command, usage: 0x2E, name: "⌘=")
    static let appZoomOut = Shortcut(input: "-", modifiers: command, usage: 0x2D, name: "⌘-")

    /// The shortcut a key command fired for, by its input and modifiers.
    static func shortcut(input: String?, modifiers: UInt64) -> Shortcut? {
        all.first { $0.input == input?.lowercased() && $0.modifiers == modifiers & chordMask }
    }

    /// The shortcut a key going down is, by its usage and the modifiers held (GameController's channel).
    static func shortcut(usage: UInt16, modifiers: UInt64) -> Shortcut? {
        all.first { $0.usage == usage && $0.modifiers == modifiers & chordMask }
    }

    /// The events a shortcut sends: its key down and up at once, with its modifiers on both.
    static func press(_ s: Shortcut) -> [(usage: UInt16, down: Bool, modifiers: UInt64)] {
        [(s.usage, true, s.modifiers), (s.usage, false, s.modifiers)]
    }

    enum Channel: String, Equatable { case uikit = "UIKit", gameController = "GameController" }

    /// One press heard by both channels goes once: a press is the other channel's echo when it comes within
    /// `window` of the other channel's unmatched press of the same shortcut. A press heard by one channel only, and
    /// every repeat (⌘Tab Tab Tab, each heard by both), goes.
    struct Gate {
        static let window = 0.25
        private var unmatched: [String: (channel: Channel, at: Double)] = [:]

        /// Whether `s`, heard by `channel` at `time` (seconds, one clock), goes to the Mac.
        mutating func fire(_ s: Shortcut, via channel: Channel, at time: Double) -> Bool {
            if let u = unmatched[s.name], u.channel != channel, time - u.at <= Self.window, time >= u.at {
                unmatched[s.name] = nil
                return false
            }
            unmatched[s.name] = (channel, time)
            return true
        }
    }
}

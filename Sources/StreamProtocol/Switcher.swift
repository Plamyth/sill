import Foundation

/// What the host streams. The client decides; the host only ever streams one source.
public enum StreamSource: Codable, Hashable {
    case none
    case window(UInt32)   // CGWindowID, stable for the life of the window
    case desktop          // one Mac display; its selection is carried separately
}

/// Kind 6 retains the StreamSource enum at the JSON root for older hosts.
public struct SourceRequest: Codable, Equatable {
    public enum Origin: String, Codable { case human, automatic }
    public let source: StreamSource
    public let origin: Origin?
    public let selectionRevision: String?

    public init(source: StreamSource, origin: Origin? = nil, selectionRevision: String? = nil) {
        self.source = source; self.origin = origin; self.selectionRevision = selectionRevision
    }

    private enum CodingKeys: String, CodingKey { case selectionOrigin, selectionRevision }
    public init(from decoder: Decoder) throws {
        (origin, selectionRevision) = try Self.decodeIntent(from: decoder)
        // Synthesized enum decoding requires exactly one source key.
        source = try StreamSource(from: decoder)
    }

    static func decodeIntent(from decoder: Decoder) throws -> (Origin?, String?) {
        let metadata = try decoder.container(keyedBy: CodingKeys.self)
        if metadata.contains(.selectionOrigin) || metadata.contains(.selectionRevision) {
            let decodedOrigin = try metadata.decode(Origin.self, forKey: .selectionOrigin)
            var decodedRevision: String?
            if metadata.contains(.selectionRevision) {
                let revision = try metadata.decode(String.self, forKey: .selectionRevision)
                guard !revision.isEmpty, revision.utf8.count <= 128 else {
                    throw DecodingError.dataCorruptedError(forKey: .selectionRevision, in: metadata, debugDescription: "Invalid selection revision")
                }
                decodedRevision = revision
            } else { decodedRevision = nil }
            if decodedOrigin == .automatic, decodedRevision == nil {
                throw DecodingError.keyNotFound(CodingKeys.selectionRevision, .init(codingPath: decoder.codingPath, debugDescription: "Automatic request needs original revision"))
            }
            return (decodedOrigin, decodedRevision)
        }
        return (nil, nil)
    }

    public func encode(to encoder: Encoder) throws {
        try source.encode(to: encoder)
        var metadata = encoder.container(keyedBy: CodingKeys.self)
        try metadata.encodeIfPresent(origin, forKey: .selectionOrigin)
        try metadata.encodeIfPresent(selectionRevision, forKey: .selectionRevision)
    }
}

public struct DisplayInfo: Codable, Equatable, Identifiable {
    public var id: UInt32
    public var name: String
    public var width: Int
    public var height: Int
    public var isMain: Bool
    public var role: String?
    public var stableIdentity: String?
    public var bounds: DisplayBounds?

    public init(id: UInt32, name: String, width: Int, height: Int, isMain: Bool, role: String? = nil, stableIdentity: String? = nil, bounds: DisplayBounds? = nil) {
        self.id = id; self.name = name; self.width = width; self.height = height; self.isMain = isMain
        self.role = role
        self.stableIdentity = stableIdentity
        self.bounds = bounds
    }
}

/// Valid only for this host's current inventory. Display IDs are never saved across reconnects.
public struct DisplaySelection: Codable, Equatable {
    public var displayID: UInt32
    public var inventoryID: UUID
    public var origin: SourceRequest.Origin?
    public var selectionRevision: String?

    public init(displayID: UInt32, inventoryID: UUID, origin: SourceRequest.Origin? = nil, selectionRevision: String? = nil) {
        self.displayID = displayID; self.inventoryID = inventoryID
        self.origin = origin; self.selectionRevision = selectionRevision
    }

    private enum CodingKeys: String, CodingKey {
        case displayID, inventoryID, selectionOrigin, selectionRevision
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        displayID = try values.decode(UInt32.self, forKey: .displayID)
        inventoryID = try values.decode(UUID.self, forKey: .inventoryID)
        (origin, selectionRevision) = try SourceRequest.decodeIntent(from: decoder)
    }
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(displayID, forKey: .displayID)
        try values.encode(inventoryID, forKey: .inventoryID)
        try values.encodeIfPresent(origin, forKey: .selectionOrigin)
        try values.encodeIfPresent(selectionRevision, forKey: .selectionRevision)
    }
}

/// One on-screen Mac window, as the client sees it. WindowList order is stable: first seen first.
public struct WindowInfo: Codable, Hashable, Identifiable {
    public var id: UInt32
    public var title: String
    public var appName: String
    public var bundleID: String
    public var width: Int      // points
    public var height: Int
    /// Where the window is on its display (MacParity.windowFrames); nil from a host that does not say.
    public var frame: WindowFrame?

    public init(id: UInt32, title: String, appName: String, bundleID: String, width: Int, height: Int, frame: WindowFrame? = nil) {
        self.id = id; self.title = title; self.appName = appName; self.bundleID = bundleID
        self.width = width; self.height = height; self.frame = frame
    }

    /// The same window with no place: what a thumbnail's refresh compares, so moving a window costs none.
    public var withoutFrame: WindowInfo { var copy = self; copy.frame = nil; return copy }
}

/// An installed app, for the drawer's "All apps" section.
public struct AppInfo: Codable, Hashable, Identifiable {
    public var id: String { bundleID }
    public var name: String
    public var bundleID: String

    public var isRunning: Bool?

    public init(name: String, bundleID: String, isRunning: Bool? = nil) {
        self.name = name; self.bundleID = bundleID; self.isRunning = isRunning
    }
}

public struct WindowList: Codable {
    public var macName: String
    public var windows: [WindowInfo]
    public var active: StreamSource
    /// Random, picked once per launch of the host and the same in every list to every device: two
    /// connections whose lists carry the same one reach the same running host. A name cannot tell
    /// that (two Macs can share one, and mDNS renames neither when they share no link), and a
    /// device moving its session from AWDL to the network must not land on another Mac. Optional:
    /// nil from a host older than 2026-09-24, and an older device ignores the key.
    public var launchID: String?
    /// The host's version: Sill.app's CFBundleShortVersionString ("0.4.0"); nil from SillHost (no
    /// bundle) and from hosts before 2026-09-25. For later devices: which Mac to update, and to what
    /// (docs/update-notice-plan.md §14).
    public var hostVersion: String?
    /// The host's SillProtocol.current; nil from hosts before 2026-09-25, which speak 1. The JSON key
    /// is "protocol".
    public var `protocol`: Int?
    /// Which trackpad gestures this host takes (kind 28, Gesture.swift): 1 is the six of
    /// `TrackpadGesture.names`, each turned into the Mac's own shortcut. Nil from every host before
    /// 2026-09-27, to which a device sends no kind 28. A later generation of gestures says 2 and
    /// goes only to a host that says so.
    public var gestures: Int?
    /// Whether this host takes a two-finger pinch and turn as the Mac's own trackpad gestures
    /// (`InputEvent.magnify` and `InputEvent.rotate`, PinchGestures): 1 (`Pinch.generation`) takes both.
    /// Nil from every host before it: a device sends it neither, and its pinch zooms the picture there
    /// whatever its Pinch says. Not kind 28's four-finger `pinch` (TrackpadGesture), which `gestures`
    /// covers. A later generation says 2 and goes only to a host that says so. Set after the initializer,
    /// as `keyRepeat`.
    public var pinch: Int?
    /// What this host gives for the iPad to feel like the Mac itself (`MacParity`: window frames, the Globe
    /// key, text focus, zoom state, one display's screenshot), each part by its name. Nil from every host
    /// before it: a device then does without each, as it did. Set after the initializer, as `keyRepeat`.
    public var macParity: [String]?
    /// What this host takes and sends of the clipboard (kind 32, Clipboard.swift): 1 is text
    /// (`ClipboardPolicy.generation`). Nil from every host before 2026-10-14, and from one whose Share
    /// clipboard with devices is off: a device sends no kind 32 to either. A later generation
    /// (images) says 2, and a device sends images only to a host that says so. An Int, as `gestures`:
    /// pull request #66's `Bool` (never released) does not decode here and becomes an Int as it
    /// rebases.
    public var clipboard: Int?
    /// Whether this host repeats a device's key held down (KeyRepeat, #162): 1 is a key repeated between
    /// its down and its up, after the Mac's own Delay Until Repeat and at its Key Repeat Rate, each repeat
    /// the key's down again with the autorepeat flag. Nil from every host before 2026-10-29: a device then
    /// types a hardware keyboard's characters through iPadOS's text system, as it always did (iPadOS
    /// repeats Delete and Space itself; sent as keys, a Mac that repeats none would type each once), and
    /// sends them as keys only to a host that says so (the device's KeyTyping). 2 (from 2026-11-29): as 1,
    /// and the ISO keyboards' two extra keys are keys this host has (ISOKeys), so a device sends ⌥ with one
    /// of them as a key only to a host that says 2 or more; an older device reads 2 as 1. Set after the
    /// initializer, whose parameters stay as they were: `list.keyRepeat = KeyRepeat.generation`.
    public var keyRepeat: Int?
    /// What this host does when a device records the stream (#284, docs/recording-plan.md): 1 is its menu
    /// and its log saying that the device is recording, from the device's `ClientStats.recording`
    /// (`RecordingNotice.generation`). In every list, a locked Mac's too. Nil from every host before it,
    /// whose menu says nothing: a device records anyway, and its Settings say that Mac won't show it. Set
    /// after the initializer, as `keyRepeat`.
    public var recordings: Int?
    /// How many stops the Desktop has (DesktopDisplays: the Mac's displays, never Sill's own nor macOS's
    /// stand-in, one per mirror set), 2 or more, and which of them it shows, or comes back to while a
    /// window streams, counting from 1 in the cycle's order: 1 is the main display, then each display to
    /// its right as they sit, wrapping round (issue #91, docs/virtual-desktop-plan.md §1). A device's
    /// Desktop button then reads "Desktop 2", with a dot per stop while the Desktop streams, and a tap
    /// then sends kind 47 for the next. Left out with one stop, while the Mac is locked or another user
    /// is on its screen, and by every host before this, to which a device sends no kind 47. Set after the
    /// initializer, as `keyRepeat`.
    public var desktopDisplays: Int?
    public var desktopDisplay: Int?
    /// Each stop's name in that order (NSScreen's, "DELL U2723QE"; empty when it has none), for
    /// VoiceOver's value ("Display 2 of 3, DELL U2723QE") and, later, a list to choose from (PR #296's).
    /// With `desktopDisplays` only.
    public var desktopDisplayNames: [String]?
    /// The Virtual Desktop's stop number among `desktopDisplays` while it is in the cycle (phase 2b of
    /// docs/virtual-desktop-plan.md as revised 2026-11-18): the last stop, after the Mac's screens, while its switch is on
    /// and this Mac can make it, listed before its display exists. A device's Desktop button shows `rectangle.dashed` and
    /// "Virtual" on it, and VoiceOver "Virtual Desktop, 3 of 3". With `desktopDisplays` only, so never while the Mac is
    /// locked or another user is on its screen; left out by every host before 2b, and an older device skips it (it shows
    /// "Desktop 3", with its name from `desktopDisplayNames`). Set after the initializer, as `keyRepeat`.
    public var desktopVirtual: Int?
    /// This Mac shows nothing of itself to devices (the host's LockPolicy, docs/locked-mac-plan.md): its
    /// screen is locked, or another user, the login window or nobody is on its console. True, with no
    /// windows and no `clipboard` in the list, while the host streams a placeholder (a black frame) and
    /// sends no thumbnail, icon, app list, sound, clipboard, pointer or cursor shape. Left out otherwise,
    /// and by every host before 2026-10-31, whose lists are what they were. A device covers its stream
    /// and says why (`LockedMac`). Set after the initializer, as `keyRepeat`.
    public var locked: Bool?
    /// With `locked`: true while this Mac's console is not this session's (another user's session, the
    /// login window, or none), left out while its own screen is locked. A device words its cover by it:
    /// nothing typed reaches the Mac then (`LockedMac.Why`).
    public var offConsole: Bool?
    /// With `locked` and `offConsole`: true while the Mac shows this session anyway, its user's switch Show
    /// this account while another user is on the screen on (docs/off-console-plan.md, issue #316): the list
    /// has its windows, the Mac streams this session's own desktop or a window picked, to look at, and nothing
    /// a device sends acts on it. Sent only to a device whose hello said it shows it (`Hello.offConsoleView`),
    /// left out otherwise and by every host before. A device keeps the picture, covers nothing and says what it
    /// is (`LockedMac.viewLine`).
    public var offConsoleView: Bool?
    /// What this host does with files (kinds 34 and 49, Files.swift; docs/files-plan.md): 0, it has them but
    /// its Share files with devices is off; 1, it takes files from a paired device (`FilePolicy.takes`); 2,
    /// and gives files to one (`FilePolicy.gives`: the Open panel, the menu). A device offers files only to a
    /// host that says 1 or more, and asks for its files only at 2. Left out by every host before, by a host
    /// without an identity (the CLI's plain door, where no device can pair), and while the Mac is locked or
    /// another user is on its screen (LockPolicy.list, as `clipboard`). An Int, as `clipboard`: #66's and
    /// #189's `fileDrop: Bool?` is not used. Set after the initializer, as `keyRepeat`.
    public var files: Int?

    /// Whether this host takes an Apple Pencil as a pen (kind 45, Pen.swift): 1 is `PenInput`'s six
    /// phases, posted with a tablet pen's pressure and tilt. Nil from every host before
    /// 2026-10-13, to which a device sends the Pencil as kind 8, the mouse. A later generation says
    /// 2 and goes only to a host that says so.
    public var pencil: Int?

    /// This fork's optional remote sound path. A device sends kind 200 only when this is 1.
    /// Nil from older hosts; older devices ignore this field.
    public var remoteAudio: Int?
    public var sentry: SentryState?
    public var audioForwarding: AudioForwardingCatalog?
    public var providerCalls: Int?
    public var appActivation: Int?
    public var displayScopedAppActivation: Int?
    /// Physical desktop activation candidates for this list's display/inventory/epoch; nil is unconfirmed or legacy.
    public var activationWindowIDs: [UInt32]?
    public var moveWindowToSelectedDisplay: Int?
    /// Verified exact global-window focus from an independent physical desktop; other modes keep their existing behavior.
    public var globalWindowFocus: Int?
    public var configuredCraftActions: Int?
    public var audioPrivacy: AudioPrivacyState?

    /// Changes whenever the active source changes, including A → B → A. Echoed in SourceInput;
    /// scoped connections must echo it. Legacy connections pin source selection and keep their
    /// original input format until they disconnect or negotiate scoped input.
    public var selectionRevision: String?
    public var automaticDisplaySelection: Int?
    public var inputGeneration: String?
    public var presentationInput: Int?
    public var videoEpoch: VideoEpoch?
    /// 1: selection, capture and input scope belong to this connection only.
    public var independentStreams: Int?
    /// 0: selecting a source does not activate, move or resize Mac windows or create displays.
    public var sourceSelectionEffects: Int?
    public var sourceSelectionFailure: String?
    public var sourceSelectionAdmission: SourceSelectionAdmission?
    public var microphone: MicrophoneCapability?
    /// Version 1 permits kind 211. Absent on hosts without monitor selection.
    public var displaySelection: Int?
    public var extendedDesktopControl: Int?
    public var displays: [DisplayInfo]?
    public var displayInventoryID: UUID?
    public var activeDisplayID: UInt32?
    public var desktopSelectionRequired: Bool?
    /// Apps pinned to the Mac Dock, in Dock order. Absent on older hosts.
    public var dockApps: [AppInfo]?

    public init(macName: String, windows: [WindowInfo], active: StreamSource, launchID: String? = nil,
                hostVersion: String? = nil, protocol: Int? = nil, gestures: Int? = nil, clipboard: Int? = nil, pencil: Int? = nil,
                remoteAudio: Int? = nil, audioPrivacy: AudioPrivacyState? = nil, selectionRevision: String? = nil, automaticDisplaySelection: Int? = nil, inputGeneration: String? = nil, presentationInput: Int? = nil, videoEpoch: VideoEpoch? = nil, microphone: MicrophoneCapability? = nil,
                displaySelection: Int? = nil, displays: [DisplayInfo]? = nil, displayInventoryID: UUID? = nil,
                activeDisplayID: UInt32? = nil, desktopSelectionRequired: Bool? = nil,
                dockApps: [AppInfo]? = nil, providerCalls: Int? = nil, configuredCraftActions: Int? = nil,
                sourceSelectionAdmission: SourceSelectionAdmission? = nil, extendedDesktopControl: Int? = nil, appActivation: Int? = nil, displayScopedAppActivation: Int? = nil, activationWindowIDs: [UInt32]? = nil, globalWindowFocus: Int? = nil, moveWindowToSelectedDisplay: Int? = nil) {
        self.macName = macName; self.windows = windows; self.active = active; self.launchID = launchID
        self.hostVersion = hostVersion; self.protocol = `protocol`; self.gestures = gestures
        self.clipboard = clipboard
        self.pencil = pencil
        self.selectionRevision = selectionRevision
        self.automaticDisplaySelection = automaticDisplaySelection
        self.remoteAudio = remoteAudio
        self.audioPrivacy = audioPrivacy
        self.inputGeneration = inputGeneration
        self.presentationInput = presentationInput
        self.videoEpoch = videoEpoch
        self.microphone = microphone
        self.displaySelection = displaySelection
        self.extendedDesktopControl = extendedDesktopControl
        self.displays = displays
        self.displayInventoryID = displayInventoryID
        self.activeDisplayID = activeDisplayID
        self.desktopSelectionRequired = desktopSelectionRequired
        self.dockApps = dockApps
        self.providerCalls = providerCalls
        self.appActivation = appActivation
        self.displayScopedAppActivation = displayScopedAppActivation
        self.activationWindowIDs = activationWindowIDs
        self.moveWindowToSelectedDisplay = moveWindowToSelectedDisplay
        self.globalWindowFocus = globalWindowFocus
        self.configuredCraftActions = configuredCraftActions
        self.sourceSelectionAdmission = sourceSelectionAdmission
    }
}

/// A locked Mac on the device (`WindowList.locked`, `offConsole`; docs/locked-mac-plan.md): why, the one
/// line the Apps drawer and the Settings panel's header show where the Mac's windows would be, and the
/// cover over the stream (`Shade`) with its words, which VoiceOver reads as they are. Pure; checked with
/// the host's rule (Tests/checks/lock-policy).
public enum LockedMac {
    /// Why a Mac's list says `locked`: its own screen is locked, or it is switched to another user (or
    /// to the login window).
    public enum Why: Equatable, Sendable { case screenLocked, otherUser }

    /// Why `list` says locked; nil for a list that does not (every host before 2026-10-31's).
    public static func why(_ list: WindowList) -> Why? {
        guard list.locked == true else { return nil }
        return list.offConsole == true ? .otherUser : .screenLocked
    }

    /// What covers the stream: the Mac locked, then, after the unlock, until its picture comes back.
    public enum Shade: Equatable, Sendable {
        case locked(Why)
        case unlocking
    }

    /// The cover after a window list that says `why` (nil: not locked): the Mac switched to another user
    /// while it says so; this session's own screen locked shows no cover, since the Mac streams its lock
    /// screen (`LockPolicy.lockScreenStreams`); after a cover, "Unlocking…" until the next keyframe
    /// (`shade(_:frameIsKeyframe:)`, the lock screen's or the window's); else none.
    public static func shade(_ was: Shade?, list why: Why?) -> Shade? {
        if why == .otherUser { return .locked(.otherUser) }
        return was == nil ? nil : .unlocking
    }

    /// The cover after a frame: a keyframe ends "Unlocking…" (the picture is back); nothing else does.
    public static func shade(_ was: Shade?, frameIsKeyframe: Bool) -> Shade? {
        was == .unlocking && frameIsKeyframe ? nil : was
    }

    /// How long "Unlocking…" waits for the picture at most before it goes anyway.
    public static let unlockingTimeout: Double = 4

    // MARK: The off-console view (docs/off-console-plan.md)

    /// What this device says in its hello (`Hello.offConsoleView`): it shows a Mac's off-console view.
    public static let viewGeneration = 1

    /// Whether `list` is the off-console view's: this session's own desktop and windows, to look at.
    public static func view(_ list: WindowList) -> Bool {
        list.locked == true && list.offConsole == true && list.offConsoleView == true
    }

    /// Whether the stream is covered (and its picture cleared once, as it comes): only for a Mac off console
    /// that shows nothing of itself; the off-console view's picture is live.
    public static func covers(_ why: Why?, view: Bool) -> Bool { why == .otherUser && !view }

    /// The cover after a window list, the off-console view's included: none for it (its picture is live),
    /// else as `shade(_:list:)`.
    public static func shade(_ was: Shade?, list why: Why?, view: Bool) -> Shade? {
        if view, why == .otherUser { return nil }
        return shade(was, list: why)
    }

    /// The line over the stream while the off-console view lasts (where the link's line goes), three lines at
    /// most; VoiceOver hears it once as it comes.
    public static let viewLine = "Your account’s own desktop, not this Mac’s screen. Taps and keys reach it once your account is back on the screen."

    /// The Settings panel's header and the Apps drawer, above its open apps, in the off-console view.
    public static let viewPanelLine = "Another user is on this Mac’s screen. You’re seeing your account’s own desktop and windows, not the screen. Taps, keys and opening apps wait until your account is back on it."

    /// What VoiceOver hears after a dimmed Aa's name and value in the off-console view (no window is sized).
    public static let viewTextScaleHint = "Available once your account is back on this Mac’s screen."

    /// The Apps drawer's and the Settings panel's line, where the Mac's windows would be. Another user's
    /// is the cover's title and line together, in Noah's words (2026-11-02), with no Mac's name in them.
    public static func line(mac: String, why: Why) -> String {
        switch why {
        case .screenLocked: return "\(name(mac)) is locked. Unlock it to see its windows."
        case .otherUser: return "Another user started controlling this Mac. Log in to your account to reactivate screen sharing with Sill."
        }
    }

    /// The cover's title. Another user's is Noah's words (2026-11-02: "Keep the current overlay, change the
    /// text to …"), with no Mac's name in them.
    public static func title(mac: String, shade: Shade) -> String {
        switch shade {
        case .locked(.screenLocked): return "\(name(mac)) is locked"
        case .locked(.otherUser): return "Another user started controlling this Mac."
        case .unlocking: return "Unlocking…"
        }
    }

    /// The cover's line under its title. `paired`: this session's key is the Mac's (its settings state's
    /// `sessionPaired`; nil before it has said): only then do keys typed here reach a locked screen.
    /// Another user's, Noah's words too, is the same either way: nothing typed here reaches that session.
    public static func detail(shade: Shade, paired: Bool?) -> String? {
        switch shade {
        case .locked(.screenLocked):
            return paired == true ? "To unlock it from here, type its password and press Return. Its windows come back once it is unlocked."
                                  : "Its windows come back once it is unlocked."
        case .locked(.otherUser):
            return "Log in to your account to reactivate screen sharing with Sill."
        case .unlocking:
            return nil
        }
    }

    private static func name(_ mac: String) -> String { mac.isEmpty ? "The Mac" : mac }
}

public struct LaunchApp: Codable {
    public var bundleID: String
    public init(bundleID: String) { self.bundleID = bundleID }
}

/// Client → host: what the bar's long-press menu asks of a window, the three traffic lights.
public struct WindowCommand: Codable {
    public enum Action: String, Codable { case close, minimize, fullScreen }
    public var id: UInt32
    public var action: Action
    public var generation: String?
    public var videoEpoch: UUID?
    public init(id: UInt32, action: Action, generation: String? = nil, videoEpoch: UUID? = nil) {
        self.id = id; self.action = action; self.generation = generation; self.videoEpoch = videoEpoch
    }
}

/// JSON payloads. Everything here is small and infrequent; frames never go through JSON.
public enum Wire {
    public static func encode<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        try? JSONDecoder().decode(type, from: data)
    }
}

/// Binary image payloads: a key, then the image bytes.
public enum ImageBlob {
    /// windowID(4, BE) + JPEG
    public static func encodeThumbnail(windowID: UInt32, jpeg: Data) -> Data {
        var d = Data(capacity: 4 + jpeg.count)
        d.appendBigEndian(windowID)
        d.append(jpeg)
        return d
    }
    public static func decodeThumbnail(_ d: Data) -> (windowID: UInt32, jpeg: Data)? {
        guard d.count > 4 else { return nil }
        return (d.readBigEndian(UInt32.self, at: 0), d.subdata(in: (d.startIndex + 4)..<d.endIndex))
    }

    /// bundleIDLength(2, BE) + bundleID UTF-8 + PNG
    public static func encodeIcon(bundleID: String, png: Data) -> Data {
        let id = Data(bundleID.utf8)
        var d = Data(capacity: 2 + id.count + png.count)
        d.appendBigEndian(UInt16(id.count))
        d.append(id)
        d.append(png)
        return d
    }
    public static func decodeIcon(_ d: Data) -> (bundleID: String, png: Data)? {
        guard d.count > 2 else { return nil }
        let len = Int(d.readBigEndian(UInt16.self, at: 0))
        guard d.count > 2 + len else { return nil }
        let idStart = d.startIndex + 2
        guard let id = String(data: d.subdata(in: idStart..<(idStart + len)), encoding: .utf8) else { return nil }
        return (id, d.subdata(in: (idStart + len)..<d.endIndex))
    }
}

public struct VideoEpoch: Codable, Equatable {
    public struct Geometry: Codable, Equatable {
        public let x: Double
        public let y: Double
        public let width: Double
        public let height: Double

        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x; self.y = y; self.width = width; self.height = height
        }

        public var isValid: Bool {
            x.isFinite && y.isFinite && width.isFinite && height.isFinite && width > 0 && height > 0
        }
    }

    public let id: UUID
    public let generation: String
    public let source: StreamSource
    public let geometry: Geometry
    public let windowGeometry: Geometry?
    public let width: Int
    public let height: Int

    public init(id: UUID = UUID(), generation: String, source: StreamSource, geometry: Geometry, width: Int, height: Int, windowGeometry: Geometry? = nil) {
        self.id = id; self.generation = generation; self.source = source; self.geometry = geometry
        self.width = width; self.height = height
        self.windowGeometry = windowGeometry
    }

    public var isValid: Bool {
        !generation.isEmpty && source != .none && geometry.isValid && (windowGeometry?.isValid ?? true) && (1...32768).contains(width) && (1...32768).contains(height)
    }

    public func matchesEncodedDimensions(width: Int, height: Int) -> Bool {
        isValid && self.width == width && self.height == height
    }

    public func matches(source: StreamSource, generation: String?) -> Bool {
        isValid && self.source == source && self.generation == generation
    }
}


public enum VideoEpochAdmission: Equatable {
    case stopped
    case preparing(VideoEpoch)
    case committed(VideoEpoch)

    public var current: VideoEpoch? {
        if case .committed(let epoch) = self { return epoch }
        return nil
    }

    public func admits(_ id: UUID?) -> Bool { id != nil && current?.id == id }
}

public struct MicrophoneCapability: Codable, Equatable {
    public let peer: UUID
    public let destination: UUID
    public let generation: UUID

    public init(peer: UUID, destination: UUID, generation: UUID) {
        self.peer = peer; self.destination = destination; self.generation = generation
    }
}

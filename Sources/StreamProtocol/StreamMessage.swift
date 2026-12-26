import Foundation

/// Wire format shared by the Mac host and the iOS client.
/// Header (14 bytes, big endian): kind(1) timestamp(8, Double) isKeyframe(1) payloadLength(4)
public enum StreamMessageKind: UInt8 {
    // Host → client: video
    case parameterSets = 0   // payload: ParameterSets.encoded()
    case frame = 1           // payload: one HEVC access unit, length-prefixed NALs (hvcC style)
    // Host → client: window switcher catalog (see Switcher.swift)
    case windowList = 2      // JSON WindowList; sent on connect and whenever windows or the active source change
    case thumbnail = 3       // ImageBlob: windowID(4) + JPEG, refreshed every second or two per window
    case appIcon = 4         // ImageBlob: bundleID + PNG, once per app
    case appList = 5         // JSON [AppInfo]: installed apps for the drawer's "All apps"
    // Client → host
    case selectSource = 6    // JSON StreamSource: what to stream
    case launchApp = 7       // JSON LaunchApp: open an installed app; its first window gets selected
    case input = 8           // JSON InputEvent: pointer, scroll, text or key aimed at the streamed source (see Input.swift)
    case viewport = 9        // JSON Viewport: the client's stream panel size and wanted scale (see Viewport.swift)
    case ping = 10           // client → host: 8 bytes, client clock (Double, BE) — echoed back as pong for RTT
    case pong = 11           // host → client: the ping payload, unchanged
    case clientStats = 12    // client → host: JSON ClientStats once a second, so the host log shows the far end
    case tick = 13           // host → client, empty: keeps the device's Wi-Fi radio out of power save while a
                             // session is live (an idle downlink dozes and every next packet waits up to ~300 ms)
    case cursorShape = 14    // host → client: CursorShapeBlob, the Mac's current cursor image, whenever it changes
    case windowCommand = 15  // client → host: JSON WindowCommand — close, minimize or full-screen a window (the bar's long-press menu)
    case hostSettings = 16   // host → client: JSON HostSettingsState (see HostSettings.swift) — the settings as the Mac's menu
                             // shows them and what this host allows; on connect (right after the window list), whenever it
                             // changes, and with `answering` set as the reply to one device's changeSettings
    case changeSettings = 17 // client → host: JSON HostSettingsChange — only the fields one control changed, plus a token.
                             // No ack kind, no "send me the state" kind, no version check for settings (a kind 16 on the
                             // connection says the host has them): the answer is a hostSettings sent to that device alone
    // Remote access (Remote.swift, Pairing.swift). Older readers map all five to `.unknown` and skip them.
    case macInfo = 18        // host → device: JSON SignedMacInfo — who this Mac is and how to reach it from afar, signed
                             // with its identity key. In the catalog right after kind 16, on both doors, and again whenever
                             // it changes. Only from a host with an identity (Sill.app always; SillHost with --remote)
    case pairRequest = 19    // device → host: JSON PairRequest — the one message of a pairing connection (ALPN sill-pair/1),
                             // at most `maxPairingPayload` bytes, within 10 s of the connection
    case pairResult = 20     // host → device: JSON PairResult — the answer to 19; the host then closes the connection
    case pairingWanted = 21  // device → host, empty payload: "show your pairing code" (Pair This iPad…). Home door only,
                             // from this Mac's own networks, at most once per 30 s per connection; ignored elsewhere
    case goodbye = 22        // host → device: JSON Goodbye — why the host is about to close this session, and
                             // what the device should do then (a message to show, whether to reconnect)
    // Compatibility (Compatibility.swift). Older hosts map it to `.unknown` and skip it.
    case hello = 23          // device → host: JSON Hello — who the device is (its version, build, protocol and
                             // name). The first message of every session connection, before anything else, so a
                             // host can judge the device before it sends anything (DeviceGate). Never on a
                             // pairing connection
    // The Mac's menus (MacMenu.swift): 24, 25 and 27, around the pointer's 26. Older readers map all three
    // to `.unknown` and skip them.
    case macMenu = 24        // host → device: JSON MacMenu — the streamed app's menu bar (the Desktop's: the frontmost
                             // app's), to a device that asked for it with a kind 27 without an id: its top level then, and
                             // again whenever the app or its titles change. With `answering` set: the reply to one of
                             // that device's kind 27s (one menu's items) or kind 25s
    case pressMenuItem = 25  // device → host: JSON PressMenuItem — choose one item, by the id and title the device was
                             // shown in that tree version. Answered to that device alone (a kind 24 with `pressed`)
    // The Mac's pointer (Pointer.swift), between the menus' kinds: 24 and 25 were the menus', whose third kind is
    // 27. Older readers map it to `.unknown` and skip it.
    case macPointer = 26     // host → device: JSON MacPointer — where the Mac's pointer is while this device is not the
                             // one moving it (the Mac's own mouse, or another device). Only when it changed, at most once
                             // per sample per device: each 30 ms tick, and at the stream's frame rate while it moves
    case fetchMenu = 27      // device → host: JSON FetchMenu — one menu's current items, asked when the device opens it,
                             // with the title it showed for that menu; without an id, the top level, and a request for
                             // every later one on this connection. Answered to that device alone, from a read of at
                             // most 1 s ago
    // Trackpad gestures (Gesture.swift), after the menus' 24, 25 and 27. Older hosts map it to `.unknown` and
    // skip it.
    case gesture = 28        // device → host: JSON TrackpadGesture — a three- or four-finger gesture the device
                             // recognized, which the Mac turns into its own shortcut (Mission Control, a Space,
                             // Apps…). Only to a host whose window list says `gestures` 1 or more
    // The clipboard (Clipboard.swift, ClipboardPolicy.swift), after the gesture's 28: 29, 30 and 31 are the Mac
    // client's side streams (pull request #66, which shares this number and shape). Older readers map it to
    // `.unknown` and skip it.
    case clipboard = 32      // both ways: JSON Clipboard. Device → host: any kind 32 subscribes the connection to
                             // the Mac's copies (an empty one at connect, while the device's Share Clipboard is
                             // on), its text becomes the Mac's clipboard, and `stop` ends the subscription; only
                             // to a host whose window list says `clipboard` 1 or more. Host → device: text copied
                             // on the Mac (or sent by another device), only to a connection that subscribed
    case fileChunk = 34      // either way: FileChunk (Files.swift) — a part of one file of an accepted transfer,
                             // #66's layout byte for byte (kept from #189). Only within a transfer kind 49 offered
                             // and its receiver accepted: device → host only to a host whose list says `files` 1 or
                             // more, host → device only to a device whose hello says `files`
    // The Mac's sound (Audio.swift), after the menus' 24, 25 and 27, the pointer's 26 and the trackpad gesture's 28,
    // and after 29–42, which PR #66 (Sill Viewer, with #72 and #73) and #78 (the clipboard's 32) take. Older readers
    // map it to `.unknown` and skip it.
    case upstreamAudio = 43          // host → device: AudioMessage — the sound of what streams: a format (JSON AudioFormat),
                             // then packets (binary AudioPackets). Only to a device whose hello lists the codec
                             // (Hello.audio), and only while Send Audio is on
    // The picture's recovery (issue #101), after the numbers open pull requests hold (29 to 31 and 33
    // to 43). Older hosts map it to `.unknown` and skip it: the device's picture then waits for the
    // stream's next keyframe, as it always did.
    case keyframeRequest = 44 // device → host, empty payload: this device's picture was interrupted (its display
                             // layer failed, or iOS stopped it while Sill was away) and waits for a keyframe,
                             // which a still window never sends by itself. The host asks its encoder for one
                             // (every device gets it, as when a device joins); never a pick of the source again.
                             // From the device once per interruption while its keyframe is due, again when it
                             // has not come in 4 s (or four round trips), 2 s apart at least (KeyframeRecovery);
                             // at most one a second per connection on the host
    // Apple Pencil pressure and tilt (Pen.swift; issue #81), after the sound's 43 and the picture's recovery's 44.
    // Older hosts map it to `.unknown` and skip it.
    case pen = 45            // device → host: JSON PenInput — an Apple Pencil on the stream as a pen: one phase of a
                             // stroke with its samples (position, pressure, tilt), which the Mac posts as the mouse
                             // events of kind 8 carrying a tablet pen's fields. Only to a host whose window list says
                             // `pencil` 1 or more; any other host gets the Pencil as kind 8
    // The Desktop's displays (DesktopDisplays.swift, issue #91), after the pen's 45 and 46, which is held for the
    // camera (the list below). Older hosts map it to `.unknown` and skip it. In the compatibility floor since both
    // apps' 0.6.2, with the window list's `desktopDisplays`, `desktopDisplay` and `desktopDisplayNames`.
    case nextDisplay = 47    // device → host, empty payload: the Desktop button tapped while the Desktop
                             // streams, so the Desktop moves to the Mac's next stop (DesktopDisplays: the
                             // main display first, then each display to its right, wrapping). Only to a host
                             // whose window list says `desktopDisplays` 2 or more; ignored unless the Desktop
                             // streams, refused while the Mac is locked. A person at the device (DisplayWake).
                             // `{"number": n}` is kept for PR #296's list
    // CCR sound keeps kind 33 and its existing API; upstreamAudio uses kind 43
    // with AudioMessage instead. Never decode one payload as the other.
    case audio = 33          // host → device: AudioPacket; only after this device explicitly subscribes
    case remoteAudioControl = 200 // device → host: RemoteAudioSubscription; fork-specific and opt-in
    case remoteAudioState = 201   // host → device: RemoteAudioState; echoes requestID and fences playback
    case epochParameterSets = 202
    case epochFrame = 203
    case microphoneControl = 204
    case microphoneState = 205
    case microphoneFrame = 206
    case microphoneReceipt = 207
    case audioRoutes = 208       // host → paired TLS client: AudioRouteState, Mac global defaults
    case changeAudioRoute = 209  // paired TLS client → host: AudioRouteSelection, explicit CAS only
    case fetchAudioRoutes = 210  // paired TLS client → host, empty: refresh without changing defaults
    case selectDisplay = 211     // client → host: human DisplaySelection only, displaySelection == 1
    case fetchCatalog = 212      // paired TLS client → host: read-only FetchCatalog
    case activateSentry = 213
    case sentryState = 214
    case forwardingControl = 217
    case forwardingState = 218
    case forwardingUplinkReserved = 219
    case forwardingDownlinkReserved = 220
    case providerCallControl = 221
    case providerCallState = 222
    case sentryReturnRequest = 223
    case sentryReturnState = 224
    case configuredCraftActionControl = 225
    case configuredCraftActionState = 226
    case activateApplication = 227 // paired device → host; preserves the capture selection
    case skyfallResult = 230
    case skyfallAudio = 231
    case applicationActivationResult = 228 // host → device; matching request only
    // A hovering Pencil's pointer over an app's own cursor (Viewport.swift's CursorKind). 50, not the 46 it was
    // written with: 46 is held for the camera, 48 for the microphone and 49 for files (2026-11-18, the plans'
    // overview, §1.1).
    case cursorKind = 50     // host → client: JSON CursorKind — whether the cursor of the kind 14 that follows it is one
                             // of macOS's standard ones or an app's own (a brush outline). Older devices skip it
    // The numbers held for work being built (2026-11-18), so that no two branches take one. None is a case
    // here yet: this build maps each to `.unknown` and skips it, and each joins the compatibility floor once
    // a public build carries it. A number becomes a case only in the work named for it, which takes its line
    // out of this list as it adds the case; a new claim adds its line here first.
    //   29–31, 33, 35–42  pull request #66 (Sill Viewer, with #72 and #73). #158 writes 33 too
    //                     (`editableFocus`): for #158 and #66 to settle
    //   46        the camera (#193): types 1 and 2 device → host (`CameraFormat`, `CameraFrame`), type 3
    //             host → device (`CameraDemand`)
    //   48        the microphone (#191, redone): device → host, type 1 its format and type 2 its packets (kind
    //             43's `AudioFormat` and `AudioPackets`), type 3 its end
    //   51–53     the iPad's Mac parity (MacParity.swift, docs/ccr-ipad-mac-parity-plan.md H6, H7): `macState`,
    //             `screenshotRequest`, `screenshotResult`
    //   54        window presets (WindowPresets.swift): `arrangeWindows`, device → host
    //   55–59     free
    //   60, 61    pull request #195's relay (`relayInvite`, `relayJoin`)
    //   62–249    free
    //   250–254   never a kind: kept for the checks' mutants to renumber kinds onto (docs/audio-plan.md §3.1)
    // Files and photos (Files.swift, docs/files-plan.md), after 48, which the allocation of 2026-11-18 gives
    // the microphone (45 the pen, 46 the camera, 50 #175's cursor kind). Older readers map it to `.unknown`
    // and skip it.
    case fileTransfer = 49   // both ways: JSON FileTransfer — a transfer's offer, answer, acknowledgements, each
                             // file's SHA-256, its result, a cancel, and a device's pick of the Mac's files; only
                             // where kind 34 may go (FilePolicy)
    case macState = 51       // host → device: JSON MacState — text focus and Accessibility Zoom, on connect and on change.
                             // Only to a device of a host whose list names the parts (MacParity); older devices skip it
    case screenshotRequest = 52 // device → host: JSON ScreenshotRequest — the display it streams, one picture of it
    case screenshotResult = 53  // host → device: ScreenshotWire — JSON ScreenshotResult, then the PNG's bytes on `ok`
    case arrangeWindows = 54 // device → host: JSON ArrangeWindows — a preset's name (or `undo`) and the display it streams. Only to
                             // a host whose list names `MacParity.windowPresets`; older hosts skip it
    case unknown = 255       // never sent: what parseHeader yields for a kind this build does not know
}

public struct StreamHeader {
    public let kind: StreamMessageKind
    public let timestamp: Double      // host wall clock, seconds since 1970 (approximate cross-device)
    public let isKeyframe: Bool
    public let payloadLength: Int
}

public struct StreamMessage {
    public static let headerLength = 14

    // Caps on what a header may announce. The length field allows 4 GiB, and a reader that simply
    // waits for the announced bytes can be held (or fed an SSH banner that parses as a 1.7 GB
    // payload), so each side refuses more than it could ever legitimately receive and closes.
    /// Any client → host message, on both doors. The largest real one is a few hundred bytes.
    public static let maxClientPayload = 1 << 20
    /// The one message of a pairing connection (kind 19).
    public static let maxPairingPayload = 4096
    /// A video frame, as a device accepts it (a Retina keyframe is 1–2 MB).
    public static let maxFramePayload = 32 << 20
    /// Any other host → device message (window lists, icons, thumbnails, the app list).
    public static let maxOtherHostPayload = 4 << 20
    /// Kind 32 either way: an 8 MiB image (Clipboard.maxImageBytes) as base64 JSON, with room.
    public static let maxClipboardPayload = 12 << 20

    /// What a host takes from a device in one message of `kind`: a kind 32 up to `maxClipboardPayload`
    /// only from a connection whose clipboard subscription takes images while this Mac's Include images is
    /// on (`clipboardImages`, HostClipboard's word to the server); every other, and every other kind,
    /// `maxClientPayload` (#300's D10: 12 MiB was allowed to every connection, one that never subscribed
    /// and a locked Mac's too).
    public static func maxClientPayload(for kind: StreamMessageKind, clipboardImages: Bool) -> Int {
        kind == .clipboard && clipboardImages ? maxClipboardPayload : maxClientPayload
    }

    /// What a device takes from a host in one message of `kind`.
    public static func maxHostPayload(for kind: StreamMessageKind) -> Int {
        switch kind {
        case .frame: return maxFramePayload
        case .clipboard: return maxClipboardPayload
        default: return maxOtherHostPayload
        }
    }

    public static func clientPayloadLimit(for kind: StreamMessageKind) -> Int {
        switch kind {
        case .skyfallAudio: return 384_036
        case .skyfallResult: return -1
        case .activateApplication: return ActivateApplication.maximumPayload
        case .applicationActivationResult: return -1
        case .microphoneControl: return 2048
        case .microphoneFrame: return 2033
        case .microphoneState, .microphoneReceipt: return -1
        case .changeAudioRoute: return AudioRoutingPolicy.maxSelectionPayload
        case .fetchAudioRoutes: return 0
        case .activateSentry: return 512
        case .sentryReturnRequest: return SentryReturnControl.maximumPayload
        case .sentryReturnState: return -1
        case .sentryState: return -1
        case .forwardingControl, .providerCallControl, .configuredCraftActionControl: return 4096
        case .providerCallState, .configuredCraftActionState, .forwardingState, .forwardingUplinkReserved, .forwardingDownlinkReserved: return -1
        case .fetchCatalog: return 256
        case .audioRoutes: return -1
        case .macState, .screenshotResult: return -1
        case .screenshotRequest: return 256
        case .arrangeWindows: return ArrangeWindows.maximumPayload
        default: return maxClientPayload
        }
    }

    public static func hostPayloadLimit(for kind: StreamMessageKind) -> Int {
        switch kind {
        case .skyfallResult: return 2048
        case .skyfallAudio: return -1
        case .applicationActivationResult: return ApplicationActivationResult.maximumPayload
        case .activateApplication: return -1
        case .sentryReturnState: return SentryReturnState.maximumPayload
        case .sentryReturnRequest: return -1
        case .forwardingState, .providerCallState, .configuredCraftActionState: return 16384
        case .providerCallControl, .configuredCraftActionControl, .forwardingControl, .forwardingUplinkReserved, .forwardingDownlinkReserved: return -1
        case .microphoneState, .microphoneReceipt, .sentryState: return 4096
        case .activateSentry: return -1
        case .microphoneControl, .microphoneFrame: return 0
        case .audioRoutes: return AudioRoutingPolicy.maxStatePayload
        case .changeAudioRoute, .fetchAudioRoutes, .fetchCatalog: return -1
        case .epochFrame: return maxFramePayload
        case .screenshotResult: return ScreenshotWire.maxPayload
        case .screenshotRequest, .arrangeWindows: return -1
        default: return maxHostPayload(for: kind)
        }
    }

    public var kind: StreamMessageKind
    public var timestamp: Double
    public var isKeyframe: Bool
    public var payload: Data
    public var requiresPresentation: Bool

    public init(kind: StreamMessageKind, timestamp: Double, isKeyframe: Bool, payload: Data, requiresPresentation: Bool = false) {
        self.kind = kind
        self.timestamp = timestamp
        self.isKeyframe = isKeyframe
        self.payload = payload
        self.requiresPresentation = requiresPresentation
    }

    public func serialized() -> Data {
        var d = Data(capacity: Self.headerLength + payload.count)
        d.append(kind.rawValue)
        d.appendBigEndian(timestamp.bitPattern)
        d.append(isKeyframe ? 1 : 0)
        d.appendBigEndian(UInt32(payload.count))
        d.append(payload)
        return d
    }

    public static func parseHeader(_ data: Data) -> StreamHeader? {
        guard data.count >= headerLength else { return nil }
        // A kind this build does not know is skipped by the reader, not a reason to stop reading:
        // an older device must keep working against a newer host and the other way round.
        let kind = StreamMessageKind(rawValue: data[data.startIndex]) ?? .unknown
        let ts = Double(bitPattern: data.readBigEndian(UInt64.self, at: 1))
        let key = data[data.startIndex + 9] == 1
        let len = Int(data.readBigEndian(UInt32.self, at: 10))
        return StreamHeader(kind: kind, timestamp: ts, isKeyframe: key, payloadLength: len)
    }
}

/// HEVC VPS/SPS/PPS as delivered by VideoToolbox, plus the NAL length-prefix size (normally 4).
public struct ParameterSets {
    public var nalUnitHeaderLength: Int
    public var sets: [Data]

    public init(nalUnitHeaderLength: Int, sets: [Data]) {
        self.nalUnitHeaderLength = nalUnitHeaderLength
        self.sets = sets
    }

    /// nalLen(1) count(1) then per set: length(2) bytes
    public func encoded() -> Data {
        var d = Data()
        d.append(UInt8(nalUnitHeaderLength))
        d.append(UInt8(sets.count))
        for s in sets {
            d.appendBigEndian(UInt16(s.count))
            d.append(s)
        }
        return d
    }

    public init?(encoded d: Data) {
        guard d.count >= 2 else { return nil }
        nalUnitHeaderLength = Int(d[d.startIndex])
        let count = Int(d[d.startIndex + 1])
        var offset = 2
        var result: [Data] = []
        for _ in 0..<count {
            guard d.count >= offset + 2 else { return nil }
            let len = Int(d.readBigEndian(UInt16.self, at: offset))
            offset += 2
            guard d.count >= offset + len else { return nil }
            result.append(d.subdata(in: (d.startIndex + offset)..<(d.startIndex + offset + len)))
            offset += len
        }
        sets = result
    }
}

extension Data {
    mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        var v = value.bigEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }

    func readBigEndian<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T {
        var v: T = 0
        let start = startIndex + offset
        _ = Swift.withUnsafeMutableBytes(of: &v) { dst in
            copyBytes(to: dst, from: start..<(start + MemoryLayout<T>.size))
        }
        return T(bigEndian: v)
    }
}

public enum PresentationMedia {
    public struct Payload {
        public let epoch: UUID
        public let media: Data
    }

    public static func encode(epoch: UUID, media: Data) -> Data {
        var uuid = epoch.uuid
        var result = withUnsafeBytes(of: &uuid) { Data($0) }
        result.append(media)
        return result
    }

    public static func decode(_ data: Data, kind: StreamMessageKind) -> Payload? {
        let cap = kind == .epochFrame ? StreamMessage.maxFramePayload : StreamMessage.maxOtherHostPayload
        guard kind == .epochFrame || kind == .epochParameterSets, data.count > 16, data.count <= cap else { return nil }
        let b = Array(data.prefix(16))
        let id = UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
        let media = Data(data.dropFirst(16))
        if kind == .epochParameterSets {
            guard let ps = ParameterSets(encoded: media), [1, 2, 4].contains(ps.nalUnitHeaderLength), ps.sets.count == 3,
                  ps.sets.allSatisfy({ $0.count >= 2 }), ps.encoded() == media,
                  zip(ps.sets, [32, 33, 34]).allSatisfy({ Int(($0.0.first! >> 1) & 0x3f) == $0.1 }) else { return nil }
        }
        return Payload(epoch: id, media: media)
    }

    public static func validFrame(_ data: Data, nalLength: Int, keyframe: Bool) -> Bool {
        guard [1, 2, 4].contains(nalLength), !data.isEmpty else { return false }
        var offset = 0
        var idr = false
        while offset < data.count {
            guard data.count - offset >= nalLength else { return false }
            var count = 0
            for byte in data.dropFirst(offset).prefix(nalLength) { count = (count << 8) | Int(byte) }
            offset += nalLength
            guard count >= 2, count <= data.count - offset else { return false }
            let first = data[data.startIndex + offset], second = data[data.startIndex + offset + 1]
            guard first & 0x80 == 0, second & 0x07 != 0 else { return false }
            let type = (first >> 1) & 0x3f
            if type == 19 || type == 20 { idr = true }
            offset += count
        }
        return !keyframe || idr
    }

    public static func serialize(_ message: StreamMessage, epoch: UUID) -> Data {
        var tagged = message
        tagged.kind = message.kind == .frame ? .epochFrame : .epochParameterSets
        tagged.payload = encode(epoch: epoch, media: message.payload)
        return tagged.serialized()
    }

    public static func adapt(_ data: Data, modern: Bool) -> Data? {
        guard let header = StreamMessage.parseHeader(data), data.count == StreamMessage.headerLength + header.payloadLength else { return nil }
        let tagged = header.kind == .epochFrame || header.kind == .epochParameterSets
        if modern { return header.kind == .frame || header.kind == .parameterSets ? nil : data }
        guard tagged else { return data }
        guard let payload = decode(Data(data.dropFirst(StreamMessage.headerLength)), kind: header.kind) else { return nil }
        return StreamMessage(kind: header.kind == .epochFrame ? .frame : .parameterSets,
                             timestamp: header.timestamp, isKeyframe: header.isKeyframe, payload: payload.media).serialized()
    }
}

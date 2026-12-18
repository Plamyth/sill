import Foundation

/// Picture in Picture (issue #291, docs/picture-in-picture-plan.md): when Sill lets iOS take a window's
/// picture into its Picture in Picture window as the person leaves Sill, what counts as someone watching or
/// hearing while it shows, what Sill keeps doing by itself meanwhile, and what ends it. PictureInPicture.swift
/// carries it out with AVKit; nothing here knows of AVKit, UIKit or the clock.
///
/// - Offered (`qualifies`, `offered`): the switch on, iOS supporting it, the session connected and streaming
///   a source whose picture has come, no cover over it (a locked Mac, another user, Unlocking…), and this the
///   window Sill offers it for (`chosen`). Sill never starts it itself: iOS does, as the person leaves (App
///   Review rejects an app that starts it on its way to the background).
/// - One window (`chosen`): of Sill's windows in front, the one used last that qualifies; while none is in
///   front (Sill on its way out, or away), the last choice stands, so the scene's own activation never takes
///   the offer away while iOS decides.
/// - Watched (`pictureWatched`), heard (`soundHeard`), running (`running`): Picture in Picture counts as the
///   foreground for the picture's keyframe asks and for the Mac's sound while it plays, and for what Sill
///   does by itself in the foreground (the reconnect's dials, a browser made again) while it is active,
///   paused or not.
/// - Paused (`frozen`, `pauseEnds`): the picture frozen and silent, the connection kept; ten minutes paused
///   ends it.
/// - Ends (`stops`): the session's end, the window back in front, the device's lock, ten minutes paused.
/// - Ended with Sill in the background (`endsSession`, #379): the session ends with it, closed from this
///   side, so the Mac stops at once; the automatic reconnect waits for Sill's return.
/// - Only there (`onlyInPictureInPicture`): while the picture shows only in Picture in Picture, the device's
///   own pointer move and its viewports wait for Sill's window, and the Mac's copies are not written to the
///   device's clipboard.
///
/// Pure: Foundation only, checked with swiftc (Tests/checks/picture-in-picture). Times are systemUptime.
enum PictureInPicturePolicy {
    /// The switch's default, Settings › This iPad (This iPhone) › Picture in Picture: on (the user's decision of
    /// 2026-12-18: the iPad should feel like the Mac itself, so leaving Sill keeps the connection in iOS's small
    /// window). It keeps the radio, the decoder and the Mac's stream running while Sill is away; the ten-minute
    /// pause limit and the lock still end it. A device that chose either way keeps its choice. The one place
    /// the default is written.
    static let defaultOn = true

    /// Paused this long, Picture in Picture stops: nobody is watching, and a paused window must not keep a
    /// Mac streaming all night (DeviceIdlePolicy.idleLimit's ten minutes, the same thought).
    static let pausedLimit: Double = 600

    /// Picture in Picture as AVKit has said it is, for one window's session.
    struct State: Equatable {
        /// From `willStart` to `didStop`, or to a failed start: the picture is in iOS's window, or on its way.
        var active = false
        /// The person paused it in that window (the playback delegate's `setPlaying(false)`); play ends it,
        /// and so does the end of Picture in Picture.
        var paused = false

        static let off = State()
    }

    // MARK: - Offered

    /// One window's session as it is now: everything but the choice among windows.
    struct Session: Equatable {
        /// Settings › This iPad › Picture in Picture.
        var switchOn: Bool
        /// iOS supports Picture in Picture on this device (AVPictureInPictureController).
        var supported: Bool
        /// The session is connected (StreamClient.connected).
        var connected: Bool
        /// A source streams: a window or the Desktop (StreamClient.active).
        var streaming: Bool
        /// Its picture has come: the stream's format is known (StreamClient.videoSize).
        var pictureCame: Bool
        /// A cover hides the picture in Sill: the Mac locked, another user on it, or Unlocking…
        /// (StreamClient.lockShade).
        var covered: Bool
    }

    /// Whether this session's picture may go into Picture in Picture, its window chosen.
    static func qualifies(_ s: Session) -> Bool {
        s.switchOn && s.supported && s.connected && s.streaming && s.pictureCame && !s.covered
    }

    /// Whether iOS may take this window's picture into Picture in Picture as the person leaves Sill
    /// (`canStartPictureInPictureAutomaticallyFromInline`).
    static func offered(_ s: Session, chosen: Bool) -> Bool { chosen && qualifies(s) }

    /// One of Sill's windows, for the choice.
    struct Window: Equatable {
        /// Which window (the caller's own numbering).
        var id: Int
        /// Its scene is foreground active: the person can see it.
        var foregroundActive: Bool
        /// Its session qualifies (`qualifies`).
        var qualifies: Bool
        /// When the person last used it (DeviceIdlePolicy.lastUse); nil when never.
        var lastUsedAt: Double?
    }

    /// The window whose session Picture in Picture belongs to: of the windows in front whose session
    /// qualifies, the one used last (a window never used counts as used before every other; among windows
    /// used at the same moment, the first listed). While none of Sill's windows is in front, `previous`,
    /// as long as it is still listed: iOS decides as Sill leaves, after its scenes stop being active, and the
    /// choice made while the person was in Sill must stand then. Nil: none.
    static func chosen(_ windows: [Window], previous: Int?) -> Int? {
        guard windows.contains(where: \.foregroundActive) else {
            guard let previous, windows.contains(where: { $0.id == previous }) else { return nil }
            return previous
        }
        var best: Window?
        for w in windows where w.foregroundActive && w.qualifies {
            guard let b = best else { best = w; continue }
            if (w.lastUsedAt ?? -.infinity) > (b.lastUsedAt ?? -.infinity) { best = w }
        }
        return best?.id
    }

    // MARK: - While it shows

    /// The picture is in front of someone: its window's scene is foreground active, or Picture in Picture
    /// shows it playing. KeyframeRecovery asks the Mac for a keyframe for an interrupted picture only then.
    static func pictureWatched(sceneForegroundActive: Bool, pip: State) -> Bool {
        sceneForegroundActive || (pip.active && !pip.paused)
    }

    /// The Mac's sound is heard: the app and this window's scene in the foreground, as before Picture in
    /// Picture, or Picture in Picture playing. (Muted and Send Audio are the sound's own: AudioOutput.)
    static func soundHeard(appForeground: Bool, sceneForeground: Bool, pip: State) -> Bool {
        (appForeground && sceneForeground) || (pip.active && !pip.paused)
    }

    /// Sill runs as in the foreground for what it does by itself only there (the automatic reconnect's dials
    /// of a listed row, a failed browser made again): the app is not in the background, or Picture in Picture
    /// keeps it running, paused or not. A stay in the background that this covered throughout is no trip to
    /// the background: iOS never suspended the app, so the browsers need not be made again on the return.
    static func running(appForeground: Bool, pip: State) -> Bool { appForeground || pip.active }

    /// The picture is frozen: Picture in Picture is paused, so no frame goes onto the layer, which keeps its
    /// last picture; the connection keeps reading.
    static func frozen(_ pip: State) -> Bool { pip.active && pip.paused }

    /// Whether a paused Picture in Picture has been paused long enough to stop: `pausedLimit` since
    /// `pausedAt`, still paused. Against the time it is due, not `now - pausedAt >= pausedLimit`:
    /// (p + 600) - p can round below 600, and a look at exactly the time it was told would find nothing due
    /// (KeyframeRecovery's ask has the same rounding). A clock gone back reads as a pause just begun.
    static func pauseEnds(pip: State, pausedAt: Double?, now: Double) -> Bool {
        guard frozen(pip), let pausedAt else { return false }
        return now >= pausedAt + pausedLimit
    }

    /// The picture shows only in Picture in Picture: it is active and its window is not in front, so the
    /// person is in another app. Then nothing of the device's own goes to the Mac (its pointer's move to the
    /// middle of a new frame waits), no viewport goes either (a layout iOS makes for its snapshots must not
    /// resize the Mac's window or restart its stream), and the Mac's copies are not written to this device's
    /// clipboard (they would replace what the person copies in the app in front; before Picture in Picture,
    /// Sill was suspended there and they never came). Each waits for Sill's window, or is dropped.
    static func onlyInPictureInPicture(sceneForegroundActive: Bool, pip: State) -> Bool {
        pip.active && !sceneForegroundActive
    }

    /// What ends Picture in Picture.
    enum Ending: Equatable {
        /// The session ended: a goodbye, the Mac quitting Sill, a loss no move carries, Disconnect.
        case sessionEnded
        /// Its window's scene is foreground active again: the person is back in Sill.
        case backInFront
        /// The device locked (iOS says protected data is about to go, which needs a passcode).
        case deviceLocked
        /// Paused for `pausedLimit` (`pauseEnds`).
        case pausedTooLong
    }

    /// Whether `ending` stops Picture in Picture now. A move to another path is none of these: the session
    /// goes on, and so does Picture in Picture.
    static func stops(_ ending: Ending, pip: State) -> Bool {
        switch ending {
        case .sessionEnded, .backInFront, .deviceLocked: return pip.active
        case .pausedTooLong: return frozen(pip)
        }
    }

    // MARK: - Ended with Sill in the background

    /// Whether this change of Picture in Picture ends its window's session (#379): it was on and is off
    /// (AVKit's didStop, or a start that failed), and the app is in the background, so nothing keeps Sill
    /// running now (`running`) and nobody sees the picture. Whatever ended it: the device's lock, the
    /// window's close button, ten minutes paused, a failed start. Left open, the session ran on until iOS
    /// stopped Sill, Sill reading the stream at a trickle meanwhile (an iPhone 15 Pro locked during it, #379:
    /// about 40 s from the lock, the last 38 at a trickle; when in those 40 s it ended is not known): the
    /// Mac kept capturing for a device nobody looked at, frames up to 35 s late, and read the backlog as a
    /// link too slow for its quality. StreamClient closes the connection itself instead, so the Mac stops
    /// at once and blames nothing, and holds the automatic reconnect until Sill is back, as after a stay in
    /// the background that iOS suspended. Never with Sill in the foreground (its window back in front,
    /// opened while it showed), never at a pause (the connection is kept: `frozen`), never in a stay in the
    /// background without it (iOS suspends Sill as before). StreamClient looks again `endSettle` later
    /// (`endSessionIfAway`, which no check runs), and the session ends only if both looks say so.
    static func endsSession(from old: State, to new: State, appForeground: Bool) -> Bool {
        old.active && !new.active && !appForeground
    }

    /// How long after Picture in Picture ends with Sill in the background the rule is looked at again
    /// (`endsSession`): the window's return button stops it as iOS brings Sill forward, in an order iOS does
    /// not document, and a return that lands within this of the stop keeps its session. Half a second, as
    /// long as the look at a start with the window in front (PictureInPicture's `settle`).
    static let endSettle: Double = 0.5

    // MARK: - The handoff as Sill leaves

    /// How long after Sill goes to the background its offered picture's layer stays as it was, still fed the
    /// Mac's frames, while iOS has not started Picture in Picture yet (`keepsLayer`). iOS starts it during the
    /// leaving animation; the background task Sill holds then runs longer than this.
    static let handoffGrace: Double = 2

    /// Whether this window's display layer stays in place and fed as its scene leaves the screen. AVKit's
    /// controller holds that layer, and iOS starts Picture in Picture automatically only from a controller whose
    /// layer is there and playing as Sill leaves: a layer torn down for the background (the return's keyframe
    /// wait) takes the controller with it, and nothing starts. So the layer stays while Picture in Picture shows,
    /// and while the picture is offered until `handoffGrace` after the background; past that, iOS did not start
    /// it, and the background's teardown runs as without the offer.
    static func keepsLayer(pipActive: Bool, offered: Bool, appBackgrounded: Bool, graceOpen: Bool) -> Bool {
        pipActive || (offered && (!appBackgrounded || graceOpen))
    }

    // MARK: - One window's Picture in Picture over time

    /// One window's Picture in Picture across AVKit's callbacks and Sill's own endings: its state, when it
    /// was paused, and what each event asks of PictureInPicture.swift, which only carries the answers out
    /// (AVKit's calls, the frozen picture, the sound, the next look). Main thread there.
    struct Lifecycle: Equatable {
        private(set) var state = State.off
        /// When the person paused it (`setPlaying(false)`); nil while it plays or is off.
        private(set) var pausedAt: Double?

        /// What the glue does after an event.
        struct Effects: Equatable {
            /// Stop Picture in Picture (AVPictureInPictureController.stopPictureInPicture); AVKit's didStop follows.
            var stop = false
            /// Tell AVKit the playback state changed (invalidatePlaybackState), after a play or a pause.
            var invalidate = false
            /// Look again at this time (`tick`): a pause's end.
            var lookAt: Double?

            static let none = Effects()
        }

        /// AVKit's willStart (iOS started it as the person left Sill, or DEBUG's stand-in did): it plays, and
        /// AVKit is told so (invalidatePlaybackState after every start, the reference says).
        mutating func willStart() -> Effects {
            guard !state.active else { return .none }
            state = State(active: true, paused: false)
            pausedAt = nil
            return Effects(invalidate: true)
        }

        /// AVKit's didStop, or a failed start: off, whatever it was.
        mutating func ended() -> Effects {
            state = .off
            pausedAt = nil
            return .none
        }

        /// The playback delegate's setPlaying, from the window's play and pause button: a pause freezes the
        /// picture and the sound and is looked at again when it has lasted `pausedLimit`; a play lets the live
        /// picture back. Only while it is active (AVKit asks nothing else); a repeat of what it is already
        /// changes nothing but AVKit's view of it.
        mutating func setPlaying(_ playing: Bool, now: Double) -> Effects {
            guard state.active else { return .none }
            var effects = Effects(invalidate: true)
            if playing {
                state.paused = false
                pausedAt = nil
            } else if !state.paused {
                state.paused = true
                pausedAt = now
            }
            if let pausedAt { effects.lookAt = pausedAt + PictureInPicturePolicy.pausedLimit }
            return effects
        }

        /// One of Sill's endings: stops it when `stops` says so.
        mutating func ending(_ ending: Ending) -> Effects {
            Effects(stop: PictureInPicturePolicy.stops(ending, pip: state))
        }

        /// A look at the clock: a pause that has lasted `pausedLimit` stops it; one that has not is looked
        /// at again then.
        mutating func tick(now: Double) -> Effects {
            if PictureInPicturePolicy.pauseEnds(pip: state, pausedAt: pausedAt, now: now) {
                return ending(.pausedTooLong)
            }
            guard PictureInPicturePolicy.frozen(state), let pausedAt else { return .none }
            return Effects(lookAt: pausedAt + PictureInPicturePolicy.pausedLimit)
        }
    }

    // MARK: - Words

    enum Copy {
        /// The switch's title, in the Settings panel's This iPad (This iPhone) group.
        static let title = "다른 앱으로 갈 때 작은 화면(PiP)으로 연결 유지"

        /// Under the switch: what it does, what the window shows, how to come back, and iOS's own switch,
        /// without which iOS never starts it (the plan's open question 2). Named, not where it is: an iPhone
        /// keeps it in Settings › General › Picture in Picture, and iPadOS 26 moved the iPad's, so a path could
        /// be wrong on one of them.
        static func footnote(mac: String) -> String {
            "다른 앱으로 이동해도 \(mac) 화면이 작은 창(PiP)에 계속 표시되고 연결이 유지됩니다. 작은 창에서는 화면만 볼 수 있습니다. "
                + "Mac 소리 전송이 켜져 있으면 소리도 들립니다. 창을 탭하면 다시 연결하지 않고 Sill로 돌아옵니다. "
                + "기기 설정에서 ‘화면 속 화면 자동 시작’을 켜야 합니다."
        }
    }
}

/// What Sill trusts of its connection right after it comes back (docs/picture-in-picture-plan.md, "the return").
/// The Mac drops a device that stops reading for `hostDropsAfter` seconds, so a stay in the background that
/// Picture in Picture did not cover (iOS suspended Sill) always cost the session, and the dead socket may say
/// nothing for the whole of the liveness window (`StreamClient.livenessFloor`, 6 s: no FIN reaches a device whose
/// radio slept). A return after such a stay lets it stay silent only `returnGrace` seconds before it is called
/// lost and the reconnect dials (a live session answers the next ping within a round trip); any shorter stay, or
/// one Picture in Picture covered, keeps the full window. Pure: Foundation only.
enum ReturnLivenessPolicy {
    /// The Mac's own limit for a device that reads nothing (the plan's "no frame drained for 4 s").
    static let hostDropsAfter: Double = 4
    /// How long a connection may stay silent after such a return before it counts as lost.
    static let returnGrace: Double = 2

    /// Seconds of silence still allowed right after the return, out of `limit` (the liveness window now in
    /// force). `awayFor`: seconds Sill ran as in the background (suspended, not Picture in Picture), nil when
    /// it was never.
    static func silenceAllowed(awayFor: Double?, limit: Double) -> Double {
        guard let awayFor, awayFor >= hostDropsAfter else { return limit }
        return min(limit, returnGrace)
    }
}

/// What happens to the automatic reconnect when a saved Mac's connection ends, and on Sill's return
/// (docs/picture-in-picture-plan.md, "the return"). Pure: Foundation only.
enum ReturnReconnectPolicy {
    /// Whether a saved Mac's connection that ended without a goodbye stops its automatic reconnect for good.
    /// Only a dial whose winner never brought its window list keeps the dial's rule (`dialStops`:
    /// RemoteDialPolicy.retryDisposition said `.stop`, a refusal or a stranger at the address). A session that
    /// ran was the Mac's, pinned and admitted, so any end of its transport is a loss to reconnect after,
    /// whatever error the socket gave: iOS reclaims a suspended app's sockets, which then end with errors no
    /// dial rule names (ENOTCONN, EBADF, a TLS close).
    static func endStopsReconnect(sessionRan: Bool, dialStops: Bool) -> Bool {
        !sessionRan && dialStops
    }

    /// Whether Sill's return to the foreground starts the launch's automatic connection to the preferred
    /// saved Mac again: the primary window, nothing connected, nothing dialing, no automatic reconnect that
    /// still dials, and a Mac it may dial unasked. The return then does what a new launch does, so no
    /// stay in the background ever leaves Sill waiting for a tap (its primary window has no button for one).
    static func rearmsOnReturn(primary: Bool, connected: Bool, dialing: Bool, reconnectLive: Bool, target: Bool) -> Bool {
        primary && !connected && !dialing && !reconnectLive && target
    }
}

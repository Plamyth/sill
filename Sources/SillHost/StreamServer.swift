import Foundation
import Network
import StreamProtocol

final class SourcePublicationAdmission: @unchecked Sendable {
    private let lock = NSLock()
    private var current = true
    private let isCurrent: () -> Bool

    init(isCurrent: @escaping () -> Bool = { true }) { self.isCurrent = isCurrent }

    func invalidate() {
        lock.lock(); defer { lock.unlock() }
        current = false
    }

    func publish(_ body: () -> Void) {
        lock.lock(); defer { lock.unlock() }
        guard current, isCurrent() else { return }
        body()
    }
}

/// Advertises _sill._tcp over Bonjour and pushes messages to every connected client.
/// Slow clients drop delta frames rather than building a queue (that queue is latency).
///
/// Test only, read once from the environment, never set outside a test and not in the README:
/// `SILL_TEST_SERVICE_TYPE=_silltest._tcp` registers a host that otherwise does not advertise (the
/// `--synthetic` hosts) as "Sill test ‹pid›" under that type, with the listener's own peer-to-peer
/// flag, so a dns-sd browse can check whether the registration includes AWDL while no device (they
/// browse `_sill._tcp` only) ever finds it. `SILL_TEST_SWAP_FAIL=port` makes a Direct Wireless
/// replacement's same-port bind fail as EADDRINUSE without binding, and `=all` its any-port bind
/// too, so the fallback and the listener-failure rule can be exercised without a real conflict.
/// `SILL_TEST_PEER_TO_PEER_INTERFACE=en0` counts a client whose address is scoped to that interface
/// as one on peer-to-peer Wi-Fi, so turning Direct Wireless off disconnects it: a link-local test
/// client on en0 stands in for a device on awdl0, which no test can reach.
/// `SILL_TEST_ORIGIN=vpn|internet` makes loopback sources classify as that origin, so the origin
/// gate can refuse a test client; `SILL_TEST_REMOTE_ORIGIN=vpn|internet` does so at the remote door
/// alone, so one loopback host serves a device away from home (the remote door) beside one at home
/// (the home door, where loopback stays loopback): docs/remote-bundle-plan.md's H8 and S4. At the
/// remote door a loopback client is a relay on this Mac, away from home, without either
/// (OriginPolicy.atRemoteDoor, issue #326); `SILL_TEST_REMOTE_ORIGIN=lan` makes it this network
/// instead, a device at home that dialled the remote door ("by address"). `SILL_TEST_MIN_DEVICE_VERSION=1.2` raises the device floor
/// (DeviceGate) from "0", so the gate below runs, and `SILL_TEST_GOODBYE='<JSON>'` makes its
/// refusals send that kind 22 payload instead (a reason this build does not know, for the device's
/// tests). `SILL_TEST_LOOPBACK=1` makes both doors listen on 127.0.0.1 alone, so a test host takes
/// no connection from another machine (the Application Firewall never asks) and `lsof` shows it as
/// `127.0.0.1:PORT`: devices and test clients on this Mac, the simulator included, reach it by
/// 127.0.0.1. All are honoured only on a test host (DoorPolicy.isTestHost: one that does not
/// advertise and is not Sill.app's own executable), so a stray variable can never touch a real host.
///
/// The home door (this listener) admits only loopback, link-local (AWDL included) and this Mac's
/// own networks (OriginPolicy): a refused connection is cancelled with zero bytes from Sill and
/// only counted, one summary line a minute at most. Every client message is capped at
/// `StreamMessage.maxClientPayload`. It speaks one of three ways (`HomeDoorMode`,
/// docs/home-pairing-plan.md §4.5): plain TCP as it always has (the CLI without --pairing), its
/// origin checked at `.ready`; TLS 1.3 with both keys pinned, admitted by `Door(.home)` exactly as
/// the remote door admits (Sill.app, SillHost --pairing), with `p` in its TXT record; or not at all
/// (the identity could not be loaded: fail closed).
///
/// The device gate (DeviceGate, `gate`): with the floor above "0", a ready session on any door is
/// held unregistered until its first message, which must be a hello the floor admits; any other
/// device gets kind 22 "update" and is closed, never registered. At a TLS door (the remote door,
/// and the home door in Sill.app and SillHost --pairing) the hello is the first message inside TLS
/// and the gate runs in its Door once the key is admitted, one place for both doors; the Door then
/// judges again what changed while it was held (DoorPolicy.afterGate: the key removed, Require
/// pairing turned on, Remote Access or internet access off, the session limit; and at home Direct
/// Wireless turned off). The plain home door (the CLI without --pairing) runs it at `.ready`, Direct
/// Wireless's change included. With the floor at "0" (every build that ships so far) nothing
/// waits, and a device's hello is only logged.
///
/// Each TLS door's Door hands its admitted sessions here (`serve`), so every door shares the
/// framing, the catalog and the stream; remote clients get their own eviction (silence, a longer
/// drain backstop) and pacing, by the bytes their connection has not taken (`paceRemote`), because
/// a slow uplink is normal there. A session at a TLS home door is a home client in all of this: the
/// home rule of `broadcast` and the home eviction, as on the plain door.
final class StreamServer {
    private enum VideoLane: Equatable { case unassigned, legacy, peer }
    private final class PeerVideo {
        var tabletRate: RateGovernor.Tablet?
        var admission = VideoEpochAdmission.stopped
        var publication: SourcePublicationAdmission?
        var capture: LockGate.PeerCapture?
        var lastParameterSets: Data?
        var streaming = false
        var lastRemoteKeyframeRequest: TimeInterval = 0
    }
    private final class Client {
        let connection: NWConnection
        var admissionCurrent: (() -> Bool)?
        let screenDemandIncarnation = UUID()
        var screenDemandIdentity: RemoteScreenDemandObservation.Source?
        var screenDemandExpiresAt: TimeInterval = 0
        var screenDemandPending = false
        var videoLane = VideoLane.unassigned
        let peerVideo = PeerVideo()
        var peerPointerRect: CGRect?
        /// Set only by the coordinator's first direct catalog, after source-fence admission.
        var catalogSent = false
        var latestCatalog: StreamMessage?
        var catalogAdmission: SourcePublicationAdmission?
        var microphoneCatalogGrant: HostLocalOwnerGrant?
        var inflight = 0          // every message still unacknowledged (backpressure for delta drops)
        var inflightFrames = 0    // video frames only
        var oldestUnackedFrameAt: TimeInterval?   // last time a frame was drained, or queued from 0 (dead-peer detection)
        /// When each frame it has not taken was handed to its connection (Backlog.FrameTimes, by the clock of system
        /// uptime): the ceiling's oldest wait, and at home the time cap's (HomePacing.homeLate).
        var frameTimes = Backlog.FrameTimes()
        /// It was dropped (`evicts`, or away its silence): its one line printed, its connection cancelled, nothing more
        /// queued for it, until its state handler forgets it.
        var evicted = false
        /// When it was admitted (registered), which is when the dead-peer grace starts.
        var connectedAt = Date().timeIntervalSince1970
        var needsKeyframe = true
        var lastStatsPrint = 0.0  // CFAbsoluteTime of the last clientStats line, to rate-limit the log
        /// The worst frame age and rtt reported since that line, -1 for none. The next line prints
        /// them, so a report the rate limit skips still shows its spike. Only newer clients send maxima.
        var worstFrameAgeSincePrint = -1
        var worstRttSincePrint = -1
        /// The sound's packets too late to play (ClientStats.audioLate) reported since that line.
        var audioLateSincePrint = 0
        /// Which door and from where: `.home(origin, peer:)` decided at `.ready`, or the remote door's.
        var route = ClientRoute.home(.loopback, peer: nil)
        /// The device's own name from its last ClientStats, cleaned (SafeText), for its stats line
        /// and the line that says why it was disconnected; nil until its first report.
        var device: String?
        /// A home client's link (ClientLink.route) as last reported (`onClientConnected`, then
        /// `onClientRouteChanged` on a change): Wired, Wi-Fi, Direct or nil. Read once it is
        /// registered (admitted at `.ready`): a path update before that reports nothing, the device
        /// has no row yet. Always nil for a remote session, whose card names its route instead.
        var link: ClientLink.Route?
        /// The last header received from it (remote clients: silence eviction).
        var lastHeardAt = Date().timeIntervalSince1970
        /// When its connection last took something the Mac sent, or something was queued with nothing waiting: how long
        /// its sends have been stuck (run 9 of PR #400, DarkenPolicy.Departure.stuckFor). A send that failed (the end
        /// itself) is no progress, and is remembered (`sendFailed`), so a link stuck before a reset still reads stuck
        /// whichever the network queue hands on first.
        var lastProgressAt = Date().timeIntervalSince1970
        var sendFailed = false
        /// The Mac itself closed it (run 9): for silence, a stalled link, or its own user's cut; nil for the device's
        /// or the network's end.
        var endedByMac: DarkenPolicy.Departure.ByMac?
        /// No keyframe has reached it since it was admitted or the stream changed: a remote client's
        /// next one goes out whatever its queue holds, and no client's skipped frames count against
        /// its link meanwhile (LinkJudge: that wait is the connect or a restart, not the link).
        var awaitingFirstKeyframe = true
        /// Remote clients: a frame was dropped for it and a keyframe should be asked for, when
        /// `remoteKeyframeDue` (at most every 2 s across all remote clients, later beside a home one).
        var keyframeWanted = false
        /// When a message was last handed to it (TLS clients skip a tick right after one).
        var lastSentAt: TimeInterval = 0
        /// Its connection is TLS: every remote session, and every home session at a TLS home door.
        var encrypted = false
        /// A TLS home session over the USB cable to an iPhone or iPad (CableLink, read at
        /// registration): no radio to keep awake, so no ticks.
        var onCable = false
        /// Bytes handed to the connection that it has not taken yet (`.contentProcessed`), every
        /// message `inflight` counts and the sound's (`sendAudio`, which `inflight` leaves out):
        /// every client's, which its link judge reads (the home branch of `broadcast` never does),
        /// and away `paceRemote`'s budget; and, remote clients only, the keyframes among them it is
        /// still taking (sequence number and size, oldest first), with their bytes. Usually none or
        /// one; two when a keyframe comes while another is still being taken: a restarted stream's
        /// first (a pick, a rotation, a settings change), or the next one on a link that takes a
        /// keyframe longer than the time between two.
        var pendingBytes = 0
        var keyframesInFlight: [(seq: Int, bytes: Int)] = []
        var keyframeBytesInFlight = 0
        var keyframeSeq = 0
        /// Remote clients: the smallest backlog since the keyframes it was taking were all taken,
        /// which starts at what they left behind them (the frames that queued while they were).
        var backlogFloor = 0
        /// Home clients: frame pacing, in-flight keyframe wave and deferred recovery requests.
        var homePacing = HomePacing()
        /// Its link (docs/remote-bundle-plan.md §6): this second's frames sent and withheld (not
        /// those before its first keyframe) and the bytes its connection took, closed by the sweep
        /// each second into the judge.
        var sentThisSecond = 0
        var withheldThisSecond = 0
        var takenThisSecond = 0
        var judge = LinkJudge()
        /// The bitrate its link carries under the cap (RateGovernor, H8), closed with the judge's
        /// second; nil before it is registered. Its median frame age from this second's report.
        var rate: RateGovernor?
        var frameAgeThisSecond: Int?
        /// The plain home door's device gate is reading its first message (floor above "0"): not
        /// registered yet. (A TLS door's gate runs in its Door, before the session reaches `serve`.)
        var judging = false
        /// Plain home door: the listener that accepted it included peer-to-peer Wi-Fi (Direct
        /// Wireless on), so it may run over AWDL; the gate checks again as it admits one.
        var acceptedPeerToPeer = false
        /// A hello (kind 23) came on this connection: only the first counts.
        var helloSeen = false
        var role = StreamPeerRole.viewer
        var forwardingExchange: ForwardingExchange?
        var providerExchange: ProviderExchange?
        var configuredCraftExchange: ConfiguredCraftExchange?
        var forwardingObserved = false
        var presentationInput = false
        /// The Mac no longer serves it (`closeSessions`: its pairing removed, Remote Access or internet
        /// access off, Require pairing on), set as it is told goodbye: until its connection closes (at
        /// most `within`, 0.25 s), its receive loop hands on nothing but the up of a key or a button
        /// (RevokedInput.mayLetGo), which the coordinator posts only if it lets go of something this
        /// device holds down on the Mac. Security scan finding 10.
        var revoked = false
        /// The input messages (kind 8) read from it. Every kind 26 sent to it carries the count, so the
        /// device can drop one the host built before it read that device's latest input
        /// (docs/pointer-visibility-plan.md §3.3).
        var inputsRead = 0
        /// The last kind 26 sent to it; nil also while it drives the pointer, so the next one goes out
        /// whatever it says.
        var lastPointer: MacPointer?
        /// Only this connection's explicit, current opt-in authorizes Mac sound.
        var remoteAudioEnabled = false
        var remoteAudioAfterSequence: UInt64 = .max
        /// The codec of the Mac's sound it gets, from its hello (`AudioCodec.choose`); nil for a device
        /// that plays none (every device before 2026-09-27, a test client without --audio), which is
        /// sent no kind 43.
        var audioCodec: String?
        /// The epoch whose format it was sent: a packet of another epoch goes after that epoch's format.
        var audioEpochSent: Int?
        /// Sound messages handed to its connection and not taken yet (`audioCap`).
        var audioUnsent = 0
        var homeRequests = HomePacing.Requests()
        /// Its hello said it shows a Mac's off-console view (`Hello.offConsoleView`; docs/off-console-plan.md):
        /// it is sent the view's window list (`broadcastList`), every other device the plain one.
        var viewsOffConsole = false
        /// Its clipboard subscription takes images while this Mac's Include images is on (HostClipboard's
        /// word, `setClipboardImages`): only then may its kind 32 be up to 12 MiB
        /// (StreamMessage.maxClientPayload(for:clipboardImages:)).
        var clipboardImages = false
        /// The clipboard's image path (`sendClipboardImage`): the newest image waiting for its connection to
        /// be idle, and the bytes of the one crossing it (handed over, not taken yet). While either is
        /// there its frames are withheld (`imageBusy`).
        var pendingImage: Data?
        var imageBytesInFlight = 0
        var imageBusy: Bool { pendingImage != nil || imageBytesInFlight > 0 }
        /// Since when an image has waited for it or crossed it without a break (ClipboardPolicy.imageStalls).
        var imageSince: TimeInterval?
        /// The bytes of its kinds 34 and 49 handed to FileHub and not dealt with yet (`onFileMessage`): past
        /// `fileBacklog` its receive loop waits for the hub, so a device that ignores its window (FileFlow)
        /// holds no more than that of this Mac's memory, and a slow volume slows only its own sender.
        var filesQueued = 0
        var readPaused = false
        /// Its hello said it takes files from the Mac (`Hello.files`; docs/files-plan.md §5.1): FileHub may offer
        /// it files and answer its pick. Read by the coordinator through the hello itself.
        var takesFiles = false
        /// One part of a file of the Mac's on its way to it (kind 34, from FileHub): it waits here, never more
        /// than one, until the connection holds little and the picture needs nothing (`pumpFileSlot`).
        var fileSlot: Data?
        init(_ c: NWConnection) { connection = c }
    }

    /// How much of one device's files may wait for FileHub before its receive loop waits too: four times
    /// the largest window a well-behaved device keeps (FileFlow.homeIdle), so one never meets it.
    static let fileBacklog = 4 * FileFlow.homeIdle

    /// The network queue: both doors, their connections, the verify blocks and the timers.
    let queue: DispatchQueue
    private let connectionQueueKey = DispatchSpecificKey<Bool>()
    private var clients: [ObjectIdentifier: Client] = [:]
    private var remoteAudioEpoch: UInt64 = 0
    private let remoteAudioDrain = DispatchGroup()
    private var lastParameterSets: Data?
    private var forwardingTracesRemaining = 64
    final class ForwardingExchange: @unchecked Sendable {
        let control: AudioForwardingControl
        let ticket = UUID()
        private let lock = NSLock()
        private var valid = true
        let startedAt = DispatchTime.now().uptimeNanoseconds
        private var firstMainCheckAt: UInt64?
        private var deadline: UInt64 { startedAt + 10_000_000_000 }
        init(control: AudioForwardingControl) { self.control = control }
        var isCurrent: Bool {
            lock.lock(); defer { lock.unlock() }
            // handleForwarding's first authority check is its first MainActor access.
            if Thread.isMainThread, firstMainCheckAt == nil { firstMainCheckAt = DispatchTime.now().uptimeNanoseconds }
            return valid && DispatchTime.now().uptimeNanoseconds < deadline
        }
        func timingFields(replyQueuedAt: UInt64, endedAt: UInt64) -> String {
            lock.lock(); defer { lock.unlock() }
            func ms(_ end: UInt64, _ start: UInt64) -> Double { Double(end >= start ? end - start : 0) / 1_000_000 }
            return "receivedNs=\(startedAt) endedNs=\(endedAt) firstMainCheckMs=\(firstMainCheckAt.map { String(ms($0, startedAt)) } ?? "unobserved") handlerToReplyMs=\(firstMainCheckAt.map { String(ms(replyQueuedAt, $0)) } ?? "unobserved") replyQueueMs=\(ms(endedAt, replyQueuedAt))"
        }
        func invalidate() { lock.lock(); defer { lock.unlock() }; valid = false }
    }
    final class ProviderExchange: @unchecked Sendable {
        let control: ProviderCallControl
        let ticket = UUID()
        private let lock = NSLock()
        private var valid = true
        private let deadline = DispatchTime.now().uptimeNanoseconds + 10_000_000_000
        init(control: ProviderCallControl) { self.control = control }
        var isCurrent: Bool {
            lock.lock(); defer { lock.unlock() }
            return valid && DispatchTime.now().uptimeNanoseconds < deadline
        }
        func invalidate() { lock.lock(); defer { lock.unlock() }; valid = false }
    }
    final class ConfiguredCraftExchange: @unchecked Sendable {
        let control: ConfiguredCraftActionControl
        let ticket = UUID()
        private let lock = NSLock()
        private var valid = true
        private var task: Task<Void, Never>?
        private let deadline = DispatchTime.now().uptimeNanoseconds + 10_000_000_000
        init(control: ConfiguredCraftActionControl) { self.control = control }
        var isCurrent: Bool {
            lock.lock(); defer { lock.unlock() }
            return valid && DispatchTime.now().uptimeNanoseconds < deadline
        }
        func attach(_ task: Task<Void, Never>) {
            lock.lock()
            let current = valid && DispatchTime.now().uptimeNanoseconds < deadline
            if current { self.task = task }
            lock.unlock()
            if !current { task.cancel() }
        }
        func invalidate() {
            lock.lock(); valid = false; let task = task; self.task = nil; lock.unlock()
            task?.cancel()
        }
    }
    private var viewerCount: Int { clients.values.filter { $0.role.isViewer }.count }
    let sentryAdmission = SentryAdmission()
    private var videoAdmission = VideoEpochAdmission.stopped
    private let screenDemandGeneration = UUID()
    private var screenDemandRevision: UInt64 = 0
    private var legacyScreenDemandIdentity: RemoteScreenDemandObservation.Source?
    var screenDemandTrust: TrustBox?
    var onScreenDemand: ((RemoteScreenDemandObservation) -> Void)?

    func screenDemandTrustChanged() {
        queue.async { [self] in publishScreenDemand() }
    }

    func screenDemandSelection(pending: Bool, for connection: NWConnection) {
        queue.async { [self] in
            guard let client = clients[ObjectIdentifier(connection)], client.connection === connection,
                  client.videoLane == .peer else { return }
            client.screenDemandPending = pending
            publishScreenDemand()
        }
    }

    private func publishScreenDemand(renewing: Client? = nil) {
        guard let onScreenDemand, screenDemandRevision < UInt64.max else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let trust = screenDemandTrust?.snapshot
        var complete = true
        var consumers: [RemoteScreenDemandObservation.Consumer] = []
        for client in clients.values where client.role.isViewer && client.connection.state == .ready {
            guard client.route.encrypted, let fingerprint = client.route.fingerprint,
                  trust?.isPaired(fingerprint) == true else { continue }
            guard !client.screenDemandPending else { complete = false; continue }
            let admission = currentVideoAdmission(for: client)
            if case .preparing = admission { complete = false; continue }
            guard let epoch = admission.current else { continue }
            let identity = client.videoLane == .peer ? client.screenDemandIdentity : legacyScreenDemandIdentity
            let publication = client.videoLane == .peer ? client.peerVideo.publication : client.catalogAdmission
            guard let identity, let publication, client.catalogSent,
                  let catalog = client.latestCatalog,
                  let list = Wire.decode(WindowList.self, from: catalog.payload),
                  list.videoEpoch == epoch, list.active == epoch.source,
                  list.inputGeneration == epoch.generation else { complete = false; continue }
            let sourceMatches: Bool
            switch (epoch.source, identity) {
            case (.window(let id), .window(let value)): sourceMatches = id == value.windowID
            case (.desktop, .display): sourceMatches = true
            default: sourceMatches = false
            }
            guard sourceMatches, RemoteScreenDemandIdentity.isCurrent(identity) else { complete = false; continue }
            var current = false
            publication.publish { current = true }
            guard current else { complete = false; continue }
            if client === renewing { client.screenDemandExpiresAt = now + 5 }
            guard client.screenDemandExpiresAt > now else { complete = false; continue }
            consumers.append(.init(incarnation: client.screenDemandIncarnation,
                epoch: .init(id: epoch.id, generation: epoch.generation), source: identity,
                expiresAt: client.screenDemandExpiresAt))
        }
        screenDemandRevision += 1
        onScreenDemand(.init(hostGeneration: screenDemandGeneration, revision: screenDemandRevision,
            complete: complete, consumers: consumers, observedAt: now))
    }
    /// A client was admitted (home door at `.ready`, remote door once paired and checked), with
    /// its route (which door, from where) and, for a home client, its link (ClientLink.route; nil
    /// when its connection does not say, and always for a remote session). Called on the network
    /// queue.
    var onClientConnected: ((NWConnection, ClientRoute, ClientLink.Route?) -> Void)?
    var onControlClientConnected: ((NWConnection, ClientRoute) -> Void)?
    var onControlClientDisconnected: ((NWConnection) -> Void)?
    var onForwardingControl: ((ForwardingExchange, NWConnection, ClientRoute, AudioForwardingCatalog.Role) -> Void)?
    var onProviderControl: ((ProviderExchange, NWConnection, ClientRoute) -> Void)?
    var onConfiguredCraftControl: ((ConfiguredCraftExchange, NWConnection, ClientRoute) -> Void)?
    /// The Mac no longer serves this client (`closeSessions`), in the same queue turn as its receive
    /// loop stops handing on its input, before any message of it read later: the coordinator then
    /// drops whatever of it still waits (RevokedInput). Called on the network queue.
    var onClientRevoked: ((NWConnection) -> Void)?
    /// A connected home client's link changed with its connection's path. Only reported, never
    /// acted on: the menu card shows it. Called on the network queue.
    var onClientRouteChanged: ((NWConnection, ClientLink.Route?) -> Void)?
    /// A message from a client (selectSource, launchApp), with the lock's reading as it arrived (the
    /// gate's, LockPolicy.restrictive). Called on the network queue.
    var onMessage: ((StreamMessage, NWConnection, LockPolicy.Reading) -> Void)?
    /// Kinds 34 and 49 from a client (FileHub, docs/files-plan.md §7.2), with the lock's reading as they
    /// arrived, never through `onMessage`; the last argument is called once the message is dealt with (on
    /// any queue). Nil (the harnesses): they go to `onMessage`, which ignores them. Called on the network queue.
    var onFileMessage: ((StreamMessage, NWConnection, LockPolicy.Reading, @escaping () -> Void) -> Void)?
    /// A part of the Mac's own file that `sendFilePart` held was handed to the device's connection: FileHub reads
    /// the next. Never while one waits, so at most one part of a file is ever in Sill's own queue for a device.
    /// Called on the network queue.
    var onFileRoom: ((NWConnection) -> Void)?
    /// A locked Mac (LockPolicy, docs/locked-mac-plan.md): SessionLock's gate, set before `start()`. From
    /// the moment it reads locked, the server sends no picture of the Mac but its placeholder, no thumbnail,
    /// icon, app list, sound, clipboard, pointer or cursor shape (`LockPolicy.withheld`), whatever the main
    /// actor is doing; and the Mac's pointer is not even read. The default never locks (the harnesses).
    var lockGate = LockGate()
    /// An icon or the installed apps the gate withheld: a send that left the coordinator just before the
    /// Mac read locked. The connection it was for, nil for a broadcast's (every device): the unlock sends
    /// that device every icon and the apps again. Called on the network queue.
    var onCatalogWithheld: ((ObjectIdentifier?) -> Void)?
    var onMicrophoneMessage: ((StreamMessage, NWConnection) -> Void)?
    private let microphoneReplies = MicrophoneReplyMailbox()
    /// A client fell behind and lost a delta frame; the encoder should produce a keyframe now
    /// rather than in up to 4 s. Called on the network queue.
    var onKeyframeNeeded: (() -> Void)?
    var onPeerKeyframeNeeded: ((NWConnection) -> Void)?
    /// Number of connected clients changed. Called on the network queue. Zero means the host can idle.
    var onClientCountChanged: ((Int) -> Void)?
    /// One connection ended (before `onClientCountChanged`), for per-client state such as its rate, with how it ended
    /// (run 9 of PR #400: who closed it, when it was last heard, how long its sends were stuck: DarkenPolicy.dropped).
    var onClientDisconnected: ((NWConnection, DarkenPolicy.Departure) -> Void)?
    /// The listener failed. Called on the network queue after "Listener failed: …" is printed.
    /// Unset, the process exits(1) as it always has (the CLI); the menu bar app sets it and keeps
    /// running with the failure in its menu. Set it only before `start()`.
    var onListenerFailed: ((NWError) -> Void)?
    /// Every listener state change (ready, waiting, failed…). Called on the network queue.
    var onListenerState: ((NWListener.State) -> Void)?
    /// The name Bonjour actually registered, which differs from the Mac's name after a clash
    /// ("… (2)"); nil when that registration went away. Called on the network queue.
    var onServiceRegistered: ((String?) -> Void)?
    /// Every ClientStats report, about once a second per device (the log prints every other one).
    /// Called on the network queue.
    var onClientStats: ((NWConnection, ClientStats) -> Void)?
    /// A device's hello (kind 23), the first of its connection, once it is registered. Called on the
    /// network queue.
    var onClientHello: ((NWConnection, Hello) -> Void)?
    /// A device's link changed (LinkJudge, docs/remote-bundle-plan.md §6): behind, stalled, fine again,
    /// fine because the stream restarted at another quality (`reset`), or the same state once its
    /// carried rate is first measured. Called on the network queue, from the once-a-second sweep and
    /// `resetLinks`.
    var onClientLinkChanged: ((NWConnection, LinkJudge.Verdict) -> Void)?
    /// The encoder's running frame rate and bitrate changed (RateGovernor.plan, H8), with the line for
    /// the log. Called on the network queue, from the sweep and `setStreamRate`.
    var onEncoderPlan: ((RateGovernor.Plan, String) -> Void)?
    /// The Mac's pointer (PointerWatch): who moves it, sampled at each tick and, while it moves over
    /// the source and a device is sent it, at the stream's frame rate; every device that is not
    /// moving it is sent where it is (kind 26). Set before `start()`.
    var pointerWatch: PointerWatch?
    /// How many registered devices play the Mac's sound (their hello lists a codec this host makes),
    /// whenever that changes: a hello, a device leaving. Called on the network queue.
    var onAudioListenersChanged: ((Int) -> Void)?
    var onAudioPeersChanged: ((Set<ObjectIdentifier>) -> Void)?
    private var audioListeners = Set<ObjectIdentifier>()
    private var audioRoute: UUID?
    private var audioRecipients: [ObjectIdentifier: UUID] = [:]
    /// The current epoch's format message, for a device whose first packet of the epoch is next. On
    /// `queue`.
    private var audioFormat: (epoch: Int, data: Data)?

    /// The oldest device version served (DeviceGate): the shipped "0" admits every device and
    /// nothing waits for a hello. TEST ONLY: SILL_TEST_MIN_DEVICE_VERSION on a host that does not
    /// advertise.
    let deviceFloor: SillVersion
    /// The Mac's name, for the update goodbye's message. Set by the coordinator before `start()`.
    var macName = "Mac"
    /// TEST ONLY: SILL_TEST_GOODBYE's payload, sent by a refusal instead of the update goodbye.
    private let testGoodbye: Data?

    // MARK: Link keepalive
    //
    // Measured 2026-09-22: with nothing streaming, the iPad's ping round trip climbs 5 → 100 → 200 →
    // 300 ms in a sawtooth every few seconds while a simulator on the same Mac stays at 0 ms. That is
    // the device's Wi-Fi radio dozing whenever the downlink goes quiet; every next packet waits for a
    // wake window. During a steady video stream it never happens. A trackpad stroke over a static
    // window starts from a quiet link, so its first frames arrive 100–300 ms late and then bunch up:
    // the stutter. While a session is live we keep the downlink lightly busy with an empty 14-byte
    // tick every 30 ms (~0.5 KB/s). "Live" = the coordinator says a source is streaming, or a client
    // sent input in the last 3 s. Idle sessions tick nothing and let the radio sleep.
    //
    // The tick also samples the Mac's pointer (PointerWatch) and sends where it is (kind 26) to every
    // device that is not moving it, when that changed; a kind 26 stands in for that device's tick.
    // While the pointer moves over the source and a device is sent it, the frame-rate sampler
    // samples it at the stream's rate instead (docs/pointer-visibility-plan.md Q4, decided
    // 2026-09-26), so the device draws it as smoothly as the picture, and the tick only keeps the
    // link awake; at 33 fps and below the tick samples as often, and no sampler runs
    // (PointerWatch.samplerInterval). Without a geometry (nothing streams, or a synthetic host
    // without its scripted pointer) nothing is read.
    private var tickTimer: DispatchSourceTimer?
    private var lastInputAt: TimeInterval = 0
    private var streaming = false
    private static let tickInterval = 0.030
    private static let inputRecency = 3.0

    /// The coordinator flips this with the active source. Thread-safe.
    func setStreaming(_ on: Bool) {
        queue.async { [self] in streaming = on; updateTicking(); publishScreenDemand() }
    }

    private func hasStreamingClients() -> Bool {
        clients.values.contains { $0.role.isViewer && ($0.videoLane == .peer ? $0.peerVideo.streaming : ($0.videoLane == .legacy && streaming)) }
    }

    /// On the network queue.
    private func updateTicking() {
        let wanted = viewerCount > 0 && (hasStreamingClients() || Date().timeIntervalSince1970 - lastInputAt < Self.inputRecency)
        if wanted, tickTimer == nil {
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now(), repeating: Self.tickInterval, leeway: .milliseconds(5))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            tickTimer = t
        } else if !wanted, let t = tickTimer {
            t.cancel(); tickTimer = nil
            setPointerSampler(interval: nil)
        }
    }

    /// On the network queue. Re-evaluates the recency rule so the timer stops itself after a quiet spell.
    private func tick() {
        let live = hasStreamingClients() || Date().timeIntervalSince1970 - lastInputAt < Self.inputRecency
        guard live, viewerCount > 0 else { updateTicking(); return }
        let now = Date().timeIntervalSince1970
        // The Mac's pointer, unless the frame-rate sampler has it while it moves.
        let reported = pointerSampler == nil ? samplePointer(now: now) : []
        let data = StreamMessage(kind: .tick, timestamp: now, isKeyframe: false, payload: Data()).serialized()
        for (id, client) in clients where client.role.isViewer && client.connection.state == .ready && !client.evicted {
            guard admissionIsCurrent(client) else { continue }
            // A kind 26 just sent keeps its link awake this turn.
            if reported.contains(id) { continue }
            // Over TLS every record costs CPU (the remote plan's H20): skip a tick right after
            // anything else went out. The link is busy anyway, so the device's radio stays awake
            // exactly as before. The plain door keeps every tick.
            if client.encrypted, now - client.lastSentAt < Self.tickInterval { continue }
            // The USB cable has no radio to keep awake.
            if client.encrypted, client.onCable { continue }
            client.connection.send(content: data, completion: .contentProcessed { _ in })   // not counted as inflight
        }
        Stats.shared.bump("net.tick")
    }

    // MARK: The Mac's pointer (kind 26)

    /// The frame-rate sampler: while the pointer moves over the source and a device is sent it, the
    /// pointer is sampled every frame interval of the stream instead of at the tick, when that is
    /// more often (PointerWatch.samplerInterval). On `queue`.
    private var pointerSampler: DispatchSourceTimer?
    private var pointerSamplerInterval = 0.0

    /// On `queue`: one sample of the Mac's pointer, and to every ready device that is not moving it a
    /// kind 26 when its report differs from the last one it was sent: at most one a sample, only on
    /// a change, sent as the tick is (not counted in `inflight`, so it can never make a slow link
    /// drop frames). A device that moves it is sent nothing and its last report is forgotten, so
    /// the next one goes out once it stops. Starts the frame-rate sampler while the pointer moves
    /// over the source and a device is sent it, faster than the tick, and stops it otherwise
    /// (PointerWatch.samplerInterval). Returns the devices sent one.
    func setPeerPointerRect(_ rect: CGRect?, for connection: NWConnection) {
        queue.async { [self] in
            guard let client = clients[ObjectIdentifier(connection)], client.connection === connection,
                  client.videoLane == .peer else { return }
            client.peerPointerRect = rect
        }
    }

    @discardableResult
    private func samplePointer(now: TimeInterval) -> Set<ObjectIdentifier> {
        // A locked Mac's pointer is never read, nor sent (LockPolicy): off console it is the console's.
        if lockGate.locked {
            for client in clients.values { client.lastPointer = nil }
            setPointerSampler(interval: nil)
            return []
        }
        guard let watch = pointerWatch else { setPointerSampler(interval: nil); return [] }
        let legacy = clients.compactMap { id, client in
            client.videoLane == .legacy && client.connection.state == .ready ? id : nil
        }
        let legacyReading = legacy.isEmpty ? nil : watch.sample(devices: legacy)
        var sent = Set<ObjectIdentifier>()
        var needsSampler = false
        for (id, client) in clients where client.role.isViewer && client.connection.state == .ready {
            func publish(_ reading: PointerWatch.Reading?) {
                guard let reading else {
                    if client.videoLane == .peer, client.lastPointer != nil {
                        sendReport(MacPointer(inside: false, seen: client.inputsRead))
                    }
                    return
                }
                guard let report = reading.report(for: id, seen: client.inputsRead) else {
                    client.lastPointer = nil
                    return
                }
                if PointerWatch.samplerInterval(moving: reading.moving, inside: reading.inside, watched: true,
                    frameInterval: watch.frameInterval, tickInterval: Self.tickInterval) != nil { needsSampler = true }
                sendReport(report)
            }
            func sendReport(_ report: MacPointer) {
                guard admissionIsCurrent(client) else { return }
                guard report != client.lastPointer else { return }
                client.lastPointer = report
                let data = StreamMessage(kind: .macPointer, timestamp: now, isKeyframe: false, payload: Wire.encode(report)).serialized()
                client.connection.send(content: data, completion: .contentProcessed { _ in })
                client.lastSentAt = now
                Stats.shared.bump("ptr.sent")
                sent.insert(id)
            }
            switch client.videoLane {
            case .unassigned: break
            case .legacy: publish(legacyReading)
            case .peer:
                guard client.peerVideo.admission.current != nil, let rect = client.peerPointerRect,
                      let admission = client.peerVideo.publication else { publish(nil); continue }
                admission.publish { publish(watch.sample(devices: [id], in: rect)) }
            }
        }
        setPointerSampler(interval: needsSampler ? watch.frameInterval : nil)
        return sent
    }

    /// On `queue`: runs the frame-rate sampler every `interval` seconds, or stops it (nil). A new
    /// interval (the stream restarted at another rate) restarts it.
    private func setPointerSampler(interval: Double?) {
        guard let interval else {
            pointerSampler?.cancel()
            pointerSampler = nil
            return
        }
        if pointerSampler != nil, pointerSamplerInterval == interval { return }
        pointerSampler?.cancel()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in
            guard let self, self.tickTimer != nil, !self.clients.isEmpty else { self?.setPointerSampler(interval: nil); return }
            self.samplePointer(now: Date().timeIntervalSince1970)
        }
        t.resume()
        pointerSampler = t
        pointerSamplerInterval = interval
    }

    // MARK: The listener, and Direct Wireless (peer-to-peer Wi-Fi)
    //
    // includePeerToPeer on the listener makes its Bonjour registration include AWDL, which is what
    // turns the Mac's AWDL on: the kernel counts that registration as an AWDL service ("Enabling AWDL
    // due to Mdns"); a peer-to-peer listener without a service counts as none. Off by default (Direct
    // Wireless Connection, HostConfig): AWDL takes the Mac's one radio off its Wi-Fi channel up to
    // ~97 ms every 524 ms, and on a shared network it carries none of Sill's data.
    //
    // NWListener fixes its parameters at creation, so a change replaces the listener. Measured
    // 2026-09-24: connections the old listener accepted are independent of it and keep streaming;
    // `.cancelled` follows `cancel()` within 2 ms, and a new listener binds the same port right after
    // it even while accepted connections hold the port (binding before it fails with EADDRINUSE);
    // re-registering the same name within milliseconds of dropping an AWDL registration orphaned the
    // awdl0 record for minutes (5 of 5), while 0.25 s and more removed it cleanly (6 of 6). So:
    // cancel, wait for `.cancelled`, bind the same port at once without a service (a device
    // connecting in those milliseconds is refused and retries), and advertise `advertiseDelay` later.
    // The only connections a change ends: once a replacement with it off is advertised, those of
    // the devices still on peer-to-peer Wi-Fi (`disconnectPeerToPeerClients`).
    //
    // From `start()` on, the listener's whole life is the network queue's: its creation, start,
    // handlers and replacement, and `readyPort`, which the main actor reads through `portLock`.

    /// How the home door speaks (docs/home-pairing-plan.md §4.5).
    enum HomeDoorMode {
        /// Plain TCP, byte for byte as before: the CLI without --pairing.
        case plain
        /// TLS 1.3, both keys pinned, admission by `Door(.home)`: Sill.app, SillHost --pairing.
        case tls(HomeTLS)
        /// No listener at all (the identity could not be loaded: fail closed); why, for the log.
        case closed(String)
    }
    /// What a TLS home door needs: the Mac's identity and the trust list's snapshot, both the
    /// remote door's (one identity, one trust list).
    struct HomeTLS {
        let identity: HostIdentity
        let trust: TrustBox
    }
    let homeMode: HomeDoorMode
    /// The TLS home door's admission; nil for a plain or closed one. RemoteAccess wires its outputs.
    let homeDoor: Door?
    /// The home door speaks TLS: its TXT record carries `p`, and kind 21 comes only from an
    /// unpaired session.
    var homeTLS: Bool { homeDoor != nil }

    private var listener: NWListener                 // replaced whole, never reconfigured
    /// The Mac's name and `_sill._tcp`, a test registration (SILL_TEST_SERVICE_TYPE), or nil (the
    /// synthetic hosts, which devices must never find).
    private let serviceNameAndType: (name: String, type: String)?
    /// The TXT record for each registration (a host with an identity: a fresh recognition tag each
    /// time, RecognitionTag); nil registers none, as before. Set before `start()`; called on the
    /// network queue.
    var txtRecord: (() -> NWTXTRecord?)?
    /// The service to attach: built anew at init, in `start()` and after a Direct Wireless
    /// replacement, so every registration carries a fresh tag. On `queue` (or before `start()`).
    private func makeService() -> NWListener.Service? {
        guard let s = serviceNameAndType else { return nil }
        if let txt = txtRecord?() { return NWListener.Service(name: s.name, type: s.type, domain: nil, txtRecord: txt) }
        return NWListener.Service(name: s.name, type: s.type)
    }
    /// A test registration is announced once in the log and never reaches `onServiceRegistered`.
    private let serviceIsTest: Bool
    /// A test host (DoorPolicy.isTestHost: it does not advertise and is not Sill.app's own
    /// executable): the only kind the TEST ONLY hooks touch.
    private let testHost: Bool
    private var peerToPeer = false                   // what `listener` was built with
    private var wantedPeerToPeer = false             // the newest request
    /// A replacement under way, numbered so a late callback or timer of an earlier one is a no-op:
    /// the old listener cancelling, then the new one bound and waiting to be advertised.
    private enum Swap: Equatable { case idle, cancelling(Int), settling(Int) }
    private var swap = Swap.idle
    private var swapCount = 0
    private var replacementPort: NWEndpoint.Port?    // the port the current replacement tried; nil = any port
    private var started = false
    private var homeRecovery = HomeListenerRecovery()
    private var homeRetryItem: DispatchWorkItem?
    private var homePathMonitor: NWPathMonitor?
    private var homePathSatisfied: Bool?
    private var homeBoundPort: NWEndpoint.Port?
    private var recoverySwap = false
    private let portLock = NSLock()                  // `port` is read on the main actor
    private var readyPort: UInt16?
    /// 6× the shortest clean pause measured, and past the ~1 s the old record's removal takes to show.
    private static let advertiseDelay: TimeInterval = 1.5
    /// `.cancelled` came within 2 ms in every measurement; without it the replacement takes any port.
    private static let cancelTimeout: TimeInterval = 1.0

    /// `advertise: false` keeps the host off Bonjour (the synthetic test mode), unless a test asks
    /// for its test registration (SILL_TEST_SERVICE_TYPE, above). `home`: how the home door speaks.
    /// `testHooks`: false for Sill.app's own executable, which honours no TEST ONLY hook that bears
    /// on who gets in (docs/home-pairing-plan.md §4.3).
    init(serviceType: String = "_sill._tcp", advertise: Bool = true, home: HomeDoorMode = .plain, testHooks: Bool = true) throws {
        let queue = DispatchQueue(label: "sill.net", qos: .userInteractive)
        self.queue = queue
        let test = DoorPolicy.isTestHost(advertises: advertise, bundled: !testHooks)
        // The synthetic test host does not advertise: a device would otherwise find it, connect,
        // and show the test pattern (Noah saw "a white moving wall", 2026-09-23). Test clients
        // connect to it by port.
        if advertise {
            let macName = Host.current().localizedName ?? "Mac"
            let visibleName = Bundle.main.bundleIdentifier == "com.ambrion.sillcanvas.mac"
                ? "\(macName) · CCR Sill" : macName
            serviceNameAndType = (visibleName, serviceType)
            serviceIsTest = false
        } else if test, let type = Self.testServiceType {
            serviceNameAndType = ("Sill test \(getpid())", type)
            serviceIsTest = true
        } else {
            serviceNameAndType = nil
            serviceIsTest = false
        }
        testHost = test
        (deviceFloor, testGoodbye) = Self.gateSettings(testHost: test)
        homeMode = home
        var door: Door?
        if case .tls(let t) = home { door = Door(.home, queue: queue, identity: t.identity, trust: t.trust, testHost: test) }
        homeDoor = door
        // TEST ONLY: SILL_TEST_LOOPBACK, on a test host alone (anywhere else TestHooks says it is ignored).
        if test, Self.testLoopback { print("Test listener: loopback only (SILL_TEST_LOOPBACK); reach this host at 127.0.0.1.") }
        listener = try Self.makeListener(peerToPeer: false, port: nil, tls: door?.tlsOptions(), loopback: test && Self.testLoopback)
        listener.service = makeService()
        queue.setSpecific(key: connectionQueueKey, value: true)
        wire(listener)
        door?.server = self
    }

    /// TEST ONLY: SILL_TEST_SERVICE_TYPE (see the type's doc comment). Read once. Only a
    /// `_name._tcp` other than Sill's own is taken, so a device can never find a test host; anything
    /// else is ignored with one line.
    private static let testServiceType: String? = {
        guard let type = ProcessInfo.processInfo.environment["SILL_TEST_SERVICE_TYPE"], !type.isEmpty else { return nil }
        let name = type.hasPrefix("_") && type.hasSuffix("._tcp") ? type.dropFirst().dropLast(5) : ""
        let valid = (1...15).contains(name.count) && type != "_sill._tcp"
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        if !valid { print("SILL_TEST_SERVICE_TYPE=\(type) ignored: a test type is _name._tcp, and never _sill._tcp.") }
        return valid ? type : nil
    }()

    /// The device floor, and a test goodbye: DeviceGate's constant, except on a test host where
    /// SILL_TEST_MIN_DEVICE_VERSION replaces it and SILL_TEST_GOODBYE (a JSON Goodbye, sent as
    /// written) replaces the refusal's payload. A value that does not parse is ignored with one line.
    /// Neither is read on any other host (one that advertises, or Sill.app's own executable), which
    /// says so once (TestHooks).
    private static func gateSettings(testHost: Bool) -> (SillVersion, Data?) {
        guard testHost else { return (DeviceGate.floor, nil) }
        let env = ProcessInfo.processInfo.environment
        var floor = DeviceGate.floor
        if let raw = env["SILL_TEST_MIN_DEVICE_VERSION"], !raw.isEmpty {
            if let v = SillVersion(raw) { floor = v } else { print("SILL_TEST_MIN_DEVICE_VERSION=\(raw) ignored: not a version.") }
        }
        var goodbye: Data?
        if let raw = env["SILL_TEST_GOODBYE"], !raw.isEmpty {
            if Wire.decode(Goodbye.self, from: Data(raw.utf8)) != nil { goodbye = Data(raw.utf8) } else { print("SILL_TEST_GOODBYE ignored: not a Goodbye.") }
        }
        return (floor, goodbye)
    }

    /// TEST ONLY: SILL_TEST_LOOPBACK (see the type's doc comment). Read once; "1", anything else
    /// ignored with one line. Honoured only by a test host (`loopbackOnly`).
    static let testLoopback: Bool = {
        guard let value = ProcessInfo.processInfo.environment["SILL_TEST_LOOPBACK"], !value.isEmpty else { return false }
        guard value == "1" else {
            print("SILL_TEST_LOOPBACK=\(value) ignored: 1 turns it on.")
            return false
        }
        return true
    }()

    /// Both doors listen on 127.0.0.1 alone: a test host with SILL_TEST_LOOPBACK=1.
    var loopbackOnly: Bool { testHost && Self.testLoopback }

    /// TEST ONLY: SILL_TEST_SWAP_FAIL (see the type's doc comment). Read once; "port" or "all".
    private static let testSwapFail: String? = ProcessInfo.processInfo.environment["SILL_TEST_SWAP_FAIL"]

    /// TEST ONLY: SILL_TEST_PEER_TO_PEER_INTERFACE (see the type's doc comment). Read once, and only
    /// by a host that does not advertise; an interface name (a letter, then letters or digits),
    /// anything else ignored with one line.
    private static let testPeerToPeerInterface: String? = {
        guard let name = ProcessInfo.processInfo.environment["SILL_TEST_PEER_TO_PEER_INTERFACE"], !name.isEmpty else { return nil }
        let valid = name.count <= 15 && name.first!.isLetter && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        if !valid { print("SILL_TEST_PEER_TO_PEER_INTERFACE=\(name) ignored: an interface name such as en0.") }
        return valid ? name : nil
    }()

    /// TEST ONLY: SILL_TEST_ORIGIN (see the type's doc comment). Read once, and only by a host that
    /// does not advertise; "vpn" or "internet", anything else ignored with one line.
    static let testOrigin: OriginPolicy.Origin? = {
        guard let value = ProcessInfo.processInfo.environment["SILL_TEST_ORIGIN"], !value.isEmpty else { return nil }
        guard value == "vpn" || value == "internet" else {
            print("SILL_TEST_ORIGIN=\(value) ignored: vpn or internet.")
            return nil
        }
        return OriginPolicy.Origin(rawValue: value)
    }()

    /// TEST ONLY: SILL_TEST_REMOTE_ORIGIN (see the type's doc comment), SILL_TEST_ORIGIN's twin for
    /// the remote door alone, which also takes "lan": a loopback client there is then this network, at
    /// home, rather than a relay on this Mac. Read once, and only by a host that does not advertise.
    static let testRemoteOrigin: OriginPolicy.Origin? = {
        guard let value = ProcessInfo.processInfo.environment["SILL_TEST_REMOTE_ORIGIN"], !value.isEmpty else { return nil }
        guard value == "vpn" || value == "internet" || value == "lan" else {
            print("SILL_TEST_REMOTE_ORIGIN=\(value) ignored: vpn, internet or lan.")
            return nil
        }
        return OriginPolicy.Origin(rawValue: value)
    }()

    /// Where `c` comes from: its endpoint's address (and the interface a link-local one is scoped
    /// to), the local address it arrived at (`currentPath.localEndpoint`, which names the
    /// interface through `InterfaceSnapshot`; `availableInterfaces` listed en0 and lo0 for one
    /// loopback connection, so it is not used), classified by OriginPolicy; at the remote door
    /// (`remoteDoor`) a source that is this Mac itself is a relay on it (`atRemoteDoor`). On a test
    /// host, SILL_TEST_ORIGIN turns a loopback source into that origin (and SILL_TEST_REMOTE_ORIGIN,
    /// at the remote door), in place of the relay. On `queue`, at `.preparing` or later (the path
    /// exists from then on).
    func origin(of c: NWConnection) -> OriginPolicy.Origin { arrival(of: c).origin }

    /// `origin(of:)` with the interface it arrived on (the scope, else the owner of the local
    /// address), which names a VPN route ("through Tailscale").
    func arrival(of c: NWConnection, remoteDoor: Bool = false) -> (origin: OriginPolicy.Origin, interface: String?) {
        guard case .hostPort(let host, _) = c.endpoint else { return (.internet, nil) }
        let (remote, scope) = Self.addressText(host)
        return arrival(remote: remote, scope: scope ?? OriginPolicy.scope(ofEndpoint: "\(c.endpoint)"), local: Self.pathLocal(c),
                       remoteDoor: remoteDoor)
    }

    /// The same before `c` starts: the remote door's check, because a started TLS connection
    /// answers a ClientHello that is already waiting with the whole server flight, the Mac's
    /// certificate included, before any state callback runs (review, 2026-09-24: refused hellos
    /// got about 660 bytes back while the check waited for `.preparing`). An accepted connection
    /// has its path already in `newConnectionHandler` (measured on loopback the same day); should
    /// one not, the local address is the one the kernel's route back to the peer sends from. Nil
    /// when neither is known: `.preparing` judges it then, as before.
    func arrivalBeforeStart(of c: NWConnection, remoteDoor: Bool = false) -> (origin: OriginPolicy.Origin, interface: String?)? {
        guard case .hostPort(let host, _) = c.endpoint else { return (.internet, nil) }
        let (remote, endpointScope) = Self.addressText(host)
        let scope = endpointScope ?? OriginPolicy.scope(ofEndpoint: "\(c.endpoint)")
        var local = Self.pathLocal(c)
        if local == nil, scope == nil, let source = IPBytes.parse(remote), !IPBytes.isLoopback(source) {
            guard let routed = InterfaceSnapshot.routeSource(to: source) else { return nil }
            local = IPBytes.text(routed)
        }
        return arrival(remote: remote, scope: scope, local: local, remoteDoor: remoteDoor)
    }

    /// The local address of `c`'s path, where it arrived; nil while it has no path.
    private static func pathLocal(_ c: NWConnection) -> String? {
        guard case .hostPort(let host, _)? = c.currentPath?.localEndpoint else { return nil }
        return addressText(host).text
    }

    private func arrival(remote: String, scope: String?, local: String?, remoteDoor: Bool) -> (origin: OriginPolicy.Origin, interface: String?) {
        let interfaces = InterfaceSnapshot.shared.interfaces()
        var o = OriginPolicy.classify(remote: remote, localAddress: local, scope: scope, interfaces: interfaces)
        if testHost, o == .loopback, let t = (remoteDoor ? Self.testRemoteOrigin : nil) ?? Self.testOrigin {
            o = t
        } else if remoteDoor {
            o = OriginPolicy.atRemoteDoor(o, remote: remote, interfaces: interfaces)
        }
        return (o, OriginPolicy.arrivalInterface(localAddress: local, scope: scope, interfaces: interfaces))
    }

    /// A test host (it does not advertise): the only kind that honours TEST ONLY variables.
    var isTestHost: Bool { testHost }

    /// An endpoint host as an address string without its zone, and the interface a scoped
    /// (link-local) IPv6 address names.
    static func addressText(_ host: NWEndpoint.Host) -> (text: String, scope: String?) {
        switch host {
        case .ipv4(let a): return (IPBytes.text([UInt8](a.rawValue)), a.interface?.name)
        case .ipv6(let a): return (IPBytes.text([UInt8](a.rawValue)), a.interface?.name)
        case .name(let n, let i): return (n, i?.name)
        @unknown default: return ("\(host)", nil)
        }
    }

    /// Home door refusals, reported at most once a minute.
    private lazy var homeRefusals = RefusalSummary(queue: queue, categories: ["vpn", "internet"]) { c in
        let n = c["vpn", default: 0] + c["internet", default: 0]
        return "Home listener refused \(n) connection\(n == 1 ? "" : "s") in the last minute (\(c["vpn", default: 0]) through a VPN, "
            + "\(c["internet", default: 0]) from the internet): only this Mac's own networks reach it."
    }

    /// A listener with Sill's TCP options and service class, peer-to-peer or not, on `port` when
    /// given (a replacement keeps the port that test clients and resolved devices know), speaking
    /// TLS when `tls` is given (a TLS home door: the Door's options with its verify block), plain
    /// TCP otherwise, exactly as before; on 127.0.0.1 alone with `loopback` (a test host's
    /// SILL_TEST_LOOPBACK).
    private static func makeListener(peerToPeer: Bool, port: NWEndpoint.Port?, tls: NWProtocolTLS.Options?,
                                     loopback: Bool) throws -> NWListener {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        // A client that vanishes without closing (app killed, Wi-Fi gone) would otherwise stay
        // "ready" until TCP gives up minutes later, eating a keyframe per drop. Probe it instead.
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        let params: NWParameters
        if let tls {
            // The remote door's TLS over the home door's own TCP (no connectionDropTime: home
            // clients keep their 4 s drain rule), the same service class and peer-to-peer flag.
            params = RemoteTLS.parameters(tls: tls, tcp: tcp, peerToPeer: peerToPeer)
        } else {
            params = NWParameters(tls: nil, tcp: tcp)
            params.serviceClass = .interactiveVideo   // WMM video class on Wi-Fi: shorter queues, higher priority
            params.includePeerToPeer = peerToPeer     // Direct Wireless Connection only (see the MARK above)
        }
        if loopback { Self.bindToLoopback(params, port: port); return try NWListener(using: params) }
        if let port { return try NWListener(using: params, on: port) }
        return try NWListener(using: params)
    }

    /// The same, in this door's mode: a replacement speaks as the listener it replaces, on 127.0.0.1
    /// alone when that one was (SILL_TEST_LOOPBACK).
    private func makeListener(peerToPeer: Bool, port: NWEndpoint.Port?) throws -> NWListener {
        try Self.makeListener(peerToPeer: peerToPeer, port: port, tls: homeDoor?.tlsOptions(), loopback: loopbackOnly)
    }

    /// TEST ONLY (SILL_TEST_LOOPBACK): `params` accept only on the loopback interface, bound to
    /// 127.0.0.1 on `port` (any when nil). Both doors' listeners.
    static func bindToLoopback(_ params: NWParameters, port: NWEndpoint.Port?) {
        params.requiredInterfaceType = .loopback
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port ?? .any)
    }

    /// The listener's handlers. Each first checks that `l` is still the listener, so the callbacks
    /// of one that has been replaced change nothing.
    private func wire(_ l: NWListener) {
        let generation = swapCount
        l.stateUpdateHandler = { [weak self, weak l] state in
            guard let self, let l, self.started, self.homeRecovery.acceptsEvents,
                  generation == self.swapCount, l === self.listener else { return }
            switch state {
            case .ready:
                homeBoundPort = l.port ?? homeBoundPort
                homeRecovery.ready()
                portLock.lock(); readyPort = l.port?.rawValue; portLock.unlock()
            case .failed(let e):
                if case .settling(let n) = swap {
                    // A replacement failed after binding: its own fallback (another port, else the
                    // rule below), reported from there.
                    l.cancel()
                    replacementFailed(e, swap: n)
                    return
                }
                homeListenerFailed(e)
                return
            default:
                break
            }
            onListenerState?(state)
        }
        l.serviceRegistrationUpdateHandler = { [weak self, weak l] change in
            guard let self, let l, self.started, self.homeRecovery.acceptsEvents,
                  generation == self.swapCount, l === self.listener else { return }
            if serviceIsTest {
                // TEST ONLY: one line a test can read, from the listener's own parameters. Never
                // forwarded, so the app keeps its "Test Pattern Mode … port N" status.
                if case .add(let endpoint) = change, case .service(let name, _, _, _) = endpoint {
                    let p2p = l.parameters.includePeerToPeer ? "on" : "off"
                    print("Test service registered as \"\(name)\" (\(serviceNameAndType?.type ?? "?"), peer-to-peer \(p2p)); no device browses this type.")
                }
                return
            }
            if case .add(let endpoint) = change, case .service(let name, _, _, _) = endpoint {
                onServiceRegistered?(name)
            } else if case .remove = change {
                onServiceRegistered?(nil)
            }
        }
        // A connection no longer depends on the listener that accepted it, so it is served
        // whichever listener it came from.
        let acceptsPeerToPeer = l.parameters.includePeerToPeer
        l.newConnectionHandler = { [weak self, weak l] c in
            guard let self, let l, self.started, self.homeRecovery.acceptsEvents,
                  generation == self.swapCount, l === self.listener else {
                c.cancel()
                return
            }
            self.accept(c, peerToPeer: acceptsPeerToPeer)
        }
    }

    private func homeListenerFailed(_ error: NWError) {
        guard started, let retry = homeRecovery.failed() else { return }
        portLock.lock(); readyPort = nil; portLock.unlock()
        listener.cancel()
        onServiceRegistered?(nil)
        print("Listener failed: \(error)")
        guard let handler = onListenerFailed else { exit(1) }   // the CLI, as always
        handler(error)
        onListenerState?(.failed(error))
        homeRetryItem?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.retryHomeListener(retry.ticket) }
        homeRetryItem = work
        queue.asyncAfter(deadline: .now() + retry.delay, execute: work)
    }

    private func retryHomeListener(_ ticket: UInt64) {
        guard started, swap == .idle, homeRecovery.retry(ticket) else { return }
        homeRetryItem?.cancel()
        homeRetryItem = nil
        beginSwap(recovering: true)
    }

    private func startHomePathMonitor() {
        let monitor = NWPathMonitor()
        homePathMonitor = monitor
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            guard let self, let monitor, self.homePathMonitor === monitor, self.started else { return }
            let before = self.homePathSatisfied
            self.homePathSatisfied = path.status == .satisfied
            if before == false, self.homePathSatisfied == true, case .waiting(let ticket) = self.homeRecovery.state {
                self.retryHomeListener(ticket)
            }
        }
        monitor.start(queue: queue)
    }

    /// Stops admission and recovery, leaving already accepted connections to their existing shutdown path.
    func stopHomeListener() {
        queue.async { [self] in stopHomeListenerOnQueue() }
    }

    private func stopHomeListenerOnQueue() {
        started = false
        homeRecovery.stop()
        homeRetryItem?.cancel()
        homeRetryItem = nil
        homePathMonitor?.cancel()
        homePathMonitor = nil
        homePathSatisfied = nil
        swap = .idle
        listener.cancel()
        portLock.lock(); readyPort = nil; portLock.unlock()
    }

    /// Direct Wireless Connection, from the coordinator. Before `start()` the listener is built with
    /// it; after, the listener is replaced (see the MARK above). Thread-safe; returns at once.
    /// Requests during a replacement coalesce, and the newest wins.
    func setPeerToPeer(_ on: Bool) {
        queue.async { [self] in
            wantedPeerToPeer = on
            if started { beginSwap() }
        }
    }

    /// On `queue`. Replaces a failed listener or applies the newest Direct Wireless setting.
    private func beginSwap(recovering: Bool = false) {
        guard started, swap == .idle, recovering || wantedPeerToPeer != peerToPeer else { return }
        homeRetryItem?.cancel()
        homeRetryItem = nil
        homeRecovery.replace()
        recoverySwap = recovering
        swapCount += 1
        let n = swapCount
        swap = .cancelling(n)
        let old = listener
        let oldPort = recovering ? homeBoundPort : old.port
        // Its registration ending is not the Mac leaving: the status keeps the name through the
        // replacement, whose own registration brings it back.
        old.serviceRegistrationUpdateHandler = nil
        old.stateUpdateHandler = { [weak self] state in
            guard let self, self.started, case .cancelled = state, swap == .cancelling(n) else { return }
            bindReplacement(on: oldPort, swap: n)
        }
        old.cancel()
        queue.asyncAfter(deadline: .now() + Self.cancelTimeout) { [weak self] in
            guard let self, self.started, swap == .cancelling(n) else { return }
            bindReplacement(on: recovering ? homeBoundPort : nil, swap: n)
        }
    }

    /// On `queue`, once the old listener is gone (or said nothing for `cancelTimeout`): binds the
    /// replacement at once, on `port` when given, with the newest wanted flag and no service. It is
    /// advertised `advertiseDelay` later (`settled`).
    private func bindReplacement(on port: NWEndpoint.Port?, swap n: Int) {
        guard started, swap == .cancelling(n) || swap == .settling(n) else { return }
        swap = .settling(n)
        replacementPort = port
        // TEST ONLY: the fallbacks without a real port conflict (SILL_TEST_SWAP_FAIL).
        if testHost, Self.testSwapFail == "all" || (Self.testSwapFail == "port" && port != nil) {
            replacementFailed(.posix(.EADDRINUSE), swap: n)
            return
        }
        let l: NWListener
        do {
            l = try makeListener(peerToPeer: wantedPeerToPeer, port: port)
        } catch {
            replacementFailed(error as? NWError ?? .posix(.EINVAL), swap: n)
            return
        }
        wire(l)
        listener = l
        peerToPeer = wantedPeerToPeer
        l.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.advertiseDelay) { [weak self, weak l] in
            guard let self, let l else { return }
            settled(l, swap: n)
        }
    }

    /// On `queue`, `advertiseDelay` after the replacement was bound: advertise it, or, when the
    /// setting moved again meanwhile, replace it once more (it was never advertised, so the last
    /// registration dropped is already that old). A retry or a newer replacement makes it a no-op.
    /// Settled off, it disconnects the devices still on peer-to-peer Wi-Fi; a burst that ends on,
    /// where it started, never gets here with off and disconnects nobody.
    private func settled(_ l: NWListener, swap n: Int) {
        guard started, swap == .settling(n), l === listener else { return }
        swap = .idle
        if wantedPeerToPeer != peerToPeer { beginSwap(); return }
        l.service = makeService()
        let at = l.port.map { " on port \($0.rawValue)" } ?? ""
        print("Direct wireless \(peerToPeer ? "on" : "off"): listening\(at) again" + (serviceNameAndType == nil ? "." : ", advertised again."))
        if !peerToPeer { disconnectPeerToPeerClients() }
    }

    /// On `queue`, once the listener runs without peer-to-peer: disconnects every client that still
    /// reaches the Mac over peer-to-peer Wi-Fi, one line each. Such a connection outlives the
    /// listener that accepted it (see the MARK above), and while one is open the kernel keeps AWDL
    /// up: on 2026-09-24 the iPad stayed connected over awdl0 after Direct Wireless was turned off,
    /// twice, with the stream as slow as before and no "Disabling AWDL" from the kernel, so the
    /// setting changed nothing anyone could see. The replacement refuses peer-to-peer, so a device
    /// that shares a network with the Mac comes back over it (the kernel then drops AWDL about half
    /// a minute later, as it did when no socket held it); one that shares none cannot, which is
    /// what off means. Clients on any other interface are untouched, and so is every remote
    /// session: the remote door never listens on peer-to-peer Wi-Fi (RemoteTLS), and who reaches it
    /// is Remote Access's to say, not Direct Wireless's. A home connection the device gate still
    /// reads (the floor above "0") is not a client yet: it is judged the same way as the gate admits
    /// it (`droppedForDirectWireless`, from the plain door's `accept` or the TLS home door's Door).
    private func disconnectPeerToPeerClients() {
        // An ask or a proof in flight over peer-to-peer Wi-Fi goes too (a TLS home door).
        homeDoor?.cancelPending { runsPeerToPeer($0) }
        for client in clients.values where !client.route.isRemote && runsPeerToPeer(client.connection) {
            disconnectOverPeerToPeer(client.connection, device: client.device)
        }
    }

    /// One line, then the close: a client's state handler then prints "Client left" and forgets
    /// it; a connection the gate held was never registered and prints nothing more. On `queue`.
    private func disconnectOverPeerToPeer(_ c: NWConnection, device: String?) {
        let endpoint = "\(c.endpoint)"
        let who = device.map { "\($0) at \(endpoint)" } ?? endpoint
        print("Direct wireless off: disconnecting \(who), which was connected over peer-to-peer Wi-Fi; it can reconnect over the network.")
        c.cancel()
    }

    /// Direct Wireless turned off while the device gate read this home connection's hello (up to
    /// 2 s): the replacement, once advertised, disconnected the clients on peer-to-peer Wi-Fi without
    /// it, so it goes now, as it would have gone then (its line, the close), and true. False when it
    /// may be admitted. `acceptedPeerToPeer`: the listener that accepted it included peer-to-peer
    /// Wi-Fi. At either kind of home door (the plain one's `accept`, a TLS one's Door). On `queue`.
    func droppedForDirectWireless(_ c: NWConnection, acceptedPeerToPeer: Bool, hello: Hello) -> Bool {
        guard acceptedPeerToPeer, swap == .idle, !peerToPeer, runsPeerToPeer(c) else { return false }
        let name = SafeText.label(hello.device ?? "")
        disconnectOverPeerToPeer(c, device: name.isEmpty ? nil : name)
        return true
    }

    /// Whether a client reaches this Mac over peer-to-peer Wi-Fi (ClientLink), with the TEST ONLY
    /// stand-in interface counted as such on a host that does not advertise. On `queue`.
    private func runsPeerToPeer(_ c: NWConnection) -> Bool {
        ClientLink.runsPeerToPeer(endpoint: "\(c.endpoint)",
                                  pathInterfaces: c.currentPath?.availableInterfaces.map(\.name) ?? [],
                                  peerToPeer: peerToPeerRule)
    }

    /// A home client's link (ClientLink.route) over `path`: the interface its address is scoped to,
    /// as the address itself types it, then the path's interfaces. The same stand-in counts as
    /// peer-to-peer, so a test client this host would disconnect is shown as Direct. On `queue`.
    private func link(_ c: NWConnection, path: NWPath?) -> ClientLink.Route? {
        var interfaces: [NWInterface] = []
        if case .hostPort(let host, _) = c.endpoint, case .ipv6(let address) = host, let scoped = address.interface {
            interfaces.append(scoped)
        }
        interfaces += path?.availableInterfaces ?? []
        return ClientLink.route(endpoint: "\(c.endpoint)", interfaces: interfaces.map(Self.linkInterface),
                                peerToPeer: peerToPeerRule)
    }

    /// ClientLink's peer-to-peer rule, with the TEST ONLY stand-in interface on a host that does not
    /// advertise.
    private var peerToPeerRule: (String) -> Bool {
        let standIn = testHost ? Self.testPeerToPeerInterface : nil
        return { ClientLink.isPeerToPeer(interface: $0) || $0 == standIn }
    }

    /// An interface as ClientLink spells it, case for case.
    private static func linkInterface(_ interface: NWInterface) -> ClientLink.Interface {
        let type: ClientLink.Interface.Kind
        switch interface.type {
        case .wifi: type = .wifi
        case .wiredEthernet: type = .wiredEthernet
        case .cellular: type = .cellular
        case .loopback: type = .loopback
        case .other: type = .other
        @unknown default: type = .other   // a type newer than this code: no word rather than a wrong one
        }
        return ClientLink.Interface(name: interface.name, type: type)
    }

    /// Configuration swaps keep their existing any-port fallback. Failure recovery keeps the
    /// last bound port. Turning Direct Wireless off still disconnects its clients after failure.
    private func replacementFailed(_ e: NWError, swap n: Int) {
        guard started, swap == .settling(n) else { return }
        if !recoverySwap, let port = replacementPort {
            print("Direct wireless \(wantedPeerToPeer ? "on" : "off"): port \(port.rawValue) unavailable (\(e)); trying another port.")
            bindReplacement(on: nil, swap: n)
            return
        }
        swap = .idle
        peerToPeer = wantedPeerToPeer
        homeListenerFailed(e)
        if !peerToPeer { disconnectPeerToPeerClients() }
    }

    /// Starts listening and advertising. Thread-safe: from here on the listener lives on `queue`.
    /// A closed home door (no identity) never listens: one line, and the CLI exits as it does when
    /// its listener fails; the app keeps running and says why.
    func start() {
        queue.async { [self] in
            if case .closed(let why) = homeMode {
                print("Home door unavailable: \(why).")
                if onListenerFailed == nil { exit(1) }   // the CLI, as when its listener fails
                return
            }
            guard homeRecovery.start() else { return }
            // Set before start (the setting at launch): build the listener with it, nothing to replace.
            if wantedPeerToPeer != peerToPeer {
                do {
                    let l = try makeListener(peerToPeer: wantedPeerToPeer, port: nil)
                    l.service = makeService()
                    wire(l)
                    listener = l
                    peerToPeer = wantedPeerToPeer
                } catch {
                    print("Direct wireless \(wantedPeerToPeer ? "on" : "off"): the listener could not be built (\(error)); listening with it \(peerToPeer ? "on" : "off").")
                }
            }
            started = true
            startHomePathMonitor()
            // The TXT record is set by now (the coordinator sets it before start): a fresh tag.
            if txtRecord != nil { listener.service = makeService() }
            listener.start(queue: queue)
        }
    }

    /// Require pairing changed: the TXT record's `p` again. Setting the running listener's service
    /// with the same name and type updates the record in place (H0's P1: no removal, no "(2)", and
    /// no registration callback, so the status keeps its name). During a Direct Wireless
    /// replacement it does nothing: the replacement's advertising step reads the current value.
    /// Thread-safe.
    func updateService() {
        queue.async { [self] in
            guard started, swap == .idle, serviceNameAndType != nil, txtRecord != nil else { return }
            listener.service = makeService()
        }
    }

    /// The port the listener got, once it is ready: how test clients reach the synthetic host.
    var port: UInt16? {
        portLock.lock(); defer { portLock.unlock() }
        return readyPort
    }

    /// The home door. A TLS door hands the connection to its Door, which admits it, runs the device
    /// gate and registers it through `serve`. A plain one registers it only once it is ready, its
    /// origin is one the home door admits and, with the device floor above "0", its first message is
    /// a hello the floor admits: until then it gets nothing, counts for nothing, and prints nothing.
    /// `peerToPeer`: the accepting listener included peer-to-peer Wi-Fi.
    private func accept(_ connection: NWConnection, peerToPeer: Bool) {
        if let homeDoor { homeDoor.accept(connection, peerToPeer: peerToPeer); return }
        let client = Client(connection)
        client.acceptedPeerToPeer = peerToPeer
        let id = ObjectIdentifier(connection)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                // Once: a second .ready changes nothing, also while the gate reads the first message.
                guard self.clients[id] == nil, !client.judging else { return }
                let origin = self.origin(of: connection)
                guard OriginPolicy.homeAdmits(origin) else {
                    // Through a tunnel or from the internet: never registered, zero bytes sent.
                    connection.cancel()
                    self.homeRefusals.count(origin == .vpn ? "vpn" : "internet")
                    return
                }
                client.route = .home(origin, peer: nil)
                let admit = { (hello: Hello?) in
                    client.link = self.link(connection, path: connection.currentPath)
                    guard self.register(client) else { return }
                    print("Client connected: \(connection.endpoint)")
                    self.receiveLoop(client)
                    self.onClientConnected?(connection, client.route, client.link)
                    if let hello { self.took(hello, from: client) }
                }
                // The floor at "0": registered at once, as always. Above it: by the first message.
                client.judging = true
                self.gate(connection) { hello in
                    if let hello, self.droppedForDirectWireless(connection, acceptedPeerToPeer: client.acceptedPeerToPeer, hello: hello) { return }
                    admit(hello)
                }
            case .failed:
                // Cancelled at once: a failed connection that is only forgotten keeps its socket.
                connection.cancel()
                self.unregister(id)
            case .cancelled:
                self.unregister(id)
            default: break
            }
        }
        // The link follows the path: reported once the client is registered, then on every change.
        // An established connection keeps its interface (TCP does not move), so a change is rare; a
        // cable pulled mid-session ends the connection instead, and the device's reconnect is a new
        // client with its own link.
        connection.pathUpdateHandler = { [weak self] path in
            guard let self, self.clients[id] === client else { return }
            let link = self.link(connection, path: path)
            guard link != client.link else { return }
            client.link = link
            self.onClientRouteChanged?(connection, link)
        }
        connection.start(queue: queue)
    }

    /// While set (`holdNewSessions`): a session that would be registered gets this goodbye instead and is
    /// closed. The automatic update's install (Sill.app's AppUpdater), which must never disconnect anyone:
    /// it holds new sessions, then looks at how many are connected, in one step on `queue`, so no device
    /// can connect between its look and its quit. On `queue`.
    private var heldGoodbye: Goodbye?

    /// Holds every new session from now on (each answered with the "restarting" goodbye: its message names
    /// this Mac, and the device reconnects by itself), or releases the hold (`hold` false), and says how
    /// many sessions are registered at this moment. Zero with the hold on: none is, and none can be until
    /// it is released. Waits for `queue`: never from `queue` itself.
    func holdNewSessions(_ hold: Bool) -> Int {
        dispatchPrecondition(condition: .notOnQueue(queue))
        let goodbye = hold ? Goodbye(reason: Goodbye.restarting,
                                     message: "\(macName) is restarting Sill to install an update. It reconnects in a moment.",
                                     reconnect: true) : nil
        return queue.sync {
            heldGoodbye = goodbye
            return clients.count
        }
    }

    /// On `queue`: from now on `client` gets broadcasts, ticks and the catalog. False, and the connection
    /// closed with the hold's goodbye, while new sessions are held.
    @discardableResult
    private func register(_ client: Client) -> Bool {
        if let goodbye = heldGoodbye {
            print("Held \(client.connection.endpoint): Sill is restarting to install an update.")
            Self.closeWithGoodbye(goodbye, on: client.connection, queue: queue)
            return false
        }
        client.connectedAt = Date().timeIntervalSince1970
        client.lastHeardAt = client.connectedAt
        heard(ObjectIdentifier(client.connection))
        let peer = ObjectIdentifier(client.connection)
        sentryAdmission.register(peer, externalRoute: client.role.isViewer && client.route.encrypted && client.route.pairedName != nil &&
            (client.route.origin == .vpn || client.route.origin == .internet))
        // Its link starts at the running bitrate when another device streams or one left within
        // `rateMemory` (a reconnect on a bad link must not start at the cap again), else at the cap.
        let recent = viewerCount > 0 || client.connectedAt - rateLeftAt <= Self.rateMemory
        client.rate = RateGovernor(start: recent ? (governedBitrate ?? Int.max) : Int.max)
        clients[peer] = client
        publishScreenDemand()
        if client.role.isViewer { onClientCountChanged?(viewerCount) }
        updateTicking()
        updateSweep()
        return true
    }

    /// A session a TLS door admitted, already `.ready` and pinned, once the device gate has let it
    /// in (its Door runs `gate` first, and judges again what changed meanwhile): registered like a
    /// plain home client, with its route, then `admitted` (the door's "Client connected" or "Remote
    /// client connected" line), then its hello, when the gate read one (`took`). A remote session has
    /// no link (its card names the route, "through Tailscale"); a home one's link is read at
    /// registration and then follows the path, as the plain door's does. On `queue`.
    func serve(_ connection: NWConnection, route: ClientRoute, hello: Hello?, admissionCurrent: (() -> Bool)? = nil, admitted: () -> Void = {}) {
        let client = Client(connection)
        client.admissionCurrent = admissionCurrent
        client.route = route
        client.role = route.encrypted && route.pairedName != nil && hello == nil ? .awaitingHello : .viewer
        // As its route says: every session a Door admits is TLS (a remote one, or a home one with its
        // peer's key); a home route without a peer is a plain connection and keeps the plain door's
        // tick rule (the pacing harness's home client, Scripts/pacing).
        client.encrypted = route.encrypted
        client.onCable = route.cableDevice != nil
        let id = ObjectIdentifier(connection)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .failed:
                connection.cancel()
                self.unregister(id)
            case .cancelled:
                self.unregister(id)
            default: break
            }
        }
        if !route.isRemote {
            client.link = link(connection, path: connection.currentPath)
            connection.pathUpdateHandler = { [weak self] path in
                guard let self, self.clients[id] === client else { return }
                let link = self.link(connection, path: path)
                guard link != client.link else { return }
                client.link = link
                self.onClientRouteChanged?(connection, link)
            }
        }
        guard admissionCurrent?() ?? true else { connection.cancel(); return }
        if admissionCurrent != nil {
            connection.pathUpdateHandler = { [weak self, weak client] _ in
                guard let self, let client else { return }
                _ = self.admissionIsCurrent(client)
            }
        }
        guard register(client) else { return }
        receiveLoop(client)
        if client.role.isViewer { onClientConnected?(connection, route, client.link) }
        else {
            onControlClientConnected?(connection, route)
            queue.asyncAfter(deadline: .now() + 10) { [weak self, weak client] in
                guard let self, let client, self.clients[id] === client, client.role == .awaitingHello else { return }
                client.connection.cancel()
            }
        }
        admitted()
        if let hello { took(hello, from: client) }
    }

    /// Admitted remote sessions: how many. On `queue`.
    var remoteSessionCount: Int { clients.values.filter { $0.route.isRemote }.count }

    /// Every admitted session, of either door, whose route matches gets goodbye `reason` and is
    /// closed; `line` names one (its paired name, else the device's own, and its endpoint) for the
    /// log, and `done` gets how many there were. Each is marked revoked first (`Client.revoked`,
    /// `onClientRevoked`): from that queue turn on nothing it sends reaches the Mac but the up of a
    /// key or a button it holds down (RevokedInput), though its connection lasts until the goodbye is
    /// handed to the network, or 0.25 s. Thread-safe.
    func closeSessions(_ reason: String, matching: @escaping @Sendable (ClientRoute) -> Bool,
                       line: (@Sendable (String, String) -> String)? = nil, done: (@Sendable (Int) -> Void)? = nil) {
        queue.async { [self] in
            let list = clients.values.filter { matching($0.route) }
            for client in list {
                client.revoked = true
                client.endedByMac = .cutOff
                onClientRevoked?(client.connection)
                if let line { print(line(client.route.pairedName ?? client.device ?? "a device", "\(client.connection.endpoint)")) }
                goodbye(Goodbye(reason: reason), to: client.connection)
            }
            done?(list.count)
        }
    }

    // MARK: Goodbye (kind 22)

    /// Tells one admitted client why it is about to be closed, then closes it once the message is
    /// handed to the network or `within` has passed, whichever comes first: a registered client,
    /// whose connection the stream and the catalog share. A connection that was never registered
    /// closes with `closeWithGoodbye`. On `queue`.
    func goodbye(_ goodbye: Goodbye, to connection: NWConnection, within: TimeInterval = 0.25) {
        Self.sayGoodbye(payload: Wire.encode(goodbye), on: connection, queue: queue, within: within)
    }

    /// A kind 22 with this payload, then the close. On `queue`.
    private static func sayGoodbye(payload: Data, on connection: NWConnection, queue: DispatchQueue, within: TimeInterval) {
        let data = StreamMessage(kind: .goodbye, timestamp: Date().timeIntervalSince1970, isKeyframe: false,
                                 payload: payload).serialized()
        connection.send(content: data, completion: .contentProcessed { _ in connection.cancel() })
        queue.asyncAfter(deadline: .now() + within) { connection.cancel() }
    }

    /// Every admitted client, home and remote, gets `goodbye` (the app's Quit and the signal path:
    /// "quit"); returns once each message was handed to the network or after `within`. Call from
    /// any thread but the network queue.
    func goodbyeAll(_ goodbye: Goodbye, within: TimeInterval) {
        let group = DispatchGroup()
        group.enter()
        queue.async { [self] in
            if goodbye.reason == Goodbye.quit { stopHomeListenerOnQueue() }
            let data = StreamMessage(kind: .goodbye, timestamp: Date().timeIntervalSince1970, isKeyframe: false,
                                     payload: Wire.encode(goodbye)).serialized()
            for client in clients.values where client.connection.state == .ready {
                group.enter()
                client.connection.send(content: data, completion: .contentProcessed { _ in group.leave() })
            }
            group.leave()
        }
        _ = group.wait(timeout: .now() + within)
    }

    // MARK: The device gate (DeviceGate)
    //
    // With the floor above "0", a ready session is held unregistered (no broadcast, tick, catalog,
    // device row, "Client connected" line or count) while its first message is read: a hello the
    // floor admits is served (`admit`); anything else is refused with the update goodbye and
    // closed, never registered, so neither "Client connected" nor "Client left" is printed for it.
    // One gate for every door: a TLS door's Door runs it once the key is admitted (the hello is the
    // first message inside TLS, and never comes on a pairing connection), the plain home door at
    // `.ready`; the refusals, their lines and the loop slowdown are counted per source across both.

    /// Each source's refusals within the last `DeviceGate.loopWindow` (the loop slowdown), and the
    /// sources whose Refused line was printed within the last minute, with how many more came since.
    /// On `queue`.
    private var gateRefusals: [String: [CFAbsoluteTime]] = [:]
    private var gateLog: [String: Int] = [:]

    /// The floor at "0" (every build that ships so far): `admit(nil)` at once, as always, and nothing
    /// is read ahead. Above it: reads `c`'s first message, within `DeviceGate.firstMessageDeadline`
    /// of now (`.ready`, or a TLS door's admission): a hello the floor admits calls `admit` with it;
    /// a lower version, a hello that does not decode, any other kind first, the end of the
    /// connection or nothing in time is refused (`refuse`), and `admit` is never called. On `queue`.
    func gate(_ c: NWConnection, admit: @escaping (Hello?) -> Void) {
        guard deviceFloor != .zero else { admit(nil); return }
        var decided = false          // on `queue`, like every closure here
        let refuse = { [weak self] (hello: Hello?) in
            guard let self, !decided else { return }
            decided = true
            self.refuse(c, hello: hello)
        }
        let deadline = DispatchWorkItem { refuse(nil) }
        queue.asyncAfter(deadline: .now() + DeviceGate.firstMessageDeadline, execute: deadline)
        c.receive(minimumIncompleteLength: StreamMessage.headerLength, maximumLength: StreamMessage.headerLength) { [weak self] data, _, _, _ in
            guard let self, !decided else { return }
            // An older device's viewport, pick or ping, a header no Sill sends, or the end: refused
            // at once, its payload unread.
            guard let data, let header = StreamMessage.parseHeader(data), header.kind == .hello,
                  header.payloadLength <= StreamMessage.maxClientPayload else {
                deadline.cancel()
                refuse(nil)
                return
            }
            let judge = { (payload: Data) in
                guard !decided else { return }
                deadline.cancel()
                let hello = Wire.decode(Hello.self, from: payload)
                if let hello, DeviceGate.admits(hello, floor: self.deviceFloor) {
                    decided = true
                    admit(hello)
                } else {
                    refuse(hello)
                }
            }
            if header.payloadLength == 0 { judge(Data()); return }
            c.receive(minimumIncompleteLength: header.payloadLength, maximumLength: header.payloadLength) { data, _, _, _ in
                guard let data, data.count == header.payloadLength else {
                    deadline.cancel()
                    refuse(nil)
                    return
                }
                judge(data)
            }
        }
    }

    /// A device the gate did not admit: the update goodbye (or SILL_TEST_GOODBYE's payload), then
    /// the close (`closeWithGoodbye`); one Refused line per source a minute, the rest counted. A
    /// source refused `DeviceGate.loopRefusals` times within the window hears it
    /// `DeviceGate.loopDelay` later. On `queue`.
    private func refuse(_ c: NWConnection, hello: Hello?) {
        let source: String
        if case .hostPort(let host, _) = c.endpoint { source = Self.addressText(host).text } else { source = "\(c.endpoint)" }
        let now = CFAbsoluteTimeGetCurrent()
        if gateRefusals.count > 256 { gateRefusals = gateRefusals.filter { $0.value.contains { now - $0 < DeviceGate.loopWindow } } }
        var times = (gateRefusals[source] ?? []).filter { now - $0 < DeviceGate.loopWindow }
        let slowed = DeviceGate.slows(refusedInWindow: times.count)
        times.append(now)
        gateRefusals[source] = times
        logRefusal(DeviceGate.refusedLine(hello, endpoint: "\(c.endpoint)", floor: deviceFloor), source: source)
        let payload = testGoodbye ?? Wire.encode(DeviceGate.refusal(hello, floor: deviceFloor, macName: macName))
        let queue = queue
        if slowed {
            queue.asyncAfter(deadline: .now() + DeviceGate.loopDelay) { Self.closeWithGoodbye(payload, on: c, queue: queue) }
        } else {
            Self.closeWithGoodbye(payload, on: c, queue: queue)
        }
    }

    /// The goodbye and close of a connection that was never registered, so nothing else sends to
    /// it: the gate's refusals, a session the gate held and its Door then refused (DoorPolicy's
    /// `afterGate`), and a TLS door's goodbyes at `.ready` (Remote Access off, the session limit).
    /// The message, then this side's end (FIN; over TLS its close_notify first), then whatever the
    /// device still sends read and dropped until it closes too (at most `DeviceGate.closeWait`),
    /// then the connection cancelled. Cancelling at once, with what the device sent still unread,
    /// makes TCP answer with a reset, which can reach the device before it has read the goodbye
    /// (sillclient, sending on after its hello, got the goodbye and then ECONNRESET), and a device
    /// from 2026-09-25 on sends its hello as soon as its connection is ready; a device that loses
    /// the goodbye reads the reset instead and redials. On `queue`.
    static func closeWithGoodbye(_ goodbye: Goodbye, on c: NWConnection, queue: DispatchQueue) {
        closeWithGoodbye(Wire.encode(goodbye), on: c, queue: queue)
    }

    /// The same with this kind 22 payload (the gate's refusal, or SILL_TEST_GOODBYE's). On `queue`.
    private static func closeWithGoodbye(_ payload: Data, on c: NWConnection, queue: DispatchQueue) {
        let data = StreamMessage(kind: .goodbye, timestamp: Date().timeIntervalSince1970, isKeyframe: false,
                                 payload: payload).serialized()
        c.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
        func drain() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { _, _, isComplete, error in
                if isComplete || error != nil { c.cancel(); return }
                drain()
            }
        }
        drain()
        queue.asyncAfter(deadline: .now() + DeviceGate.closeWait) { c.cancel() }
    }

    /// The first refusal of a source in a minute prints its line; the rest of that minute's are
    /// counted and printed in one line when it is up, and so on while they keep coming. On `queue`.
    private func logRefusal(_ line: String, source: String) {
        if let n = gateLog[source] {
            gateLog[source] = n + 1
            return
        }
        print(line)
        gateLog[source] = 0
        armRefusalLog(source)
    }

    private func armRefusalLog(_ source: String) {
        queue.asyncAfter(deadline: .now() + RefusalSummary.interval) { [weak self] in
            guard let self, let n = self.gateLog[source] else { return }
            guard n > 0 else { self.gateLog[source] = nil; return }
            print(DeviceGate.countLine(n, source: source, floor: self.deviceFloor))
            self.gateLog[source] = 0
            self.armRefusalLog(source)
        }
    }

    /// A device's hello, the first of its connection (after the gate, or in the receive loop): its
    /// name for the log until its stats name it, one line, and the callback. It never refuses: with
    /// the floor at "0" every device is served, and above it the gate has judged it already. On
    /// `queue`.
    private func took(_ hello: Hello, from client: Client) {
        if !client.role.isViewer {
            client.forwardingExchange?.invalidate()
            client.forwardingExchange = nil
            client.forwardingObserved = false
            client.role = .viewer
            if client.route.origin == .vpn || client.route.origin == .internet { sentryAdmission.requireProtection() }
            onClientConnected?(client.connection, client.route, client.link)
            onClientCountChanged?(viewerCount)
        }
        client.helloSeen = true
        client.viewsOffConsole = (hello.offConsoleView ?? 0) >= LockedMac.viewGeneration
        client.presentationInput = hello.presentationInput == 1
        if client.presentationInput || (client.viewsOffConsole && lockGate.offConsoleView) {
            client.needsKeyframe = true
            client.awaitingFirstKeyframe = true
            if client.catalogSent { replayCatalog(to: client) }
            requestKeyframe(for: client)
        }
        let c = client.connection
        let name = SafeText.label(hello.device ?? "")
        if client.device == nil, !name.isEmpty { client.device = name }
        print(DeviceGate.helloLine(hello, endpoint: "\(c.endpoint)"))
        // The Mac's sound goes only to a device that said it plays a codec this host makes.
        let ccrAudio = hello.audioTransport == "ccr" || (hello.audioTransport == nil && hello.sourceInput == 1 && hello.presentationInput == 1)
        client.audioCodec = ccrAudio || client.remoteAudioEnabled ? nil : AudioCodec.choose(offered: hello.audio)
        client.takesFiles = (hello.files ?? 0) >= FilePolicy.deviceTakes
        updateAudioListeners()
        onClientHello?(c, hello)
    }

    // MARK: The sweep: each device's link, who is gone, and the keyframe a still window owes
    //
    // Once a second while any client is registered, each client's second is closed into its link
    // judge (LinkJudge; every client, at home too: the pacing only counts for it), and a change is
    // reported (`onClientLinkChanged`).
    //
    // A client too far behind is dropped here as before every frame (`evicts`: the ceiling and the
    // drain backstop, Backlog), so a still window, which brings no frame, drops it too. A home client
    // that stops draining for 4 s is gone (8 s grace after connecting). A remote one can legitimately
    // take longer: on a 2 Mbps uplink a 1.5 MB keyframe needs 6 s to hand off. So a remote client is
    // dropped when it has sent nothing for 8 s (it pings every 0.25 s and reports once a second, so
    // silence means it is gone), once 8 s have passed since it was admitted, and the drain backstop
    // gives it 15 s after a 15 s grace. The same sweep asks for the keyframe a client waits for once
    // the window has gone still.
    private var sweepTimer: DispatchSourceTimer?
    /// When the sweep last closed the clients' seconds: a client heard since then was heard in it.
    private var lastSweepAt: TimeInterval = 0
    static let remoteSilence: TimeInterval = 8

    /// On `queue`: a 1 s sweep while any client exists.
    private func updateSweep() {
        let wanted = !clients.isEmpty
        if wanted, sweepTimer == nil {
            lastSweepAt = Date().timeIntervalSince1970
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(100))
            t.setEventHandler { [weak self] in self?.sweep() }
            t.resume()
            sweepTimer = t
        } else if !wanted, let t = sweepTimer {
            t.cancel(); sweepTimer = nil
        }
    }

    private func sweep() {
        let now = Date().timeIntervalSince1970
        let uptime = ProcessInfo.processInfo.systemUptime
        let since = lastSweepAt
        lastSweepAt = now
        var waiting: [Client] = []
        var homeWaiting: [Client] = []
        var otherHomeKeyframeInFlight = false
        var calmHome = 0   // home clients that have lost nothing for HomePacing.calmAfter
        for client in clients.values {
            guard admissionIsCurrent(client) else { continue }
            let second = LinkJudge.Second(sent: client.sentThisSecond, withheld: client.withheldThisSecond, taken: client.takenThisSecond,
                                          waiting: client.pendingBytes, heard: client.lastHeardAt > since)
            client.sentThisSecond = 0
            client.withheldThisSecond = 0
            client.takenThisSecond = 0
            if let verdict = client.judge.close(second) { onClientLinkChanged?(client.connection, verdict) }
            let sample = RateGovernor.Second(short: LinkJudge.isShort(second), withheld: second.withheld,
                dead: second.taken == 0 && second.waiting > 0 && !second.heard,
                carriedKbps: client.judge.carriedKbps, frameAgeMs: client.frameAgeThisSecond)
            if client.peerVideo.tabletRate != nil {
                if client.peerVideo.streaming { client.peerVideo.tabletRate?.close(sample) }
            } else if rateCap > 0 {
                client.rate?.close(sample, cap: rateCap)
            }
            client.frameAgeThisSecond = nil
            guard !client.evicted else { continue }
            // A part of the Mac's file that waits: the frames' quiet (FileFlow.keyframeWait) is only seen here.
            if client.fileSlot != nil { pumpFileSlot(client) }
            let silent = now - client.lastHeardAt
            if client.pendingImage != nil { pumpImage(client) }      // a backstop: each message taken also looks
            // An image that neither starts nor crosses (a device that pings and takes nothing): dropped as not
            // draining, at either door (ClipboardPolicy.imageStalls).
            if client.imageBusy, let since = client.imageSince,
               ClipboardPolicy.imageStalls(busyFor: now - since, bytes: client.imageBytesInFlight + (client.pendingImage?.count ?? 0)) {
                client.evicted = true
                print("Client not taking a clipboard image for \(Int(now - since)) s, dropping: \(client.connection.endpoint)")
                client.connection.cancel()
                continue
            }
            if client.route.isRemote {
                if now - client.connectedAt >= Self.remoteSilence, silent > Self.remoteSilence {
                    client.evicted = true
                    print("Client silent for \(Int(silent)) s, dropping: \(client.connection.endpoint)")
                    client.endedByMac = .silent
                    client.connection.cancel()   // its state handler forgets it
                    continue
                }
            }
            // A clipboard image waits for it or crosses it: its frames are withheld, so the drain eviction
            // (`evicts`) never meets it; silence does (ClipboardPolicy.dropsSilentWhileImage, at home).
            if !client.imageBusy, evicts(client, now: now, uptime: uptime) { continue }
            guard client.route.isRemote else {
                if client.imageBusy {
                    if ClipboardPolicy.dropsSilentWhileImage(silentFor: silent, connectedFor: now - client.connectedAt) {
                        client.evicted = true
                        print("Client silent for \(Int(silent)) s while a clipboard image was on its way, dropping: \(client.connection.endpoint)")
                        client.connection.cancel()
                    }
                    continue
                }
                if client.needsKeyframe, !client.awaitingFirstKeyframe,
                   client.pendingBytes > 0, client.oldestUnackedFrameAt == nil {
                    client.oldestUnackedFrameAt = now
                }
                if client.connection.state == .ready {
                    if client.homePacing.calm(now: uptime) { calmHome += 1 }
                    if client.homePacing.keyframesInFlight > 0 {
                        otherHomeKeyframeInFlight = true
                    } else if client.homePacing.canAskOnSweep(
                        needsKeyframe: client.needsKeyframe,
                        awaitingFirstKeyframe: client.awaitingFirstKeyframe,
                        inflightFrames: client.inflightFrames,
                        pendingBytes: client.pendingBytes
                    ) {
                        homeWaiting.append(client)
                    }
                }
                continue
            }
            if client.needsKeyframe, client.keyframeWanted, !client.awaitingFirstKeyframe, !client.imageBusy,
               client.pendingBytes <= Self.remoteIdleBytes, client.connection.state == .ready {
                waiting.append(client)
            }
        }
        // A client that lost a frame asks for its keyframe when a later frame comes (`paceRemote`).
        // Once the window has gone still, none comes, and it would keep the picture from before the
        // drop until the window next changes: the end of a scroll, the last letters typed. So the
        // sweep asks too, on the same terms (its queue idle, the request due); the encoder then
        // encodes the still window's last frame again (HEVCEncoder.requestKeyframe). While frames
        // come, whichever looks first asks, once.
        for client in waiting where client.videoLane == .peer && remoteKeyframeDue(now, for: client) {
            noteKeyframeRequest(now, for: client)
            client.keyframeWanted = false
            requestKeyframe(for: client)
        }
        let legacy = waiting.filter { $0.videoLane == .legacy }
        if !legacy.isEmpty, remoteKeyframeDue(now) {
            lastRemoteKeyframeRequest = now
            for client in legacy { client.keyframeWanted = false }
            onKeyframeNeeded?()
        }
        governRate()
    }

    // MARK: The encoder's bitrate under the cap (RateGovernor, H8)
    //
    // The user's quality is the cap; each device's governor follows its own link, and the one encoder
    // every device shares runs at the highest any of them carries (RateGovernor.encoderTarget), so
    // one device's bad link never lowers another's picture: that device keeps its own drops and
    // keyframe waits, as before. With no device watching, the last target is kept for the next.

    /// On `queue`: the stream's bitrate the user picked, at its frame rate; 0 before any stream.
    private var rateCap = 0
    /// On `queue`: the stream's frame rate and the Mac's Prioritize speed (RateGovernor.plan).
    private var rateFps = 60
    private var rateSpeedFirst = false
    /// On `queue`: what the encoder runs now, which a remote client's queue is sized to
    /// (RateGovernor.pacing); Low at 60 fps before any stream, the old fixed sizes.
    private var ratePlan = RateGovernor.Plan(fps: 60, bitrate: 4_000_000)
    /// On `queue`: when the last client left.
    private var rateLeftAt: TimeInterval = 0
    /// A device that connects within this of the last one leaving starts where it left off.
    static let rateMemory: TimeInterval = 60
    private let rateLock = NSLock()
    /// The encoder's running bitrate; nil before any device governed it. Guarded by `rateLock`.
    private var rateTarget: Int?
    private var governedBitrate: Int? { rateLock.lock(); defer { rateLock.unlock() }; return rateTarget }

    /// Thread-safe: what a new encoder at `cap` and `fps` starts at (the running target's plan).
    func encoderPlan(cap: Int, fps: Int, prioritizeSpeed: Bool) -> RateGovernor.Plan {
        RateGovernor.plan(target: governedBitrate ?? cap, cap: cap, fps: fps, prioritizeSpeed: prioritizeSpeed)
    }

    /// The stream's cap, frame rate and Prioritize speed, as the coordinator makes its encoder:
    /// devices' targets are clamped by a lower cap, and follow a higher one when they were at the old.
    func setStreamRate(cap: Int, fps: Int, prioritizeSpeed: Bool) {
        queue.async { [self] in
            rateCap = cap
            rateFps = fps
            rateSpeedFirst = prioritizeSpeed
            ratePlan = RateGovernor.plan(target: governedBitrate ?? cap, cap: cap, fps: fps, prioritizeSpeed: prioritizeSpeed)
            governRate()
        }
    }

    /// On `queue`: the encoder's target across watching devices; a change is reported once.
    private func governRate() {
        guard rateCap > 0 else { return }
        let watching = clients.values.filter { $0.catalogSent && $0.connection.state == .ready }.compactMap { $0.rate?.target }
        guard !watching.isEmpty else { return }
        let next = RateGovernor.encoderTarget(watching, cap: rateCap)
        rateLock.lock(); let was = rateTarget ?? rateCap; rateTarget = next; rateLock.unlock()
        let old = RateGovernor.plan(target: was, cap: rateCap, fps: rateFps, prioritizeSpeed: rateSpeedFirst)
        let new = RateGovernor.plan(target: next, cap: rateCap, fps: rateFps, prioritizeSpeed: rateSpeedFirst)
        ratePlan = new
        guard new != old else { return }
        onEncoderPlan?(new, RateGovernor.line(from: old, to: new, cap: rateCap))
    }

    /// When each registered client was last heard from (the header of any message, a ping included),
    /// by the repeat's clock (InputInjector.clock, seconds of system uptime): a held key repeats only
    /// while its device is heard (KeyRepeat.silence). Written on `queue`, read from the main actor.
    private let heardLock = NSLock()
    private var heardAt: [ObjectIdentifier: Double] = [:]

    /// On `queue`: `id` was heard from now.
    private func heard(_ id: ObjectIdentifier) {
        let now = ProcessInfo.processInfo.systemUptime
        heardLock.lock(); heardAt[id] = now; heardLock.unlock()
    }

    /// Input (kind 8) from the registered client `id`, by the repeat's clock: while the person uses the stream
    /// the Mac's files to that device go in a smaller window (FileFlow.active, FileHub).
    private var inputAt: [ObjectIdentifier: Double] = [:]
    private func inputHeard(_ id: ObjectIdentifier) {
        let now = ProcessInfo.processInfo.systemUptime
        heardLock.lock(); inputAt[id] = now; heardLock.unlock()
    }

    /// When the registered client `id` last sent input (kind 8), by the repeat's clock; nil for none. From any
    /// thread.
    func lastInput(from id: ObjectIdentifier) -> Double? {
        heardLock.lock(); defer { heardLock.unlock() }
        return inputAt[id]
    }

    /// When the registered client `id` was last heard from, by the repeat's clock; nil for one that
    /// is not registered (it left, or is not admitted yet). From any thread.
    func lastHeard(from id: ObjectIdentifier) -> Double? {
        heardLock.lock(); defer { heardLock.unlock() }
        return heardAt[id]
    }

    /// On `queue`: forgets a registered client, once ("Client left" and the callbacks). A
    /// connection that was never registered (refused, or failed before it was ready) leaves no line.
    private func unregister(_ id: ObjectIdentifier) {
        guard let client = clients.removeValue(forKey: id) else { return }
        heardLock.lock(); heardAt[id] = nil; inputAt[id] = nil; heardLock.unlock()
        publishScreenDemand()
        sentryAdmission.remove(id)
        client.forwardingExchange?.invalidate()
        client.providerExchange?.invalidate()
        client.configuredCraftExchange?.invalidate()
        if client.role.isViewer { pointerWatch?.clientLeft(id) }
        print("Client left: \(client.connection.endpoint)")
        if viewerCount == 0 { rateLeftAt = Date().timeIntervalSince1970 }
        if client.role.isViewer {
            onClientDisconnected?(client.connection, DarkenPolicy.Departure(byMac: client.endedByMac, heardAgo: Date().timeIntervalSince1970 - client.lastHeardAt, stuckFor: client.pendingBytes > 0 || client.sendFailed ? Date().timeIntervalSince1970 - client.lastProgressAt : 0))
            onClientCountChanged?(viewerCount)
        } else { onControlClientDisconnected?(client.connection) }
        updateTicking()
        updateSweep()
        if client.audioCodec != nil { updateAudioListeners() }
    }

    /// The source is changing: forget the old parameter sets and make every client wait for
    /// the next keyframe, so nobody decodes frames of the new window with the old format. Each
    /// client's link keeps its judgement (`resetLinks` is the coordinator's to call).
    func resetForNewStream() {
        queue.async { [self] in
            videoAdmission = .stopped
            legacyScreenDemandIdentity = nil
            lastParameterSets = nil
            for client in clients.values where client.videoLane == .legacy {
                client.screenDemandPending = true
                client.screenDemandExpiresAt = 0
                client.needsKeyframe = true
                client.awaitingFirstKeyframe = true
            }
            publishScreenDemand()
        }
    }

    func prepareVideo(_ epoch: VideoEpoch) {
        queue.async { [self] in
            videoAdmission = .preparing(epoch)
            lastParameterSets = nil
            for client in clients.values where client.videoLane == .legacy {
                client.screenDemandPending = true
                client.needsKeyframe = true
                client.awaitingFirstKeyframe = true
            }
            publishScreenDemand()
        }
    }

    func commitVideo(_ epoch: VideoEpoch, catalog: StreamMessage, admission: SourcePublicationAdmission,
                     screenDemandIdentity: RemoteScreenDemandObservation.Source? = nil,
                     requestKeyframe: @escaping () -> Void) {
        queue.async { [self] in
            admission.publish {
                guard videoAdmission == .preparing(epoch) else { return }
                videoAdmission = .committed(epoch)
                legacyScreenDemandIdentity = screenDemandIdentity
                for client in clients.values where client.videoLane == .legacy && client.catalogSent && client.connection.state == .ready {
                    client.screenDemandPending = false
                    client.screenDemandExpiresAt = ProcessInfo.processInfo.systemUptime + 5
                    client.latestCatalog = catalog
                    client.catalogAdmission = admission
                    client.microphoneCatalogGrant = nil
                    send(catalog.serialized(), to: client)
                }
                requestKeyframe()
            }
            publishScreenDemand()
        }
    }

    /// The stream runs at another quality, or stopped (LinkJudge.judgedAfresh): each client's link is
    /// judged afresh (LinkJudge.reset), and one that was not fine is reported fine, marked as a
    /// reset. A restart that keeps the quality never calls it. Thread-safe.
    func resetLinks() {
        queue.async { [self] in
            for client in clients.values where client.videoLane == .legacy {
                client.sentThisSecond = 0
                client.withheldThisSecond = 0
                if let verdict = client.judge.reset() { onClientLinkChanged?(client.connection, verdict) }
            }
        }
    }

    /// Must finish before the first peer catalog. A legacy lane cannot be reinterpreted in place.
    func enablePeerVideo(for connection: NWConnection) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                guard let client = clients[ObjectIdentifier(connection)], client.connection === connection,
                      connection.state == .ready, client.videoLane != .legacy else {
                    continuation.resume(returning: false)
                    return
                }
                client.videoLane = .peer
                continuation.resume(returning: true)
            }
        }
    }

    func resetPeerVideo(for connection: NWConnection, expectedEpoch: UUID) {
        queue.async { [self] in
            guard let client = clients[ObjectIdentifier(connection)], client.connection === connection,
                  client.videoLane == .peer else { return }
            let epoch: VideoEpoch
            switch client.peerVideo.admission {
            case .preparing(let value), .committed(let value): epoch = value
            case .stopped: return
            }
            guard epoch.id == expectedEpoch else { return }
            client.peerVideo.tabletRate = nil
            client.peerVideo.admission = .stopped
            client.screenDemandIdentity = nil
            client.screenDemandExpiresAt = 0
            client.screenDemandPending = true
            client.peerVideo.publication = nil
            client.peerVideo.capture = nil
            client.peerVideo.lastParameterSets = nil
            client.peerVideo.streaming = false
            client.peerPointerRect = nil
            client.latestCatalog = nil
            client.catalogAdmission = nil
            client.microphoneCatalogGrant = nil
            client.needsKeyframe = true
            client.awaitingFirstKeyframe = true
            client.keyframeWanted = false
            updateTicking()
            publishScreenDemand()
        }
    }

    func preparePeerVideo(_ epoch: VideoEpoch, for connection: NWConnection, admission: SourcePublicationAdmission,
                          picture: LockPolicy.Picture? = nil, revision: UInt64? = nil) {
        let capture = lockGate.peerCapture(picture, source: epoch.source)
        guard revision == nil || revision == lockGate.captureRevision else { return }
        queue.async { [self] in
            admission.publish {
                guard epoch.isValid, let client = clients[ObjectIdentifier(connection)],
                      client.connection === connection, connection.state == .ready, client.videoLane == .peer else { return }
                client.peerVideo.tabletRate = nil
                client.peerVideo.admission = .preparing(epoch)
                client.peerVideo.capture = capture
                client.screenDemandIdentity = nil
                client.screenDemandPending = true
                client.screenDemandExpiresAt = 0
                client.peerPointerRect = nil
                client.peerVideo.publication = admission
                client.peerVideo.lastParameterSets = nil
                client.latestCatalog = nil
                client.catalogAdmission = nil
                client.microphoneCatalogGrant = nil
                client.needsKeyframe = true
                client.awaitingFirstKeyframe = true
                client.keyframeWanted = false
            }
            publishScreenDemand()
        }
    }

    func commitPeerVideo(_ epoch: VideoEpoch, catalog: StreamMessage, admission: SourcePublicationAdmission,
                         screenDemandIdentity: RemoteScreenDemandObservation.Source? = nil,
                         tabletRate: RateGovernor.Tablet? = nil,
                         to connection: NWConnection, requestKeyframe: @escaping () -> Void) {
        queue.async { [self] in
            admission.publish {
                guard let client = clients[ObjectIdentifier(connection)], client.connection === connection,
                      connection.state == .ready, client.videoLane == .peer,
                      client.peerVideo.publication === admission,
                      client.peerVideo.admission == .preparing(epoch),
                      let list = Wire.decode(WindowList.self, from: catalog.payload), catalog.kind == .windowList,
                      list.videoEpoch == epoch, list.active == epoch.source,
                      list.inputGeneration == epoch.generation else { return }
                client.peerVideo.admission = .committed(epoch)
                client.peerVideo.tabletRate = tabletRate
                tabletRate?.start()
                client.screenDemandIdentity = screenDemandIdentity
                client.screenDemandPending = false
                client.screenDemandExpiresAt = ProcessInfo.processInfo.systemUptime + 5
                client.catalogSent = true
                client.latestCatalog = catalog
                client.catalogAdmission = admission
                client.microphoneCatalogGrant = nil
                send(catalog.serialized(), to: client)
                requestKeyframe()
            }
            publishScreenDemand()
        }
    }

    func sendPeerVideo(_ message: StreamMessage, epoch: UUID, to connection: NWConnection) {
        guard message.kind == .parameterSets || message.kind == .frame else { return }
        queue.async { [self] in
            guard let client = clients[ObjectIdentifier(connection)], client.connection === connection,
                  connection.state == .ready, client.videoLane == .peer,
                  let admission = client.peerVideo.publication else { return }
            var ask = false
            admission.publish {
                guard client.peerVideo.admission.admits(epoch), client.catalogSent,
                      !lockGate.withholdsPeerVideo(client.peerVideo.capture, viewsOffConsole: client.viewsOffConsole) else { return }
                let data = PresentationMedia.serialize(message, epoch: epoch)
                if message.kind == .parameterSets { client.peerVideo.lastParameterSets = data }
                ask = deliverVideo(message, data: data, to: client)
            }
            if ask { requestKeyframe(for: client) }
        }
    }

    func setPeerStreaming(_ on: Bool, for connection: NWConnection) {
        queue.async { [self] in
            guard let client = clients[ObjectIdentifier(connection)], client.connection === connection,
                  client.videoLane == .peer else { return }
            client.peerVideo.streaming = on && client.peerVideo.admission.current != nil
            updateTicking()
        }
    }

    func sendPeerCatalog(_ message: StreamMessage, to connection: NWConnection, admission: SourcePublicationAdmission) {
        queue.async { [self] in
            admission.publish {
                guard let client = clients[ObjectIdentifier(connection)], client.connection === connection,
                      connection.state == .ready, client.videoLane == .peer,
                      catalogMatches(message, client: client) else { return }
                if client.peerVideo.admission.current != nil {
                    guard client.peerVideo.publication === admission else { return }
                } else {
                    guard client.peerVideo.admission == .stopped else { return }
                    client.peerVideo.publication = admission
                }
                client.catalogSent = true
                client.latestCatalog = message
                client.catalogAdmission = admission
                client.microphoneCatalogGrant = nil
                send(message.serialized(), to: client)
            }
            publishScreenDemand()
        }
    }

    private func currentVideoAdmission(for client: Client) -> VideoEpochAdmission {
        switch client.videoLane {
        case .unassigned: return .stopped
        case .legacy: return videoAdmission
        case .peer: return client.peerVideo.admission
        }
    }

    private func catalogMatches(_ message: StreamMessage, client: Client) -> Bool {
        guard message.kind == .windowList, let list = Wire.decode(WindowList.self, from: message.payload) else { return false }
        if let epoch = client.peerVideo.admission.current {
            return list.videoEpoch == epoch && list.active == epoch.source && list.inputGeneration == epoch.generation
        }
        return client.peerVideo.admission == .stopped && list.videoEpoch == nil && list.active == .none
    }

    private func requestKeyframe(for client: Client, beforeRequest: (() -> Void)? = nil) {
        switch client.videoLane {
        case .unassigned: break
        case .legacy:
            beforeRequest?()
            onKeyframeNeeded?()
        case .peer:
            client.peerVideo.publication?.publish {
                guard client.peerVideo.admission.current != nil else { return }
                beforeRequest?()
                onPeerKeyframeNeeded?(client.connection)
            }
        }
    }

    private func receiveKeyframeRequest(_ payload: Data, from client: Client) {
        let connection = client.connection
        guard payload.isEmpty, client.role.isViewer, admissionIsCurrent(client),
              clients[ObjectIdentifier(connection)] === client, connection.state == .ready,
              client.catalogSent,
              let epoch = currentVideoAdmission(for: client).current else { return }
        let now = Date().timeIntervalSince1970
        guard remoteKeyframeDue(now, for: client) else { return }
        switch client.videoLane {
        case .unassigned: break
        case .legacy:
            guard streaming else { return }
            client.catalogAdmission?.publish {
                guard videoAdmission.current == epoch else { return }
                requestKeyframe(for: client, beforeRequest: { self.noteKeyframeRequest(now, for: client) })
            }
        case .peer:
            guard client.peerVideo.streaming, let publication = client.peerVideo.publication,
                  client.catalogAdmission === publication else { return }
            requestKeyframe(for: client, beforeRequest: { self.noteKeyframeRequest(now, for: client) })
        }
    }

    private func remoteKeyframeDue(_ now: TimeInterval, for client: Client) -> Bool {
        guard client.videoLane == .peer else { return remoteKeyframeDue(now) }
        let recovering = client.peerVideo.tabletRate != nil && client.needsKeyframe &&
            client.keyframeWanted && client.pendingBytes <= Self.remoteIdleBytes
        return now - client.peerVideo.lastRemoteKeyframeRequest >= (recovering ? 0.25 : Self.remoteKeyframeSpacing)
    }

    private func noteKeyframeRequest(_ now: TimeInterval, for client: Client) {
        if client.videoLane == .peer { client.peerVideo.lastRemoteKeyframeRequest = now }
        else { lastRemoteKeyframeRequest = now }
    }

    private func admissionIsCurrent(_ client: Client) -> Bool {
        guard client.admissionCurrent?() ?? true else {
            client.connection.cancel()
            return false
        }
        return true
    }

    func connectionIsCurrent(_ connection: NWConnection) -> Bool {
        let check = {
            guard let client = self.clients[ObjectIdentifier(connection)], client.connection === connection,
                  connection.state == .ready else { return false }
            return self.admissionIsCurrent(client)
        }
        return DispatchQueue.getSpecific(key: connectionQueueKey) == true ? check() : queue.sync(execute: check)
    }

    /// Each connection its own message (the devices' settings states, kind 16, one per connection):
    /// a registered, ready connection gets its own; any other is skipped without a word, as
    /// `broadcast` skips it, where `send(_:to:)` would print "send: no client for …" (a state can be
    /// built for a connection the server has just forgotten, before the coordinator hears it left).
    /// Thread-safe.
    func send(each messages: [(NWConnection, StreamMessage)]) {
        let items = messages.filter {
            $0.1.kind != .windowList && !Self.isVideo($0.1.kind) && $0.1.kind != .macPointer
        }.map { (ObjectIdentifier($0.0), $0.1.kind, $0.1.serialized()) }
        queue.async { [self] in
            for (id, kind, data) in items {
                guard let client = clients[id], client.connection.state == .ready else { continue }
                if lockGate.withholds(kind) { withheld(kind, for: id); continue }   // a locked Mac (LockPolicy)
                send(data, to: client)
            }
        }
    }

    func sendCatalog(_ message: StreamMessage, to connection: NWConnection, admission: SourcePublicationAdmission) {
        queue.async { [self] in
            admission.publish {
                guard message.kind == .windowList, let client = clients[ObjectIdentifier(connection)],
                      client.connection === connection, client.connection.state == .ready,
                      client.videoLane != .peer else { return }
                client.videoLane = .legacy
                if let list = Wire.decode(WindowList.self, from: message.payload), list.active == .none {
                    client.screenDemandPending = false
                }
                client.catalogSent = true
                client.latestCatalog = message
                client.catalogAdmission = admission
                client.microphoneCatalogGrant = nil
                send(message.serialized(), to: client)
            }
            publishScreenDemand()
        }
    }

    func send(_ message: StreamMessage, to connection: NWConnection) {
        guard message.kind != .windowList, !Self.isVideo(message.kind), message.kind != .macPointer else { return }
        let data = message.serialized()
        let kind = message.kind
        queue.async { [self] in
            guard let client = clients[ObjectIdentifier(connection)] else {
                print("send: no client for \(connection.endpoint) (\(clients.count) known)")
                return
            }
            if lockGate.withholds(kind) { withheld(kind, for: ObjectIdentifier(connection)); return }   // a locked Mac (LockPolicy)
            send(data, to: client)
        }
    }

    func sendScopedMetadata(_ message: StreamMessage, to connection: NWConnection,
                            admission: SourcePublicationAdmission) {
        guard message.kind != .windowList, !Self.isVideo(message.kind), message.kind != .macPointer else { return }
        queue.async { [self] in
            admission.publish {
                guard let client = clients[ObjectIdentifier(connection)], client.connection === connection,
                      connection.state == .ready, client.videoLane == .peer,
                      client.peerVideo.publication === admission else { return }
                send(message.serialized(), to: client)
            }
        }
    }

    /// A transfer's message to one device (kind 49, from FileHub on `sill.files`), skipped without a word
    /// once the device is gone. While the gate withholds files (a locked Mac, the off-console view) only a
    /// refusal or a cancel goes (LockPolicy.passesLocked), so a device hears at once why its transfer
    /// stopped. Thread-safe.
    func sendFileMessage(_ t: FileTransfer, to connection: NWConnection) {
        guard let payload = t.payload else { return }
        let data = StreamMessage(kind: .fileTransfer, timestamp: Date().timeIntervalSince1970, isKeyframe: false, payload: payload).serialized()
        let passes = LockPolicy.passesLocked(t)
        queue.async { [self] in
            guard let client = clients[ObjectIdentifier(connection)], client.connection.state == .ready else { return }
            if !passes, lockGate.withholds(.fileTransfer) { withheld(.fileTransfer, for: ObjectIdentifier(connection)); return }
            send(data, to: client)
        }
    }

    // MARK: The Mac's files to a device (kind 34; docs/files-plan.md §6.3 and §7.2)
    //
    // A send path of its own, as the sound's: never in `inflight`, `inflightFrames` or the drain eviction, which
    // stay the picture's; counted in `pendingBytes` and, once taken, in `takenThisSecond`, so each device's link
    // judge sees the link carry it. FileHub hands one part at a time (`sendFilePart`); it waits in the device's
    // slot until FileFlow.hostMaySend says the picture needs nothing of the link (the connection holds no more
    // than 64 KiB, no keyframe is wanted while frames go, none is on its way), is handed to the connection, and
    // only then does FileHub hear `onFileRoom` and read the next. So a frame queues behind at most one part in
    // Sill's own queue, a keyframe behind none, and the acknowledgement window (FileSender) bounds the rest. A
    // transfer's kind 49s go through `sendFileMessage`, after the part before them (FileHub waits for the room).

    /// When a frame last went to any device (systemUptime); nil before the first. On `queue`.
    private var lastFrameAt: Double?

    /// One part (a whole kind 34) of the Mac's file to `connection`, from FileHub on `sill.files`: into its slot,
    /// and on as soon as the link allows. Dropped without a word when the device is gone, its slot is full
    /// (FileHub never does that), or the Mac reads locked (the gate withholds kind 34; the lock stops the
    /// transfer anyway). Thread-safe.
    func sendFilePart(_ data: Data, to connection: NWConnection) {
        queue.async { [self] in
            guard let client = clients[ObjectIdentifier(connection)], client.connection.state == .ready, client.fileSlot == nil else { return }
            client.fileSlot = data
            pumpFileSlot(client)
        }
    }

    /// On `queue`: the slot's part handed to the connection when the link allows (FileFlow.hostMaySend), then
    /// FileHub told there is room.
    private func pumpFileSlot(_ client: Client) {
        guard let data = client.fileSlot else { return }
        if lockGate.withholds(.fileChunk) {
            client.fileSlot = nil
            withheld(.fileChunk, for: ObjectIdentifier(client.connection))
            return
        }
        let since = lastFrameAt.map { ProcessInfo.processInfo.systemUptime - $0 }
        guard client.connection.state == .ready,
              FileFlow.hostMaySend(pendingBytes: client.pendingBytes, needsKeyframe: client.needsKeyframe,
                                   keyframesInFlight: client.keyframesInFlight.count, sinceFrame: since) else { return }
        client.fileSlot = nil
        client.lastSentAt = Date().timeIntervalSince1970
        client.pendingBytes += data.count
        client.connection.send(content: data, completion: .contentProcessed { [weak self, weak client] _ in
            guard let client else { return }
            client.pendingBytes -= data.count
            client.takenThisSecond += data.count
            if !client.route.isRemote {
                client.homePacing.bytesTaken(pendingBytes: client.pendingBytes)
                if client.oldestUnackedFrameAt != nil {
                    client.oldestUnackedFrameAt = (client.inflightFrames <= 0 && client.pendingBytes <= 0)
                        ? nil : Date().timeIntervalSince1970
                }
            }
            if client.fileSlot != nil { self?.pumpFileSlot(client) }
        })
        Stats.shared.bump("file.sent")
        onFileRoom?(client.connection)
    }

    /// A window list in two forms (StreamCoordinator.listMessages; docs/off-console-plan.md): the off-console
    /// view's to each device whose hello said it shows it (`Client.viewsOffConsole`), the plain one, as Sill for
    /// Mac 0.6.0 sends it, to every other. Thread-safe.
    func broadcastList(view: StreamMessage, plain: StreamMessage) {
        let viewData = view.serialized(), plainData = plain.serialized()
        queue.async { [self] in
            for client in clients.values where client.connection.state == .ready {
                send(client.viewsOffConsole ? viewData : plainData, to: client)
            }
        }
    }

    /// Thread-safe; queued before the matching kind 201 answer on the same network queue.
    func setRemoteAudio(_ enabled: Bool, for connection: NWConnection,
                        afterSequence: UInt64 = .max) {
        queue.async { [self] in
            guard let client = clients[ObjectIdentifier(connection)], client.role.isViewer else { return }
            if enabled { client.audioCodec = nil; client.audioEpochSent = nil; updateAudioListeners() }
            client.remoteAudioEnabled = enabled
            client.remoteAudioAfterSequence = enabled ? afterSequence : .max
        }
    }

    /// Revokes every connection and invalidates callbacks from the previous capture stream.
    /// The epoch is returned asynchronously because this method is called on the main actor.
    func resetRemoteAudio(completion: @escaping (UInt64) -> Void) {
        queue.async { [self] in
            remoteAudioEpoch &+= 1
            for client in clients.values {
                client.remoteAudioEnabled = false
                client.remoteAudioAfterSequence = .max
            }
            completion(remoteAudioEpoch)
        }
    }

    /// 끝나면 새 세대를 돌려준다. 받은 쪽이 이 값을 쓰지 않으면 그 뒤에 보내는 소리가 모두 지난 세대로 버려진다.
    func drainRemoteAudio(completion: @escaping (UInt64?) -> Void) {
        resetRemoteAudio { [self] epoch in
            var finished = false
            let finish: (Bool) -> Void = { success in
                guard !finished else { return }
                finished = true
                completion(success ? epoch : nil)
            }
            remoteAudioDrain.notify(queue: queue) { finish(true) }
            queue.asyncAfter(deadline: .now() + 5) { finish(false) }
        }
    }

    /// Only current opt-in clients receive sound. Stale capture callbacks and congested links
    /// are dropped before touching NWConnection's ordered send queue.
    func broadcastRemoteAudio(_ payload: Data, epoch: UInt64, sequence: UInt64) {
        guard !lockGate.withholds(.audio) else { return }
        let data = StreamMessage(kind: .audio, timestamp: Date().timeIntervalSince1970,
                                 isKeyframe: false, payload: payload).serialized()
        queue.async { [self] in
            guard epoch == remoteAudioEpoch, !lockGate.withholds(.audio) else { Stats.shared.bump("raud.stale"); return }
            for client in clients.values where client.remoteAudioEnabled &&
                sequence > client.remoteAudioAfterSequence && client.connection.state == .ready {
                guard client.pendingBytes < 512_000 else { Stats.shared.bump("raud.full"); continue }
                send(data, to: client)
                Stats.shared.bump("raud.sent")
            }
        }
    }

    /// The same to one device (the catalog on connect). Thread-safe.
    func sendList(view: StreamMessage, plain: StreamMessage, to connection: NWConnection) {
        let viewData = view.serialized(), plainData = plain.serialized()
        queue.async { [self] in
            guard let client = clients[ObjectIdentifier(connection)] else {
                print("send: no client for \(connection.endpoint) (\(clients.count) known)")
                return
            }
            send(client.viewsOffConsole ? viewData : plainData, to: client)
        }
    }

    /// A message the gate withheld (LockPolicy): counted, and an icon's or the apps' reported
    /// (`onCatalogWithheld`). On the network queue.
    private func withheld(_ kind: StreamMessageKind, for id: ObjectIdentifier?) {
        Stats.shared.bump("lock.withheld")
        if kind == .appIcon || kind == .appList { onCatalogWithheld?(id) }
    }

    /// Client → host messages share the same framing. Small and rare, so read them one at a time.
    private func receiveLoop(_ client: Client) {
        let c = client.connection
        c.receive(minimumIncompleteLength: StreamMessage.headerLength, maximumLength: StreamMessage.headerLength) { [weak self] data, _, isComplete, error in
            guard let self, self.admissionIsCurrent(client) else { return }
            guard let data, let header = StreamMessage.parseHeader(data) else {
                // EOF or a read error: the client closed (or was killed). Nothing else would notice
                // while no frames are being sent, so cancel here; the state handler prints and forgets it.
                if isComplete || error != nil { c.cancel() }
                return
            }
            client.lastHeardAt = Date().timeIntervalSince1970
            if self.clients[ObjectIdentifier(c)] === client { self.heard(ObjectIdentifier(c)) }
            // A header can announce up to 4 GiB and the read below would wait for all of it. No
            guard client.role.accepts(header.kind) else { c.cancel(); return }
            // client message comes near a megabyte but a clipboard image (12 MiB at most, and only from a
            // connection whose clipboard subscription takes them), so a bigger one is a broken or hostile peer.
            let cap = min(StreamMessage.maxClientPayload(for: header.kind, clipboardImages: client.clipboardImages), header.kind == .clipboard ? StreamMessage.maxClipboardPayload : StreamMessage.clientPayloadLimit(for: header.kind))
            if header.payloadLength > cap {
                print("Closing \(c.endpoint): it announced a \(header.payloadLength)-byte message (the limit is \(cap >> 20) MB).")
                client.endedByMac = .cutOff
                c.cancel()
                return
            }
            let deliver = { (payload: Data) in
                guard self.admissionIsCurrent(client) else { return }
                if header.kind == .keyframeRequest {
                    self.receiveKeyframeRequest(payload, from: client)
                    self.receiveLoop(client)
                    return
                }
                if header.kind == .configuredCraftActionControl {
                    self.receiveConfiguredCraft(payload, from: client)
                    self.receiveLoop(client)
                    return
                }
                if header.kind == .providerCallControl {
                    self.receiveProvider(payload, from: client)
                    self.receiveLoop(client)
                    return
                }
                if header.kind == .forwardingControl {
                    self.receiveForwarding(payload, from: client)
                    self.receiveLoop(client)
                    return
                }
                if header.kind == .microphoneControl || header.kind == .microphoneFrame {
                    if client.route.encrypted, client.route.fingerprint != nil {
                        self.onMicrophoneMessage?(StreamMessage(kind: header.kind, timestamp: header.timestamp,
                            isKeyframe: false, payload: payload), c)
                    }
                    self.receiveLoop(client)
                    return
                }
                // The lock's reading as this message arrived (LockPolicy): the coordinator judges it by the
                // more restrictive of this and the reading when it handles it.
                let arrived = self.lockGate.reading
                if client.revoked {
                    // The Mac no longer serves it (`closeSessions`): until its connection closes, only a
                    // key's or a button's up goes on, which the coordinator posts only if it lets go of
                    // something this device holds down (RevokedInput), and an Apple Pencil's up, cancel or
                    // leave, which it posts only while that device's pen has its tip down or is in range
                    // (PenTablet.stillGoes). No pong, no stats line, no pointer handed to it; the rest of
                    // its input is counted (`in.revoked`).
                    if header.kind == .input, let event = Wire.decode(InputEvent.self, from: payload), RevokedInput.mayLetGo(event) {
                        self.onMessage?(StreamMessage(kind: header.kind, timestamp: header.timestamp, isKeyframe: header.isKeyframe, payload: payload), c, arrived)
                    } else if header.kind == .pen, let pen = Wire.decode(PenInput.self, from: payload)?.checked(),
                              PenTablet.mayLetGo(pen) {
                        self.onMessage?(StreamMessage(kind: header.kind, timestamp: header.timestamp, isKeyframe: header.isKeyframe, payload: payload), c, arrived)
                    } else if header.kind == .input || header.kind == .gesture || header.kind == .pen {
                        Stats.shared.bump("in.revoked")
                    }
                    self.receiveLoop(client)
                    return
                }
                // An Apple Pencil's message (kind 45) is input as kind 8 is: the ticks, the count
                // kind 26's `seen` carries (the device counts both, SessionLink) and the pointer.
                if header.kind == .input || header.kind == .pen {
                    self.lastInputAt = Date().timeIntervalSince1970
                    self.inputHeard(ObjectIdentifier(c))
                    if self.tickTimer == nil { self.updateTicking() }
                    // This device moves the Mac's pointer now. The count and the controller change
                    // in the same queue turn as every sample, so no kind 26 carries the new count
                    // with the old controller (docs/pointer-visibility-plan.md §3.3).
                    client.inputsRead += 1
                    let moves = header.kind == .pen ? PenTablet.movesPointer(payload: payload)
                                                    : PointerControl.movesPointer(payload: payload)
                    self.pointerWatch?.inputArrived(from: ObjectIdentifier(c), movesPointer: moves)
                }
                if header.kind == .ping {
                    // Echo straight back from the network queue: the round trip should measure the
                    // network and nothing else.
                    self.send(StreamMessage(kind: .pong, timestamp: header.timestamp, isKeyframe: false, payload: payload).serialized(), to: client)
                } else if header.kind == .clientStats {
                    // What the device sees, printed here so the latency number is in the Mac's log.
                    // The client reports every second; every other report (~2 s) is enough. The gate
                    // is 1.5 s, not 2, so arrival jitter on a 1 s cadence cannot stretch it to 3 s.
                    // A skipped report's maxima still reach the next line.
                    // Every report goes to `onClientStats` (the app's menu shows it live).
                    if let stats = Wire.decode(ClientStats.self, from: payload) {
                        // The device names itself: one clean line of at most 64 characters, never
                        // its raw text (a newline would forge a log line).
                        let name = SafeText.label(stats.device)
                        client.device = name.isEmpty ? nil : name
                        client.worstFrameAgeSincePrint = max(client.worstFrameAgeSincePrint, stats.frameAgeMaxMs ?? -1)
                        client.frameAgeThisSecond = stats.frameAgeMs >= 0 ? stats.frameAgeMs : nil
                        client.worstRttSincePrint = max(client.worstRttSincePrint, stats.rttMaxMs ?? -1)
                        // The device's own count, added without overflow (ClientStats.lateSince): two
                        // reports of Int.max within a line's 1.5 s trapped here and ended Sill.
                        client.audioLateSincePrint = ClientStats.lateSince(client.audioLateSincePrint, adding: stats.audioLate)
                        let now = CFAbsoluteTimeGetCurrent()
                        if now - client.lastStatsPrint >= 1.5 {
                            client.lastStatsPrint = now
                            let age = Self.medianAndWorst(stats.frameAgeMs, worst: stats.frameAgeMaxMs.map { _ in client.worstFrameAgeSincePrint })
                            let rtt = Self.medianAndWorst(stats.rttMs, worst: stats.rttMaxMs.map { _ in client.worstRttSincePrint })
                            // The Mac's sound, from a device that plays it: how far it trailed the picture
                            // that second, and the packets too late to play since the line before
                            // (docs/audio-plan.md §4.10).
                            var sound = ""
                            if let behind = stats.audioBehindMs, behind >= 0 {
                                sound = ", sound \(behind) ms behind" + (client.audioLateSincePrint > 0 ? ", \(client.audioLateSincePrint) late" : "")
                            }
                            client.audioLateSincePrint = 0
                            print("client \(client.device ?? "\(c.endpoint)"): \(stats.fps) fps, frame age \(age), rtt \(rtt)\(sound)")
                            client.worstFrameAgeSincePrint = -1
                            client.worstRttSincePrint = -1
                        }
                        self.onClientStats?(c, stats)
                        self.publishScreenDemand(renewing: client)
                    }
                } else if header.kind == .hello {
                    // The device's hello: the first of this connection counts, a second is skipped
                    // without a line. Never a refusal here (see `took`).
                    if !client.helloSeen {
                        client.helloSeen = true
                        if let hello = Wire.decode(Hello.self, from: payload) { self.took(hello, from: client) }
                    }
                } else if header.kind == .pairingWanted && client.route.isRemote {
                    // "Show your pairing code" comes only from a device near the Mac: ignored here.
                } else if header.kind == .fileChunk || header.kind == .fileTransfer, let onFile = self.onFileMessage {
                    // Files (FileHub): off this queue at once; the loop reads on unless too much of them waits.
                    let size = payload.count
                    client.filesQueued += size
                    onFile(StreamMessage(kind: header.kind, timestamp: header.timestamp, isKeyframe: header.isKeyframe, payload: payload),
                           c, arrived) { self.fileHandled(client, size) }
                    if client.filesQueued > Self.fileBacklog { client.readPaused = true; return }
                } else {
                    self.onMessage?(StreamMessage(kind: header.kind, timestamp: header.timestamp, isKeyframe: header.isKeyframe, payload: payload, requiresPresentation: client.presentationInput), c, arrived)
                }
                self.receiveLoop(client)
            }
            if header.payloadLength == 0 { deliver(Data()); return }
            self.readPayload(client, length: header.payloadLength, into: nil, deliver: deliver)
        }
    }

    /// The most of a client's payload one read asks for: every message but a clipboard image is one read,
    /// as before; an image's is many, each a sign of life.
    static let payloadPiece = 256 * 1024

    /// A message's payload that grows over reads (`readPayload`).
    private final class PayloadBuffer {
        var data = Data()
        init(capacity: Int) { data.reserveCapacity(capacity) }
    }

    /// On `queue`: the payload of a message from `client`, `length` bytes, in reads of at most
    /// `payloadPiece`, then `deliver`. Each read is a sign of life as a header is (`lastHeardAt`, `heard`):
    /// read whole, an image of 11 MB from a device on a slow uplink was one read of more than 8 s while
    /// its pings waited behind it, and the remote door dropped the device as silent in the middle of its
    /// Paste (#300's D3). The device reads the Mac's messages the same way (MessageReader). The end or an
    /// error in the middle of a payload closes the connection, as between messages.
    private func readPayload(_ client: Client, length: Int, into buffer: PayloadBuffer?, deliver: @escaping (Data) -> Void) {
        let c = client.connection
        let want = min(length - (buffer?.data.count ?? 0), Self.payloadPiece)
        c.receive(minimumIncompleteLength: want, maximumLength: want) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            guard let data, !data.isEmpty else {
                if isComplete || error != nil { c.cancel() }
                return
            }
            // The whole payload in one read (every message but an image): delivered as it came, no copy.
            if buffer == nil, data.count == length { deliver(data); return }
            client.lastHeardAt = Date().timeIntervalSince1970
            if self.clients[ObjectIdentifier(c)] === client { self.heard(ObjectIdentifier(c)) }
            let into = buffer ?? PayloadBuffer(capacity: length)
            into.data.append(data)
            if into.data.count >= length {
                let payload = into.data
                into.data = Data()
                deliver(payload)
            } else if isComplete || error != nil {
                c.cancel()
            } else {
                self.readPayload(client, length: length, into: into, deliver: deliver)
            }
        }
    }

    /// FileHub dealt with `size` bytes of `client`'s files: a loop waiting for it reads on once half the
    /// backlog is left. Any queue.
    private func fileHandled(_ client: Client, _ size: Int) {
        queue.async { [self] in
            client.filesQueued -= size
            guard client.readPaused, client.filesQueued <= Self.fileBacklog / 2 else { return }
            client.readPaused = false
            if clients[ObjectIdentifier(client.connection)] === client { receiveLoop(client) }
        }
    }

    private func receiveForwarding(_ payload: Data, from client: Client) {
        let connection = client.connection
        guard clients[ObjectIdentifier(connection)] === client, connection.state == .ready,
              client.route.encrypted && client.route.pairedName != nil, client.forwardingExchange == nil,
              payload.count <= StreamMessage.clientPayloadLimit(for: .forwardingControl),
              (try? LocalAudioRelayJSON.validate(payload)) != nil,
              let control = Wire.decode(AudioForwardingControl.self, from: payload),
              control.operation == .observe || client.forwardingObserved,
              let onForwardingControl else { client.connection.cancel(); return }
        let exchange = ForwardingExchange(control: control)
        client.forwardingExchange = exchange
        if client.role == .awaitingHello { client.role = .controlOnly }
        let role: AudioForwardingCatalog.Role = client.role.isViewer ? .viewer : .controlOnly
        onForwardingControl(exchange, connection, client.route, role)
        queue.asyncAfter(deadline: .now() + 10) { [weak self, weak client] in
            guard let self, let client, self.clients[ObjectIdentifier(connection)] === client,
                  client.forwardingExchange?.ticket == exchange.ticket else { return }
            exchange.invalidate()
            client.connection.cancel()
        }
    }

    /// The sound relay has no answer for a connection that is still who it was: an observe goes unanswered and the
    /// picture stays (the device gives up on its sound alone). Anything else ends the connection, as a refusal does.
    func forwardingUnavailable(to connection: NWConnection, ticket: UUID) {
        queue.async { [self] in
            guard let client = clients[ObjectIdentifier(connection)],
                  let exchange = client.forwardingExchange, exchange.ticket == ticket else { return }
            guard connection.state == .ready, client.route.encrypted && client.route.pairedName != nil,
                  exchange.isCurrent, exchange.control.operation == .observe else {
                client.connection.cancel(); return
            }
            client.forwardingExchange = nil
            exchange.invalidate()
        }
    }

    func sendForwardingState(_ state: AudioForwardingState?, to connection: NWConnection, ticket: UUID) {
        let replyQueuedAt = DispatchTime.now().uptimeNanoseconds
        queue.async { [self] in
            guard let client = clients[ObjectIdentifier(connection)],
                  let exchange = client.forwardingExchange, exchange.ticket == ticket else { return }
            let now = DispatchTime.now().uptimeNanoseconds
            let elapsedMs = Double(now >= exchange.startedAt ? now - exchange.startedAt : 0) / 1_000_000
            let current = exchange.isCurrent
            if forwardingTracesRemaining > 0, state == nil || !current || elapsedMs >= 250 {
                forwardingTracesRemaining -= 1
                HostLog.shared.append("audio.trace forwardingReply request=\(exchange.control.requestID) operation=\(exchange.control.operation.rawValue) elapsedMs=\(elapsedMs) responsePresent=\(state != nil) current=\(current) \(exchange.timingFields(replyQueuedAt: replyQueuedAt, endedAt: now))")
            }
            guard connection.state == .ready, client.route.encrypted && client.route.pairedName != nil, exchange.isCurrent, let state,
                  state.requestID == exchange.control.requestID, state.operation == exchange.control.operation,
                  state.catalog == nil || state.catalog?.role == (client.role.isViewer ? .viewer : .controlOnly) else {
                client.connection.cancel(); return
            }
            let payload = Wire.encode(state)
            guard !payload.isEmpty, payload.count <= StreamMessage.hostPayloadLimit(for: .forwardingState) else {
                client.connection.cancel(); return
            }
            client.forwardingExchange = nil
            exchange.invalidate()
            if state.operation == .observe { client.forwardingObserved = true }
            send(StreamMessage(kind: .forwardingState, timestamp: Date().timeIntervalSince1970,
                               isKeyframe: false, payload: payload).serialized(), to: client)
        }
    }

    private func receiveProvider(_ payload: Data, from client: Client) {
        let connection = client.connection
        guard clients[ObjectIdentifier(connection)] === client, connection.state == .ready,
              client.role.isViewer, client.route.encrypted, client.route.pairedName != nil,
              client.forwardingObserved, client.providerExchange == nil,
              payload.count <= StreamMessage.clientPayloadLimit(for: .providerCallControl),
              (try? LocalAudioRelayJSON.validate(payload)) != nil,
              let control = Wire.decode(ProviderCallControl.self, from: payload), let onProviderControl else {
            connection.cancel(); return
        }
        let exchange = ProviderExchange(control: control)
        client.providerExchange = exchange
        onProviderControl(exchange, connection, client.route)
        queue.asyncAfter(deadline: .now() + 10) { [weak self, weak client] in
            guard let self, let client, self.clients[ObjectIdentifier(connection)] === client,
                  client.providerExchange?.ticket == exchange.ticket else { return }
            exchange.invalidate()
            connection.cancel()
        }
    }

    func sendProviderState(_ state: ProviderCallState?, to connection: NWConnection, ticket: UUID) {
        queue.async { [self] in
            guard let client = clients[ObjectIdentifier(connection)],
                  let exchange = client.providerExchange, exchange.ticket == ticket else { return }
            guard connection.state == .ready, client.role.isViewer, client.route.encrypted,
                  client.route.pairedName != nil, exchange.isCurrent, let state,
                  state.result.requestId == exchange.control.request.requestId,
                  state.requestDigest == exchange.control.request.digest else { connection.cancel(); return }
            let payload = Wire.encode(state)
            guard !payload.isEmpty, payload.count <= StreamMessage.hostPayloadLimit(for: .providerCallState) else {
                connection.cancel(); return
            }
            client.providerExchange = nil
            exchange.invalidate()
            send(StreamMessage(kind: .providerCallState, timestamp: Date().timeIntervalSince1970,
                               isKeyframe: false, payload: payload).serialized(), to: client)
        }
    }

    @MainActor
    func withConfiguredCraftWrite(to connection: NWConnection, ticket: UUID,
                                  deviceId: AudioForwardingDeviceID, inactive: SentryState?,
                                  requiresInactive: Bool, requiresProtected: Bool = false,
                                  _ write: () throws -> Void) rethrows -> Bool {
        try queue.sync {
            guard let client = clients[ObjectIdentifier(connection)], client.connection === connection,
                  admissionIsCurrent(client), connection.state == .ready, client.role.isViewer,
                  client.route.encrypted, client.route.pairedName != nil,
                  let fingerprint = client.route.fingerprint, AudioForwardingDeviceID(fingerprint: fingerprint) == deviceId,
                  let exchange = client.configuredCraftExchange, exchange.ticket == ticket, exchange.isCurrent else { return false }
            if requiresProtected {
                guard !requiresInactive, let inactive else { return false }
                return try sentryAdmission.withPreparedHostCraftWrite(for: ObjectIdentifier(connection),
                    deviceID: deviceId.hex, expected: inactive, write)
            }
            if requiresInactive {
                guard let inactive else { return false }
                return try sentryAdmission.withInactiveCraftWrite(for: ObjectIdentifier(connection), expected: inactive, write)
            }
            try write()
            return true
        }
    }

    private func receiveConfiguredCraft(_ payload: Data, from client: Client) {
        let connection = client.connection
        guard clients[ObjectIdentifier(connection)] === client, admissionIsCurrent(client),
              connection.state == .ready, client.role.isViewer, client.route.encrypted,
              client.route.pairedName != nil, client.route.fingerprint != nil, client.configuredCraftExchange == nil,
              let control = try? ConfiguredCraftActionControl.decode(payload), let onConfiguredCraftControl else {
            connection.cancel(); return
        }
        let exchange = ConfiguredCraftExchange(control: control)
        client.configuredCraftExchange = exchange
        onConfiguredCraftControl(exchange, connection, client.route)
        queue.asyncAfter(deadline: .now() + 10) { [weak self, weak client] in
            guard let self, let client, self.clients[ObjectIdentifier(connection)] === client,
                  client.configuredCraftExchange?.ticket == exchange.ticket else { return }
            exchange.invalidate(); connection.cancel()
        }
    }

    func sendConfiguredCraftState(_ state: ConfiguredCraftActionState?, to connection: NWConnection, ticket: UUID) {
        queue.async { [self] in
            guard let client = clients[ObjectIdentifier(connection)],
                  let exchange = client.configuredCraftExchange, exchange.ticket == ticket else { return }
            guard admissionIsCurrent(client), connection.state == .ready, client.role.isViewer,
                  client.route.encrypted, client.route.pairedName != nil, exchange.isCurrent,
                  let state, state.matches(exchange.control),
                  let fingerprint = client.route.fingerprint,
                  AudioForwardingDeviceID(fingerprint: fingerprint) == state.deviceId else {
                exchange.invalidate(); connection.cancel(); return
            }
            let payload = Wire.encode(state)
            guard !payload.isEmpty, payload.count <= StreamMessage.hostPayloadLimit(for: .configuredCraftActionState) else {
                exchange.invalidate(); connection.cancel(); return
            }
            client.configuredCraftExchange = nil
            exchange.invalidate()
            send(StreamMessage(kind: .configuredCraftActionState, timestamp: Date().timeIntervalSince1970,
                               isKeyframe: false, payload: payload).serialized(), to: client)
        }
    }

    private func replayCatalog(to client: Client) {
        guard let admission = client.catalogAdmission else { return }
        admission.publish {
            guard var message = client.latestCatalog else { return }
            if let grant = client.microphoneCatalogGrant,
               case .committed(let epoch) = currentVideoAdmission(for: client), epoch.id == grant.scope.videoEpoch,
               client.route.encrypted, client.route.fingerprint == grant.fingerprint,
               grant.whileValid(at: DispatchTime.now().uptimeNanoseconds, { send(message.serialized(), to: client) }) {
                return
            }
            if var list = Wire.decode(WindowList.self, from: message.payload), list.microphone != nil {
                list.microphone = nil
                message.payload = Wire.encode(list)
            }
            client.microphoneCatalogGrant = nil
            client.latestCatalog = message
            send(message.serialized(), to: client)
        }
    }

    func sendMicrophoneCatalog(_ message: StreamMessage, to connection: NWConnection, grant: HostLocalOwnerGrant, admission: SourcePublicationAdmission) {
        let data = message.serialized()
        queue.async { [self] in
            admission.publish {
                guard let client = clients[ObjectIdentifier(connection)], client.role.isViewer,
                      client.route.encrypted, client.route.fingerprint == grant.fingerprint,
                      client.connection === connection, client.videoLane != .unassigned,
                      currentVideoAdmission(for: client).current?.id == grant.scope.videoEpoch,
                      client.videoLane != .peer || (client.peerVideo.publication === admission && catalogMatches(message, client: client)),
                      client.connection.state == .ready else { return }
                _ = grant.whileValid(at: DispatchTime.now().uptimeNanoseconds) {
                    client.catalogSent = true
                    client.latestCatalog = message
                    client.catalogAdmission = admission
                    client.microphoneCatalogGrant = grant
                    send(data, to: client)
                }
            }
        }
    }

    func sendMicrophone(_ message: StreamMessage, to connection: NWConnection, render: MicrophoneRenderBuffer?) {
        microphoneReplies.offer(message, connection: connection, render: render, queue: queue) { [weak self] message, connection, render in
            guard let self, let client = self.clients[ObjectIdentifier(connection)],
                  client.route.encrypted, client.route.fingerprint != nil, connection.state == .ready else { return }
            if let render {
                let state = Wire.decode(MicrophoneState.self, from: message.payload)
                let trace = self.microphoneReplies.takeDeliveryTrace()
                let request = state?.requestID.uuidString ?? "unknown"
                let grant = state?.grantID?.uuidString ?? "unknown"
                guard client.pendingBytes < 64_000 else {
                    if trace { print("mic.trace activeDelivery request=\(request) grant=\(grant) pendingBytes=\(client.pendingBytes) action=drop renderOpen=\(render.isOpen) renderAdmitted=\(render.isAdmitted) sendEnabled=notCalled") }
                    return
                }
                let enabled = render.sendEnabled(message.serialized(), to: connection)
                if trace { print("mic.trace activeDelivery request=\(request) grant=\(grant) pendingBytes=\(client.pendingBytes) action=send renderOpen=\(render.isOpen) renderAdmitted=\(render.isAdmitted) sendEnabled=\(enabled)") }
            } else { self.send(message.serialized(), to: client) }
        }
    }

    /// One number of a client stats line. A current client reports each second's median and max:
    /// "7/80 ms" is the last second's median over the worst since the previous line, "–" a second
    /// without a sample (no frame arrived, no pong came back), "–/80 ms" such a second after one
    /// that had samples. An older client sends one sample and no max (`worst` nil): "7 ms", as the
    /// line always read.
    private static func medianAndWorst(_ median: Int, worst: Int?) -> String {
        guard let worst else { return "\(median) ms" }
        if median < 0 { return worst < 0 ? "–" : "–/\(worst) ms" }
        return "\(median)/\(max(worst, median)) ms"
    }

    /// Thread-safe: hops onto the network queue.
    func broadcast(_ message: StreamMessage, epoch: UUID? = nil, picture: LockPolicy.Picture? = nil) {
        guard message.kind != .windowList,
              message.kind != .epochFrame, message.kind != .epochParameterSets, message.kind != .macPointer else { return }
        queue.async { [self] in
            if lockGate.withholds(message.kind, picture: picture) { withheld(message.kind, for: nil); return }
            let media = Self.isVideo(message.kind)
            if media, !videoAdmission.admits(epoch) { return }
            let data = media ? PresentationMedia.serialize(message, epoch: epoch!) : message.serialized()
            if message.kind == .parameterSets { lastParameterSets = data }
            let now = Date().timeIntervalSince1970
            let uptime = ProcessInfo.processInfo.systemUptime
            // At home, as each frame comes: whether another home client is still taking a keyframe, and
            // how many keep up (HomePacing.calm), read before any of them is paced for this frame.
            var otherHomeInFlight = false
            var calmHome = 0
            if message.kind == .frame {
                for c in clients.values where !c.route.isRemote && c.connection.state == .ready && !c.evicted {
                    if c.homePacing.keyframesInFlight > 0 { otherHomeInFlight = true }
                    if c.homePacing.calm(now: uptime) { calmHome += 1 }
                }
                if message.isKeyframe {
                    lastKeyframeAt = now
                    homeKeyframeRequests.recordKeyframe(now: uptime)
                }
            }
            var homeAsked = false
            var wantKeyframe = false
            for client in clients.values where client.role.isViewer && client.catalogSent && client.connection.state == .ready {
                if media {
                    guard client.videoLane == .legacy else { continue }
                    if deliverVideo(message, data: data, to: client, picture: picture) { wantKeyframe = true }
                } else { send(data, to: client) }
            }
            if wantKeyframe { onKeyframeNeeded?() }
        }
    }

    private static func isVideo(_ kind: StreamMessageKind) -> Bool {
        kind == .frame || kind == .parameterSets || kind == .epochFrame || kind == .epochParameterSets
    }

    /// On the network queue. Returns whether this encoder needs a new keyframe.
    private func deliverVideo(_ message: StreamMessage, data: Data, to client: Client, picture: LockPolicy.Picture? = nil) -> Bool {
        let now = Date().timeIntervalSince1970
        let uptime = ProcessInfo.processInfo.systemUptime
        if message.kind == .parameterSets { return false }
        guard message.kind == .frame else { send(data, to: client); return false }
        if client.videoLane == .legacy,
           lockGate.withholds(.frame, picture: picture, viewsOffConsole: client.viewsOffConsole && picture != nil) { return false }
        guard !evicts(client, now: now, uptime: uptime) else { return false }
        if client.imageBusy { client.needsKeyframe = true; return false }
        if client.route.isRemote { return paceRemote(client, message: message, data: data) }
        let sets = client.videoLane == .peer ? client.peerVideo.lastParameterSets : lastParameterSets
        let mayAsk = client.homeRequests.due(now: uptime, otherHomeKeyframeInFlight: false,
                                              besideCalm: false, oneOff: client.homePacing.asksSoon)
        switch client.homePacing.decide(isKeyframe: message.isKeyframe, hasParameterSets: sets != nil,
            needsKeyframe: &client.needsKeyframe, awaitingFirstKeyframe: &client.awaitingFirstKeyframe,
            inflight: client.inflight, inflightFrames: client.inflightFrames, pendingBytes: client.pendingBytes,
            mayAskKeyframe: mayAsk, now: uptime, lateWait: client.frameTimes.lateWait(now: uptime)) {
        case .waitKey(let countWithheld, let askKeyframe):
            Stats.shared.bump("net.waitKey")
            if countWithheld {
                client.withheldThisSecond += 1
                if client.pendingBytes > 0, client.oldestUnackedFrameAt == nil { client.oldestUnackedFrameAt = now }
            }
            if askKeyframe { client.homeRequests.recordRequest(now: uptime); client.homePacing.requested() }
            return askKeyframe
        case .drop:
            Stats.shared.bump("net.dropped")
            client.withheldThisSecond += 1
            if client.pendingBytes > 0, client.oldestUnackedFrameAt == nil { client.oldestUnackedFrameAt = now }
        case .send(let sendParameterSets):
            if sendParameterSets, let sets { send(sets, to: client, now: now) }
            Stats.shared.bump("net.sent")
            client.sentThisSecond += 1
            send(data, to: client, isFrame: true, isKeyframe: message.isKeyframe, now: now)
        }
        return false
    }

    // MARK: The clipboard's images (kind 32; HostClipboard, docs/clipboard-plan.md "Generation 2")
    //
    // An image copied on the Mac (or sent by another device) is one message of up to 11 MB of JSON, and
    // nothing else reaches the device while it crosses. Sent like any message it held every frame behind
    // it, and the device was dropped as not draining, at home within 4 s (#300's D4). So it goes on a path
    // of its own, as the sound's: never counted in `inflight`, `inflightFrames` or the drain eviction, its
    // bytes counted in `pendingBytes` and, once taken, `takenThisSecond`, so the link judge and remote
    // pacing see the link carry it. It waits for the connection to be idle
    // (ClipboardPolicy.hostMaySendImage); from the moment it waits until it has been taken, the device's
    // frames are withheld (not counted against its link: the picture waits for the image, as for a first
    // keyframe), and a keyframe brings the picture back after. Only the newest image waits: a newer copy
    // replaces one not yet started. Meanwhile the home drain eviction never meets a device that has gone,
    // so the sweep drops one of either door that has been silent (`dropsSilentWhileImage`).

    /// Whether `connection`'s clipboard subscription takes images while the Mac's Include images is on
    /// (HostClipboard): its kind 32 may then be up to 12 MiB. Thread-safe.
    func setClipboardImages(_ connection: NWConnection, _ on: Bool) {
        let id = ObjectIdentifier(connection)
        queue.async { [self] in clients[id]?.clipboardImages = on }
    }

    /// A clipboard image (a whole kind 32) to each of `connections`, on the path above: withheld from all
    /// while the Mac reads locked (LockPolicy), as `send(each:)` withholds a kind 32. Thread-safe.
    func sendClipboardImage(_ message: StreamMessage, to connections: [NWConnection]) {
        let data = message.serialized()
        let ids = connections.map(ObjectIdentifier.init)
        queue.async { [self] in
            for id in ids {
                guard let client = clients[id], client.connection.state == .ready else { continue }
                if lockGate.withholds(.clipboard) { withheld(.clipboard, for: id); continue }
                if !client.imageBusy { client.imageSince = Date().timeIntervalSince1970 }
                client.pendingImage = data
                client.needsKeyframe = true      // its frames wait from now on (`imageBusy`)
                pumpImage(client)
            }
        }
    }

    /// On `queue`: starts `client`'s waiting image once its connection is idle (ClipboardPolicy
    /// .hostMaySendImage) and none crosses; once that one is taken, the picture's keyframe is asked for
    /// (at once at home; away as remote pacing asks, `keyframeWanted`) and the next waiting image, if any,
    /// is looked at. Called when one is queued, after every message the connection takes, and by the sweep.
    private func pumpImage(_ client: Client) {
        guard client.imageBytesInFlight == 0, let data = client.pendingImage else { return }
        guard ClipboardPolicy.hostMaySendImage(pendingBytes: client.pendingBytes, keyframesInFlight: client.keyframesInFlight.count) else { return }
        client.pendingImage = nil
        let id = ObjectIdentifier(client.connection)
        // Locked since it was queued: dropped, as the gate drops every kind 32 then.
        if lockGate.withholds(.clipboard) {
            withheld(.clipboard, for: id)
            imageCrossed(client)
            return
        }
        client.imageBytesInFlight = data.count
        client.pendingBytes += data.count
        client.lastSentAt = Date().timeIntervalSince1970
        client.connection.send(content: data, completion: .contentProcessed { [weak self, weak client] _ in
            guard let self, let client else { return }
            client.imageBytesInFlight = 0
            client.pendingBytes -= data.count
            client.takenThisSecond += data.count
            if !client.route.isRemote {
                client.homePacing.bytesTaken(pendingBytes: client.pendingBytes)
                if client.oldestUnackedFrameAt != nil {
                    client.oldestUnackedFrameAt = (client.inflightFrames <= 0 && client.pendingBytes <= 0)
                        ? nil : Date().timeIntervalSince1970
                }
            }
            self.imageCrossed(client)
        })
        Stats.shared.bump("clip.sent")
    }

    /// On `queue`: `client`'s image has crossed (or was dropped): the next one if one waits, else its picture
    /// back through a keyframe.
    private func imageCrossed(_ client: Client) {
        if client.pendingImage != nil {
            // Progress: the next one is timed from now, so images copied one after another never add up to a
            // stall (`imageStalls`).
            client.imageSince = Date().timeIntervalSince1970
            pumpImage(client)
            return
        }
        guard !client.imageBusy, clients[ObjectIdentifier(client.connection)] === client else { return }
        client.imageSince = nil
        client.needsKeyframe = true
        if client.route.isRemote {
            client.keyframeWanted = true     // asked for when its queue is idle and one is due (`paceRemote`, `sweep`)
        } else {
            onKeyframeNeeded?()
        }
    }

    // MARK: The Mac's sound (kind 43; docs/audio-plan.md §4.6)
    //
    // A send path of its own, as the tick and kind 26 have: never counted in `inflight`,
    // `inflightFrames` or the drain eviction, which stay the picture's, so a hundred small messages a
    // second never make the picture drop a frame at home. Its bytes count in `pendingBytes` and, once
    // taken, in `takenThisSecond`, as every message's do, because the link carries them: each
    // client's link judge sees them (what waits, what the link carried), and away from home the
    // budget, the slack, the hold behind a keyframe and the idle mark see them too. `paceRemote`
    // decides for frames only, so it drops frames and never the sound, and never touches
    // `keyframesInFlight` or `backlogFloor` for it (the floor follows `pendingBytes` down by itself).
    // Each message sets `lastSentAt`, so a TLS client (every remote one, and a TLS home one) skips its
    // tick while sound flows (the sound keeps the radio awake instead). Only a cap on what a device
    // has not taken (`audioCap`) skips a packet: a stalled link's safety valve, not pacing.

    /// Sound messages a device may leave untaken before a packet is skipped (`aud.drop`). At home a
    /// second: the picture never queues there (the delta-drop rule), so a longer queue of sound is a
    /// link that no longer carries it. Away as long as the drain backstop (`Backlog.remoteDeadAfter`, 15 s):
    /// remote pacing lets the picture's own queue hold a keyframe, the hold behind it and the budget,
    /// which on a link that cannot carry the stream is seconds of it (the harness: 2.8 s behind at 8
    /// Mbit/s and 5 s at 4 with 1.5 MB keyframes, where 3 s of sound skipped a fifth of its packets at
    /// 4), and the sound waits with the picture rather than be cut; past that the device is dropped
    /// anyway. 100 messages a second, about 190 bytes each.
    static let audioCapHome = 100
    static let audioCapRemote = 1500

    /// On `queue`: a replacement connection can keep the count but changes the audience.
    private func updateAudioListeners() {
        let ids = Set(clients.compactMap { id, client in client.audioCodec == AudioCodec.aacELD ? id : nil })
        guard ids != audioListeners else { return }
        let oldCount = audioListeners.count
        audioListeners = ids
        if ids.count != oldCount { onAudioListenersChanged?(ids.count) }
        onAudioPeersChanged?(ids)
    }

    func setAudioRoute(_ route: UUID?, recipients: [ObjectIdentifier: UUID]) {
        queue.async { [self] in
            audioRoute = route
            audioRecipients = recipients
            audioFormat = nil
        }
    }

    /// The format message of a new epoch (a whole kind 43): kept, and sent to each device before its
    /// first packet of that epoch, never skipped. Thread-safe.
    func broadcastAudio(format: Data, epoch: Int, route: UUID? = nil) {
        queue.async { [self] in
            guard route == audioRoute else { return }
            audioFormat = (epoch, format)
            for client in clients.values { client.audioEpochSent = nil }
        }
    }

    /// One packets message (a whole kind 43) of `epoch`, to every ready device that plays the sound:
    /// the epoch's format first to a device that has not had it, then the packet, unless the device
    /// has `audioCap` messages untaken. None while the Mac reads locked (LockPolicy). Thread-safe.
    func broadcastAudio(packets: Data, epoch: Int, route: UUID? = nil) {
        queue.async { [self] in
            guard route == audioRoute, let format = audioFormat, format.epoch == epoch else { return }
            if lockGate.withholds(.upstreamAudio) { withheld(.upstreamAudio, for: nil); return }
            for (id, client) in clients where client.audioCodec == AudioCodec.aacELD &&
                !client.remoteAudioEnabled && client.connection.state == .ready {
                if client.videoLane == .peer {
                    guard let video = audioRecipients[id], client.peerVideo.streaming,
                          client.peerVideo.admission.admits(video),
                          !lockGate.withholdsPeerVideo(client.peerVideo.capture, viewsOffConsole: client.viewsOffConsole) else { continue }
                    client.peerVideo.publication?.publish {
                        sendAudioPackets(packets, format: format, to: client)
                    }
                } else if route == nil {
                    sendAudioPackets(packets, format: format, to: client)
                }
            }
        }
    }

    private func sendAudioPackets(_ packets: Data, format: (epoch: Int, data: Data), to client: Client) {
        if client.audioEpochSent != format.epoch {
            sendAudio(format.data, to: client)
            client.audioEpochSent = format.epoch
        }
        if client.audioUnsent >= (client.route.isRemote ? Self.audioCapRemote : Self.audioCapHome) {
            Stats.shared.bump("aud.drop")
            return
        }
        sendAudio(packets, to: client)
    }

    /// On `queue`: one sound message to one device, counted as the section above says; nothing to one
    /// that was dropped (`evicts`).
    private func sendAudio(_ data: Data, to client: Client) {
        guard !client.evicted, !client.revoked, admissionIsCurrent(client) else { return }
        let remote = client.route.isRemote
        client.audioUnsent += 1
        client.lastSentAt = Date().timeIntervalSince1970
        if client.pendingBytes == 0 { client.lastProgressAt = client.lastSentAt }
        client.pendingBytes += data.count
        remoteAudioDrain.enter()
        client.connection.send(content: data, completion: .contentProcessed { [remoteAudioDrain, weak self, weak client] error in
            remoteAudioDrain.leave()
            guard let client else { return }
            client.audioUnsent -= 1
            if error == nil { client.lastProgressAt = Date().timeIntervalSince1970 } else { client.sendFailed = true }
            client.pendingBytes -= data.count
            client.takenThisSecond += data.count
            if client.pendingImage != nil { self?.pumpImage(client) }
            if client.fileSlot != nil { self?.pumpFileSlot(client) }
            if !remote {
                client.homePacing.bytesTaken(pendingBytes: client.pendingBytes)
                if client.oldestUnackedFrameAt != nil {
                    client.oldestUnackedFrameAt = (client.inflightFrames <= 0 && client.pendingBytes <= 0)
                        ? nil : Date().timeIntervalSince1970
                }
            }
        })
        Stats.shared.bump("aud.sent")
    }

    /// Remote clients' frames (home clients keep the rule above byte for byte). What is queued is
    /// counted in bytes the connection has not taken yet (`pendingBytes`), never in messages
    /// (docs/remote-bundle-plan.md §3):
    /// - Behind a keyframe the connection is still taking, frames go out up to `remoteHoldCap`:
    ///   every delta references that keyframe, so dropping them for its sake wasted it and looped
    ///   (drop, a keyframe 2 s later, the next delta dropped behind it: 2026-09-25, 0–3 fps and
    ///   rtt up to 12 s at 150 Mbps on a phone's hotspot). What counts against the cap is what
    ///   waits beyond every keyframe still being taken: a restarted stream's first keyframe goes
    ///   out at once, behind the old stream's if that one is still crossing, and its deltas
    ///   reference it alone.
    /// - Otherwise a frame is dropped only when the backlog exceeds both `remoteBacklogBudget` and
    ///   what the last keyframe left behind it (`backlogFloor`, following the backlog down) plus
    ///   `remoteBacklogSlack`: a backlog that shrinks is a link catching up, one that grows is a
    ///   stream the link cannot carry.
    /// - A client that lost a frame asks for a keyframe only once the connection has taken
    ///   everything but control messages (`remoteIdleBytes`), so the keyframe leads the queue
    ///   instead of queueing behind the backlog that caused the drop; at most every
    ///   `remoteKeyframeSpacing` for all remote clients together (later beside a home client:
    ///   `remoteKeyframeDue`). It asks when a later frame comes, or, once the window has gone
    ///   still and none does, at the sweep (`sweep`).
    /// - The keyframe it waits for goes out when the backlog fits the budget, or at once when it
    ///   has had none since it was admitted or the stream changed (the first keyframe).
    /// Returns whether to ask for one now. On `queue`. No new Stats key: skipped frames count as
    /// net.waitKey, dropped ones as net.dropped, sent ones as net.sent.
    private func paceRemote(_ client: Client, message: StreamMessage, data: Data) -> Bool {
        var ask = false
        // Sized to the running stream and what this link carried (RateGovernor.pacing, H8).
        let pacing = RateGovernor.pacing(client.peerVideo.tabletRate?.plan ?? ratePlan, carriedKbps: client.judge.carriedKbps)
        client.backlogFloor = min(client.backlogFloor, client.pendingBytes)
        if client.needsKeyframe {
            guard message.isKeyframe else {
                Stats.shared.bump("net.waitKey")
                if !client.awaitingFirstKeyframe { client.withheldThisSecond += 1 }
                let now = Date().timeIntervalSince1970
                if client.keyframeWanted, client.pendingBytes <= Self.remoteIdleBytes, remoteKeyframeDue(now, for: client) {
                    noteKeyframeRequest(now, for: client)
                    client.keyframeWanted = false
                    ask = true
                }
                return ask
            }
            let sets = client.videoLane == .peer ? client.peerVideo.lastParameterSets : lastParameterSets
            guard client.awaitingFirstKeyframe || client.pendingBytes <= pacing.backlog, let ps = sets else {
                // Its queue is still full: this keyframe is lost to it too. Ask again once it has
                // drained (within the spacing) rather than wait for the encoder's own periodic one.
                Stats.shared.bump("net.waitKey")
                client.withheldThisSecond += 1
                client.keyframeWanted = true
                return false
            }
            send(ps, to: client)
            client.needsKeyframe = false
            client.awaitingFirstKeyframe = false
        } else {
            let tooMuch: Bool
            if !client.keyframesInFlight.isEmpty {
                tooMuch = client.pendingBytes - client.keyframeBytesInFlight > pacing.hold
            } else {
                tooMuch = client.pendingBytes > max(pacing.backlog, client.backlogFloor + pacing.slack)
            }
            if tooMuch {
                Stats.shared.bump("net.dropped")
                client.withheldThisSecond += 1
                client.needsKeyframe = true
                client.keyframeWanted = true
                return false
            }
        }
        Stats.shared.bump("net.sent")
        client.sentThisSecond += 1
        send(data, to: client, isFrame: true, isKeyframe: message.isKeyframe)
        return false
    }

    // The backlog, slack and hold of a remote client's queue: RateGovernor.pacing, sized to the
    // running stream since H8 (the fixed 256, 128 and 512 KB before it are its floor).
    /// A queue this short holds nothing but control messages (pongs, a settings reply): a
    /// keyframe asked for now leads it.
    static let remoteIdleBytes = 16 * 1024

    /// Spacing across home clients for recovery keyframe requests (`HomePacing.Requests`).
    private var homeKeyframeRequests = HomePacing.Requests()
    /// When a keyframe was last asked for on behalf of a remote client.
    private var lastRemoteKeyframeRequest: TimeInterval = 0
    /// When the last keyframe went out, of any kind (the encoder's own, or one asked for).
    private var lastKeyframeAt: TimeInterval = 0
    static let remoteKeyframeSpacing: TimeInterval = 2
    /// The encoder's own keyframe interval: HEVCEncoder's `fps * 4` frames.
    static let remoteKeyframeSpacingBesideHome: TimeInterval = 4

    /// Whether a keyframe may be asked for on a remote client's behalf now: alone, 2 s after the
    /// last such request. It is encoded once and goes to every client, though, so while a home
    /// client is connected the request also waits until 4 s have passed since the last keyframe of
    /// any kind. The encoder's own is due by then, so a slow remote link gives a device on the LAN
    /// no more keyframes than the encoder's interval would, where each one showed as a 50–100 ms
    /// hitch (the trackpad stutter's cause 2); it only brings one forward when frames come slower
    /// than the stream's rate. The remote device waits longer after a drop in exchange. On `queue`.
    private func remoteKeyframeDue(_ now: TimeInterval) -> Bool {
        guard clients.values.contains(where: { $0.videoLane == .legacy && !$0.route.isRemote }) else {
            return now - lastRemoteKeyframeRequest >= Self.remoteKeyframeSpacing
        }
        return now - lastRemoteKeyframeRequest >= Self.remoteKeyframeSpacingBesideHome
            && now - lastKeyframeAt >= Self.remoteKeyframeSpacingBesideHome
    }

    /// On `queue`: drops `client` when it is too far behind or no longer reading (Backlog.eviction: the
    /// ceiling, 64 MiB queued or its oldest frame waiting 10 s at home and 30 s away, and the drain
    /// backstop on the one drain clock, `oldestUnackedFrameAt`): once, with one line, its connection
    /// cancelled (its state handler then forgets it, "Client left", and the device reconnects as from
    /// any drop), and nothing more queued for it meanwhile (`evicted`). Looked at before every frame
    /// (`broadcast`) and at the sweep. Until 2026-11-29 only the drain backstop dropped a client, only
    /// as a frame was sent to it, and it printed its line and cancelled again at every frame and sweep
    /// until the cancel was through: 258 lines in 4 s for a reporter's five connections with 12 GB
    /// queued (issue #359). `now` by the date, `uptime` the frames' clock. True when it is dropped, now
    /// or before.
    private func evicts(_ client: Client, now: TimeInterval, uptime: TimeInterval) -> Bool {
        guard !client.evicted else { return true }
        guard let why = Backlog.eviction(away: client.route.isRemote, connectedFor: now - client.connectedAt,
                                         noFrameTakenFor: client.oldestUnackedFrameAt.map { now - $0 },
                                         bytes: client.pendingBytes,
                                         oldestFrameWait: client.frameTimes.oldestWait(now: uptime)) else { return false }
        client.evicted = true
        print(Backlog.line(why, endpoint: "\(client.connection.endpoint)"))
        client.endedByMac = .stalled   // the darkening's drop (run 9 of PR #400): the Mac ended it, its link stuck
        client.connection.cancel()   // its state handler removes it from `clients`
        return true
    }

    private func send(_ raw: Data, to client: Client, isFrame: Bool = false, isKeyframe: Bool = false, now: TimeInterval = Date().timeIntervalSince1970) {
        guard !client.evicted else { return }
        guard admissionIsCurrent(client) else { return }
        var raw = raw
        guard let header = StreamMessage.parseHeader(raw), client.role.sends(header.kind) else { return }
        guard sentryAdmission.allowsWire(raw, for: ObjectIdentifier(client.connection),
                                        currentEpoch: currentVideoAdmission(for: client).current?.id) else {
            client.needsKeyframe = true
            return
        }
        if Self.isVideo(header.kind) {
            guard client.videoLane != .unassigned else { return }
            if client.videoLane == .peer,
               lockGate.withholdsPeerVideo(client.peerVideo.capture, viewsOffConsole: client.viewsOffConsole) { return }
            if header.kind == .epochFrame || header.kind == .epochParameterSets {
                guard let payload = PresentationMedia.decode(Data(raw.dropFirst(StreamMessage.headerLength)), kind: header.kind),
                      currentVideoAdmission(for: client).admits(payload.epoch) else { return }
            } else if client.videoLane == .peer { return }
        }
        if client.videoLane == .peer, header.kind == .windowList {
            let message = StreamMessage(kind: .windowList, timestamp: header.timestamp, isKeyframe: header.isKeyframe,
                                        payload: Data(raw.dropFirst(StreamMessage.headerLength)))
            guard catalogMatches(message, client: client) else { return }
        }
        switch header.kind {
        case .audio, .upstreamAudio, .thumbnail, .appIcon, .appList, .cursorShape, .cursorKind, .clipboard:
            guard !lockGate.withholds(header.kind, viewsOffConsole: client.viewsOffConsole) else { return }
        case .windowList:
            guard var catalog = Wire.decode(WindowList.self, from: Data(raw.dropFirst(StreamMessage.headerLength))) else { return }
            catalog.sentry = client.route.encrypted && client.route.pairedName != nil
                ? sentryAdmission.status(for: ObjectIdentifier(client.connection)) : nil
            catalog.sourceSelectionAdmission = client.route.encrypted && client.route.pairedName != nil
                ? sentryAdmission.sourceSelectionAdmission(for: ObjectIdentifier(client.connection)) : nil
            catalog.presentationInput = 1
            let current = currentVideoAdmission(for: client).current
            catalog.videoEpoch = catalog.videoEpoch == current ? current : nil
            if catalog.videoEpoch == nil {
                catalog.activationWindowIDs = nil
                catalog.moveWindowToSelectedDisplay = nil
            }
            catalog = lockGate.catalogForWire(catalog, viewsOffConsole: client.viewsOffConsole)
            raw = StreamMessage(kind: .windowList, timestamp: header.timestamp, isKeyframe: header.isKeyframe,
                                payload: Wire.encode(catalog)).serialized()
        default: break
        }
        guard let data = PresentationMedia.adapt(raw, modern: client.presentationInput) else { return }
        let remote = client.route.isRemote
        client.inflight += 1
        client.lastSentAt = now
        if client.pendingBytes == 0 { client.lastProgressAt = now }
        client.pendingBytes += data.count
        var keyframeSeq: Int?
        if remote {
            if isKeyframe {
                client.keyframeSeq += 1
                keyframeSeq = client.keyframeSeq
                client.keyframesInFlight.append((client.keyframeSeq, data.count))
                client.keyframeBytesInFlight += data.count
            }
        } else if isKeyframe {
            client.homePacing.keyframeSent(bytes: data.count)
        }
        if isFrame {
            client.inflightFrames += 1
            if client.oldestUnackedFrameAt == nil { client.oldestUnackedFrameAt = now }
            lastFrameAt = ProcessInfo.processInfo.systemUptime
            client.frameTimes.handed(at: ProcessInfo.processInfo.systemUptime, keyframe: isKeyframe)
        }
        let audio = header.kind == .audio
        if audio { remoteAudioDrain.enter() }
        client.connection.send(content: data, completion: .contentProcessed { [remoteAudioDrain, weak self, weak client] error in
            if audio { remoteAudioDrain.leave() }
            guard let client else { return }
            client.inflight -= 1
            if error == nil { client.lastProgressAt = Date().timeIntervalSince1970 } else { client.sendFailed = true }
            client.pendingBytes -= data.count
            client.takenThisSecond += data.count
            if client.fileSlot != nil { self?.pumpFileSlot(client) }
            if remote {
                if let seq = keyframeSeq, let i = client.keyframesInFlight.firstIndex(where: { $0.seq == seq }) {
                    client.keyframeBytesInFlight -= client.keyframesInFlight.remove(at: i).bytes
                    // The last of them taken: what they left behind them.
                    if client.keyframesInFlight.isEmpty { client.backlogFloor = client.pendingBytes }
                }
            } else {
                client.homePacing.bytesTaken(pendingBytes: client.pendingBytes)
                if isKeyframe {
                    client.homePacing.keyframeTaken(bytes: data.count, pendingBytes: client.pendingBytes)
                }
            }
            if isFrame {
                // In order: the frame taken is the oldest one it had (Backlog.FrameTimes).
                client.frameTimes.taken(at: ProcessInfo.processInfo.systemUptime)
                client.inflightFrames -= 1
                if client.inflightFrames <= 0 {
                    client.inflightFrames = 0
                    client.oldestUnackedFrameAt = (!remote && client.pendingBytes > 0 && client.needsKeyframe)
                        ? Date().timeIntervalSince1970 : nil
                } else {
                    // Progress: a slow but live peer on a saturated link never drains to zero.
                    client.oldestUnackedFrameAt = Date().timeIntervalSince1970
                }
            } else if !remote, client.oldestUnackedFrameAt != nil {
                client.oldestUnackedFrameAt = (client.inflightFrames <= 0 && client.pendingBytes <= 0)
                    ? nil : Date().timeIntervalSince1970
            }
            // A clipboard image waiting for the connection to be idle looks again (`pumpImage`), once this
            // message's bytes and keyframe are off the books.
            if client.pendingImage != nil { self?.pumpImage(client) }
        })
    }
}

/// Which door admitted a client and from where. The home door's origin is decided at `.ready`,
/// with the peer's key when the door speaks TLS; a remote session carries the paired device's
/// fingerprint and name and the route's label ("through Tailscale", "over the internet", "by
/// address").
enum ClientRoute: Equatable {
    /// A TLS home session's key: its fingerprint, its paired name (nil for an unpaired key while
    /// Require pairing is off), and the iPhone or iPad it runs over by the USB cable
    /// (CableLink.deviceID, never the serial; nil off the cable).
    struct Peer: Equatable {
        var fingerprint: Data
        var name: String?
        var cableDevice: String?
        var ownerAdmission: TrustSnapshot.OwnerGrant? = nil
    }
    /// `peer` nil: the plain door, which sees no key.
    case home(OriginPolicy.Origin, peer: Peer?)
    case remote(origin: OriginPolicy.Origin, label: String, fingerprint: Data, name: String,
                ownerAdmission: TrustSnapshot.OwnerGrant? = nil)

    var isRemote: Bool { if case .remote = self { return true }; return false }
    var origin: OriginPolicy.Origin {
        switch self {
        case .home(let o, _): return o
        case .remote(let o, _, _, _, _): return o
        }
    }
    /// The label a remote route shows on the Mac's card; nil at home.
    var label: String? { if case .remote(_, let l, _, _, _) = self { return l }; return nil }
    /// The peer's key, at either door; nil on the plain home door.
    var fingerprint: Data? {
        switch self {
        case .home(_, let peer): return peer?.fingerprint
        case .remote(_, _, let f, _, _): return f
        }
    }
    /// The paired name, at either door; nil on the plain home door and for an unpaired key.
    var pairedName: String? {
        switch self {
        case .home(_, let peer): return peer?.name
        case .remote(_, _, _, let n, _): return n
        }
    }
    var ownerAdmission: TrustSnapshot.OwnerGrant? {
        switch self {
        case .home(_, let peer): return peer?.ownerAdmission
        case .remote(_, _, _, _, let grant): return grant
        }
    }

    /// A home session over the USB cable: the device's CableLink.deviceID.
    var cableDevice: String? { if case .home(_, let peer) = self { return peer?.cableDevice }; return nil }
    /// The session is TLS: every remote one, and every home one with a peer.
    var encrypted: Bool {
        switch self {
        case .home(_, let peer): return peer != nil
        case .remote: return true
        }
    }
}

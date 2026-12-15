import Foundation
import Network
import QuartzCore
import StreamProtocol
import UIKit

// MARK: - The Mac's sound (docs/audio-plan.md §7.5)

#if os(iOS)
/// Main queue, per window. Once CCR is identified, loss of a capability never enables stock playback.
struct UpstreamAudioRoute {
    private weak var peer: NWConnection?
    private var ccr = false
    private var listed = false
    var pendingFormat: AudioFormat?
    var upstream: Bool { listed && !ccr }

    mutating func awaitingCatalog(from origin: NWConnection) -> Bool {
        if peer !== origin {
            self = UpstreamAudioRoute()
            peer = origin
        }
        return !listed
    }

    mutating func observe(_ list: WindowList, from origin: NWConnection) -> Bool {
        _ = awaitingCatalog(from: origin)
        listed = true
        if list.remoteAudio != nil || list.audioPrivacy != nil || list.audioForwarding != nil ||
           list.microphone != nil || list.inputGeneration != nil || list.videoEpoch != nil {
            ccr = true
            pendingFormat = nil
        }
        return upstream
    }
}
#endif

extension StreamClient {
    /// Where this device's mute is kept: local, per device, remembered across launches.
    static let soundMutedKey = "Sill.soundMuted"

    /// The Mac has sound: its settings on this connection carry Send Audio, on or off (Sill for Mac with
    /// sound, and SillHost), so the Settings panel's Mute switch shows (Noah, 2026-10-27: Send Audio and
    /// Mute as the panel's switches). Nil from a Mac without sound, and no settings yet, read as no.
    /// Across a move's hand-over, what the last connection said until the new one says
    /// (`soundAcrossMove`), so the switch never blinks out.
    var macHasSound: Bool {
        if let shown = settings.displayed { return shown.sendAudio != nil }
        return soundAcrossMove ?? false
    }

    /// The Settings panel's Mute (This iPad's group), and headphones taken out: mute or unmute this
    /// device alone, at once, without asking the Mac (it keeps sending), and remember it. Main thread.
    func setSoundMuted(_ on: Bool) {
        guard !isSecondaryScene else { return }
        noteAction()
        guard soundMuted != on else { return }
        soundMuted = on
        UserDefaults.standard.set(on, forKey: Self.soundMutedKey)
        #if DEBUG
        print("audio: Mute \(on ? "on: mutes" : "off: unmutes") this device")
        #endif
    }

    /// Headphones taken out while the sound played (AudioOutput): muted, as a video app pauses, and
    /// said. Main thread.
    func headphonesOut() {
        guard !soundMuted else { return }
        setSoundMuted(true)
        UIAccessibility.post(notification: .announcement, argument: "헤드폰 연결이 해제되어 소리를 껐습니다.")
    }

    #if os(iOS)
    /// Main queue, before the CCR ticket check. A stock Mac has no CCR ticket to renew.
    func observeUpstreamAudioCatalog(_ list: WindowList, from peer: NWConnection) -> Bool {
        guard connection === peer, !isSecondaryScene else { return false }
        let upstream = sound.audioRoute.observe(list, from: peer)
        guard upstream else { return false }
        if let format = sound.audioRoute.pendingFormat {
            sound.audioRoute.pendingFormat = nil
            deliverUpstreamAudio(.format(format), stamp: 0, from: peer, tap: nil)
        }
        return true
    }
    #endif

    /// Kind 43 only. CCR's subscribed packets stay on kind 33.
    func receiveAudio(_ header: StreamHeader, _ data: Data, from origin: NWConnection) {
        guard header.kind == .upstreamAudio, let message = AudioMessage.parse(data) else { return }
        let tap = recordingTap
        let stamp = header.timestamp
        DispatchQueue.main.async { [self] in
            guard connection === origin else { return }
            #if os(iOS)
            guard !isSecondaryScene else { return }
            // The Mac sends the format only once per epoch. Hold it, never samples, until its first list.
            if sound.audioRoute.awaitingCatalog(from: origin) {
                if case .format(let format) = message { sound.audioRoute.pendingFormat = format }
                return
            }
            #endif
            deliverUpstreamAudio(message, stamp: stamp, from: origin, tap: tap)
        }
    }

    private func deliverUpstreamAudio(_ message: AudioMessage, stamp: Double, from origin: NWConnection, tap: StreamRecorder?) {
        #if os(iOS)
        guard sound.audioRoute.upstream, !remoteAudioStatus.available, !desiredAudio.selection.microphone else { return }
        switch microphonePhase {
        case .unavailable, .off: break
        default: return
        }
        #endif
        switch message {
        case .format(let f):
            #if os(iOS)
            sound.format(f, resumeSession: true)
            #else
            sound.format(f)
            #endif
        case .packets(let p): sound.packets(p, stamp: stamp)
        }
        // Keep all recording taps on sill.net. A delayed packet cannot enter a later recording.
        if case .packets = message, tap == nil { return }
        queue.async { [self] in
            guard link.connection === origin else { return }
            if case .format(let format) = message {
                lastAudioFormat = format
            } else if recordingTap !== tap {
                return
            }
            recordingTap?.audio(message, stamp: stamp)
        }
    }

    /// For the sound's guard (rule 3): each frame's stamp, taken as it came, on the monotonic clock the
    /// sound's packets are taken on; until the session's first format the output only keeps the last
    /// few, so a session without sound hands its queue nothing. On `queue`.
    func frameForSound(_ header: StreamHeader) {
        sound.frame(stamp: header.timestamp, arrival: CACurrentMediaTime())
    }

    #if DEBUG
    /// `-SillSoundToggle <s>[,<s>…]`: at each of these seconds after the stream screen shows, the panel's
    /// Mute switch is flipped as a tap would flip it (the harness cannot tap); `-SillSoundSwitchAt <s>`
    /// turns it on, then off a second later. Once per launch.
    func runSoundArguments() {
        guard !Self.soundArgumentsRan else { return }
        Self.soundArgumentsRan = true
        let defaults = UserDefaults.standard
        let times = (defaults.string(forKey: "SillSoundToggle") ?? "")
            .split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Double($0) }.filter { $0 >= 0 }
        for t in times {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in
                guard let self else { return }
                print("audio: harness: Mute flipped at \(t) s")
                self.setSoundMuted(!self.soundMuted)
            }
        }
        let at = defaults.double(forKey: "SillSoundSwitchAt")
        if at > 0 {
            for (dt, mute) in [(0.0, true), (1.0, false)] {
                DispatchQueue.main.asyncAfter(deadline: .now() + at + dt) { [weak self] in
                    print("audio: harness: Mute turned \(mute ? "on" : "off")")
                    self?.setSoundMuted(mute)
                }
            }
        }
    }
    private static var soundArgumentsRan = false
    #endif
}

#if !os(visionOS)
extension StreamClient {
    func toggleRemoteAudio() {
        #if os(iOS)
        setDesiredAudio(.playback, enabled: !remoteAudioStatus.requested)
        #else
        beginRemoteAudioRequest()
        #endif
    }

    func beginRemoteAudioRequest() {
        if !remoteAudioControl.status.requested { sound.sessionEnded() }
        remoteAudioControl.toggle()
        guard case .requesting(let requestID) = remoteAudioControl.status, let c = connection else { return }
        let origin = ObjectIdentifier(c)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            self?.remoteAudioControl.expire(requestID, from: origin)
        }
    }

    func receiveRemoteAudio(_ header: StreamHeader, _ data: Data, from origin: NWConnection) -> Bool {
        let ccrAudio = header.kind == .audio // CCR wire 33; upstream wire 43 uses receiveAudio(_:_:from:).
        guard ccrAudio || header.kind == .remoteAudioState else { return false }
        #if os(iOS)
        let admission = audioAdmission.ticket(for: ObjectIdentifier(origin))
        let tap = ccrAudio ? recordingTap : nil
        #endif
        DispatchQueue.main.async {
            guard self.connection === origin else { return }
            #if os(iOS)
            IPadMicrophoneDiagnostics.shared.received(ccrAudio ? .audioPacket : .remoteAudioState,
                hostTimestamp: header.timestamp)
            guard self.audioAdmission.isCurrent(admission) else { return }
            #endif
            let peer = ObjectIdentifier(origin)
            #if os(iOS)
            guard self.desiredAudioPermits(.playback) else {
                self.remoteAudioControl.sourceWillChange()
                return
            }
            #endif
            if ccrAudio {
                #if os(iOS)
                guard let tap, tap === self.recorder, let id = self.recordingPlaybackID, tap.recordsPlayback(id) else {
                    self.remoteAudioControl.receiveAudio(data, from: peer)
                    return
                }
                self.remoteAudioControl.receiveAudio(data, from: peer) { packet, subscription in
                    guard subscription == id else { return }
                    self.playRemoteAudioPacket(packet, requestID: id) { [weak self] samples, rate, channels in
                        guard let self else { return }
                        self.queue.async {
                            guard self.link.connection === origin, self.recordingTap === tap else { return }
                            self.audioAdmission.withAdmission(admission) {
                                tap.playback(samples, rate: rate, channels: channels, stamp: header.timestamp, subscription: id)
                            }
                        }
                    }
                }
                #else
                self.remoteAudioControl.receiveAudio(data, from: peer)
                #endif
            } else if let state = Wire.decode(RemoteAudioState.self, from: data) {
                self.remoteAudioControl.receive(state, from: peer)
            }
        }
        return true
    }

    func sendRemoteAudio(_ request: RemoteAudioSubscription, to peer: ObjectIdentifier) {
        guard let c = connection, ObjectIdentifier(c) == peer else { return }
        #if os(iOS)
        if request.enabled && !desiredAudioPermits(.playback) { return }
        if request.enabled { sound.sessionEnded() }
        observeAudioDiagnostics()
        #endif
        IPadMicrophoneDiagnostics.shared.attempt(request.requestID)
            .record(request.enabled ? "playback_requested" : "playback_stopped")
        let message = StreamMessage(kind: .remoteAudioControl, timestamp: Date().timeIntervalSince1970,
                                    isKeyframe: false, payload: Wire.encode(request))
        // SessionLink migrates queued input on handover. Audio consent must stay on its original peer.
        c.send(content: message.serialized(), completion: .contentProcessed { [weak self] error in
            if let error { self?.connectionLost(c, error: error) }
        })
    }
}
#endif

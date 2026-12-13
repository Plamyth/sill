import Foundation
import StreamProtocol

final class NWConnection {
    enum State { case ready, cancelled }
    var state = State.ready
    func cancel() { state = .cancelled }
}
__PUBLICATION__
__ROLE__
final class Server {
    __LANE__
    final class PeerVideo {
        var admission = VideoEpochAdmission.stopped
        var publication: SourcePublicationAdmission?
        var streaming = false
        var lastRemoteKeyframeRequest: TimeInterval = 0
    }
    final class Client {
        let connection: NWConnection
        var role = StreamPeerRole.viewer
        var videoLane = VideoLane.unassigned
        let peerVideo = PeerVideo()
        var catalogSent = true
        var catalogAdmission: SourcePublicationAdmission?
        var admissionCurrent: (() -> Bool)?
        struct Route { var isRemote = true }
        var route = Route()
        init(_ connection: NWConnection) { self.connection = connection }
    }
    var clients: [ObjectIdentifier: Client] = [:]
    var videoAdmission = VideoEpochAdmission.stopped
    var streaming = false
    var lastRemoteKeyframeRequest: TimeInterval = 0
    var lastKeyframeAt: TimeInterval = 0
    var fixtureNow: TimeInterval = 100
    var legacyRequests = 0, peerRequests: [ObjectIdentifier: Int] = [:], coordinatorMessages = 0, reads = 0
    var onKeyframeNeeded: (() -> Void)?
    var onPeerKeyframeNeeded: ((NWConnection) -> Void)?
    __CONSTANTS__
    __METHODS__
    func receiveLoop(_ client: Client) { reads += 1 }
    func deliver(_ kind: StreamMessageKind, body: Data, client: Client) {
        struct Header { var kind: StreamMessageKind }
        let header = Header(kind: kind), payload = body
        __DELIVER__
        coordinatorMessages += 1
    }
    init() {
        onKeyframeNeeded = { [unowned self] in self.legacyRequests += 1 }
        onPeerKeyframeNeeded = { [unowned self] connection in self.peerRequests[ObjectIdentifier(connection), default: 0] += 1 }
    }
    func add(peer: Bool = true) -> Client {
        let c = Client(NWConnection()), publication = SourcePublicationAdmission()
        clients[ObjectIdentifier(c.connection)] = c
        c.videoLane = peer ? .peer : .legacy
        let epoch = VideoEpoch(generation: UUID().uuidString, source: .desktop,
            geometry: .init(x: 0, y: 0, width: 600, height: 400), width: 600, height: 400)
        c.catalogAdmission = publication
        if peer { c.peerVideo.admission = .committed(epoch); c.peerVideo.publication = publication; c.peerVideo.streaming = true }
        else { videoAdmission = .committed(epoch); streaming = true }
        return c
    }
}
@main struct KeyframeRequestChecks {
    static func main() {
        var checks = 0
        func check(_ value: Bool, _ label: String) { checks += 1; precondition(value, label) }
        check(StreamMessageKind(rawValue: 44) == .keyframeRequest, "raw44")
        check(StreamMessage.clientPayloadLimit(for: .keyframeRequest) == 0 && StreamMessage.hostPayloadLimit(for: .keyframeRequest) == -1, "empty one-way body")
        check(StreamPeerRole.viewer.accepts(.keyframeRequest) && !StreamPeerRole.controlOnly.accepts(.keyframeRequest) && !StreamPeerRole.awaitingHello.accepts(.keyframeRequest), "existing role boundary")
        for scenario in ["ready", "body", "role", "awaiting", "unassigned", "stopped", "preparing", "not streaming", "no catalog", "old publication", "wrong publication", "no publication", "closed", "replaced", "unregistered", "admission revoked", "replacement during admission"] {
            let s = Server(), c = s.add(), id = ObjectIdentifier(c.connection)
            let epoch = c.peerVideo.admission, publication = c.peerVideo.publication
            switch scenario {
            case "role": c.role = .controlOnly
            case "awaiting": c.role = .awaitingHello
            case "unassigned": c.videoLane = .unassigned
            case "stopped": c.peerVideo.admission = .stopped
            case "preparing": c.peerVideo.admission = .preparing(epoch.current!)
            case "not streaming": c.peerVideo.streaming = false
            case "no catalog": c.catalogSent = false
            case "old publication": c.peerVideo.publication?.invalidate()
            case "wrong publication": c.catalogAdmission = SourcePublicationAdmission()
            case "no publication": c.peerVideo.publication = nil
            case "closed": c.connection.state = .cancelled
            case "replaced": s.clients[id] = Server.Client(c.connection)
            case "unregistered": s.clients.removeValue(forKey: id)
            case "admission revoked": c.admissionCurrent = { false }
            case "replacement during admission": c.admissionCurrent = { s.clients[id] = Server.Client(c.connection); return true }
            default: break
            }
            s.deliver(.keyframeRequest, body: scenario == "body" ? Data([1]) : Data(), client: c)
            check((s.peerRequests[id, default: 0] == 1) == (scenario == "ready"), "only current publication requests " + scenario)
            check(s.legacyRequests == 0 && s.coordinatorMessages == 0 && s.reads == 1, "no Coordinator/legacy routing " + scenario)
            check(c.peerVideo.lastRemoteKeyframeRequest == (scenario == "ready" ? 100 : 0), "rate noted only for actual request " + scenario)
            if scenario == "ready" { check(c.peerVideo.admission == epoch && c.peerVideo.publication === publication, "video source/epoch unmodified") }
        }
        do {
            let s = Server(), a = s.add(), b = s.add(), aid = ObjectIdentifier(a.connection), bid = ObjectIdentifier(b.connection)
            for _ in 0..<100 { s.receiveKeyframeRequest(Data(), from: a) }
            check(s.peerRequests[aid] == 1 && s.peerRequests[bid] == nil, "flood is per requesting lane only")
            s.receiveKeyframeRequest(Data(), from: b)
            check(s.peerRequests[bid] == 1, "other peer has independent rate")
            s.fixtureNow = 101.999; s.receiveKeyframeRequest(Data(), from: a)
            check(s.peerRequests[aid] == 1, "existing 2 second spacing")
            s.fixtureNow = 102; s.receiveKeyframeRequest(Data(), from: a)
            check(s.peerRequests[aid] == 2 && s.peerRequests[bid] == 1, "next exact IDR opportunity")
        }
        for scenario in ["ready", "stopped", "not streaming", "old publication", "no catalog", "beside home rate", "beside home keyframe", "beside home ready"] {
            let s = Server(), c = s.add(peer: false)
            switch scenario {
            case "stopped": s.videoAdmission = .stopped
            case "not streaming": s.streaming = false
            case "old publication": c.catalogAdmission?.invalidate()
            case "no catalog": c.catalogSent = false
            case "beside home rate", "beside home keyframe", "beside home ready":
                let home = s.add(peer: false); home.route.isRemote = false
                s.lastRemoteKeyframeRequest = scenario == "beside home rate" ? 97 : 95
                s.lastKeyframeAt = scenario == "beside home keyframe" ? 97 : 95
            default: break
            }
            let before = s.videoAdmission
            s.receiveKeyframeRequest(Data(), from: c)
            let success = scenario == "ready" || scenario == "beside home ready"
            check((s.legacyRequests == 1) == success && s.peerRequests.isEmpty, "legacy request and existing congestion policy " + scenario)
            check(s.videoAdmission == before, "legacy epoch unmodified " + scenario)
        }
        print("PASS \(checks) kind44 actual server method checks; inert network, no OS/TCP effects")
    }
}

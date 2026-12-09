import Foundation
import Network
import StreamProtocol

var assertions = 0
var failures = 0
func check(_ condition: @autoclosure () -> Bool, _ label: String) {
    assertions += 1
    if !condition() { failures += 1; print("FAIL \(label)") }
}
func drain() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.015)) }
func admissionCatalog(_ catalog: WindowList, _ admission: [String: Any]?) -> WindowList? {
    var object = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(catalog)) as! [String: Any]
    object["sourceSelectionAdmission"] = admission
    return try? JSONDecoder().decode(WindowList.self, from: JSONSerialization.data(withJSONObject: object))
}
func admission(_ generation: UInt64 = 1, ready: Bool = true) -> [String: Any] {
    ["schemaVersion": 1, "generation": generation, "ready": ready]
}
let inventory = UUID()
let rows = [DisplayInfo(id: 11, name: "호스트 원문 A", width: 1920, height: 1080, isMain: true),
            DisplayInfo(id: 22, name: "Host B", width: 2560, height: 1440, isMain: false)]
func list(_ id: UInt32? = nil, source: StreamSource = .none, generation: String = "g0",
          inventoryID: UUID = inventory, capability: Int? = 1, required: Bool = true,
          epoch: VideoEpoch? = nil) -> WindowList {
    WindowList(macName: "Fixture", windows: [], active: source, inputGeneration: generation,
               presentationInput: 1, videoEpoch: epoch, displaySelection: capability,
               displays: rows, displayInventoryID: inventoryID, activeDisplayID: id,
               desktopSelectionRequired: required)
}
func epoch(_ generation: String = "g1", source: StreamSource = .desktop) -> VideoEpoch {
    VideoEpoch(generation: generation, source: source,
               geometry: .init(x: 0, y: 0, width: 1920, height: 1080), width: 1920, height: 1080)
}
func model() -> VisionDisplaySelection {
    var state = VisionDisplaySelection()
    state.bind(peerEpoch: UUID())
    state.admit(lease: VisionWindowLease(window: UUID()), foreground: true)
    state.observe(.init(list()))
    return state
}
func command(_ state: VisionDisplaySelection, _ display: UInt32 = 22, id: UUID = UUID()) -> VisionDisplaySelection.Command {
    .init(requestID: id, displayID: display, token: state.token!)
}
var state = model()
let first = command(state)
check(state.preview(first).code == .ready && state.pending == nil, "preview has no effects")
check(try! JSONDecoder().decode(VisionDisplaySelection.Command.self, from: JSONEncoder().encode(first)) == first,
      "structured command round trips full token and desired display")
check(state.begin(first).code == .releasing && state.inputBlocked, "begin blocks input")
check(state.begin(first).code == .releasing, "same ID same command stays idempotent")
check(state.begin(command(state)).code == .busy, "one pending command owns admission")
check(state.begin(.init(requestID: first.requestID, displayID: 11, token: first.token)).code == .conflictingID,
      "same ID conflicting display refused")
check(state.released(first.requestID, confirmed: true), "release passes unchanged full scope")
state.submitted(first.requestID)
let displayed = epoch()
var neighbors = model()
var neighborList = list(22, source: .desktop, required: false, epoch: displayed)
neighborList.displays = rows + [DisplayInfo(id: 33, name: "가상 모니터", width: 2560, height: 1440, isMain: false)]
neighbors.observe(.init(neighborList))
let neighborToken = neighbors.token!
check(neighbors.adjacentCommand(by: 1, expected: neighborToken)?.displayID == 33 &&
      neighbors.adjacentCommand(by: -1, expected: neighborToken)?.displayID == 11,
      "rotation selects adjacent actual inventory entries in both directions")
check(neighbors.adjacentCommand(by: 2, expected: neighborToken) == nil &&
      neighbors.adjacentCommand(by: 0, expected: neighborToken) == nil,
      "rotation cannot skip monitors or request no movement")
neighborList.activeDisplayID = 11; neighbors.observe(.init(neighborList))
check(neighbors.adjacentCommand(by: -1, expected: neighbors.token!)?.displayID == 33,
      "previous monitor wraps once from the first entry")
neighborList.activeDisplayID = 33; neighbors.observe(.init(neighborList))
check(neighbors.adjacentCommand(by: 1, expected: neighbors.token!)?.displayID == 11,
      "next monitor wraps once from the last entry")
check(neighbors.adjacentCommand(by: 1, expected: neighborToken) == nil,
      "rotation rejects an obsolete catalog token")
let pendingNeighbor = neighbors.adjacentCommand(by: 1, expected: neighbors.token!)!
_ = neighbors.begin(pendingNeighbor)
check(neighbors.adjacentCommand(by: 1, expected: neighbors.token!) == nil,
      "rotation cannot enqueue another monitor while selection is pending")
var single = model(); var singleList = list(11, source: .desktop, required: false, epoch: displayed)
singleList.displays = [rows[0]]; single.observe(.init(singleList))
check(single.adjacentCommand(by: 1, expected: single.token!) == nil,
      "one monitor never creates a redundant selection request")
state.presented(displayed)
check(state.pending != nil, "presentation alone is not convergence")
state.observe(.init(list(22, source: .desktop, generation: "g1", required: false, epoch: displayed)))
check(state.pending != nil, "post-send catalog alone is not presentation")
state.presented(epoch())
check(state.pending != nil, "unmatched video epoch cannot complete")
state.presented(displayed)
check(state.lastResult?.code == .observed && !state.inputBlocked, "matching post-send catalog and presentation converge")
check(state.begin(first).code == .observed && state.pending == nil, "duplicate completed ID never repeats effects")

for change in 0..<4 {
    var s = model(); let c = command(s); _ = s.begin(c)
    switch change {
    case 0: s.admit(lease: s.lease, foreground: false)
    case 1: s.admit(lease: VisionWindowLease(window: s.lease!.window), foreground: true)
    case 2: s.bind(peerEpoch: UUID())
    default: s.observe(.init(list(inventoryID: UUID())))
    }
    check(!s.released(c.requestID, confirmed: true) && s.pending == nil, "changed scope refuses release callback \(change)")
}
var stale = model(); let old = command(stale)
stale.observe(.init(list(generation: "new")))
check(stale.preview(old).code == .staleScope, "catalog revision binds request")
var invalid = model()
check(invalid.preview(command(invalid, 99)).code == .unknownDisplay, "unknown desired display refused")
var invalidList = list(99, required: false)
invalid.observe(.init(invalidList))
check(invalid.preview(command(invalid)).code == .invalidInventory, "active display must belong to inventory")
invalidList = list(22, source: .desktop, required: true, epoch: displayed)
invalid.observe(.init(invalidList))
check(invalid.preview(command(invalid)).code == .invalidInventory, "required selection cannot claim selected active state")
invalidList = list(); invalidList.displays = nil; invalid.observe(.init(invalidList))
check(invalid.preview(command(invalid)).code == .invalidInventory, "missing inventory rows refused")
invalidList = list(); invalidList.displayInventoryID = nil; invalid.observe(.init(invalidList))
check(invalid.token == nil && invalid.choices.isEmpty, "missing inventory token cannot form a request")
var legacy = VisionDisplaySelection(); legacy.bind(peerEpoch: UUID())
legacy.admit(lease: VisionWindowLease(window: UUID()), foreground: true)
legacy.observe(.init(list(capability: nil, required: false)))
check(legacy.legacyDesktopAllowed && legacy.preview(command(legacy)).code == .legacyOnly, "absent capability explicitly permits legacy desktop only")
legacy.observe(.init(list())); legacy.observe(.init(list(capability: nil, required: false)))
check(!legacy.legacyDesktopAllowed && legacy.preview(command(legacy)).code == .unsupportedCapability, "modern downgrade cannot fall back")
var wrong = model(); let wrongCommand = command(wrong); _ = wrong.begin(wrongCommand)
_ = wrong.released(wrongCommand.requestID, confirmed: true); wrong.submitted(wrongCommand.requestID)
wrong.observe(.init(list(11, source: .desktop, generation: "g1", required: false, epoch: displayed)))
wrong.presented(displayed)
check(wrong.lastResult?.code == .sourceChanged && wrong.inputBlocked, "wrong display never completes")
var timed = model(); let timedCommand = command(timed); _ = timed.begin(timedCommand)
timed.timeout(timedCommand.requestID)
timed.submitted(timedCommand.requestID); timed.presented(displayed)
check(timed.lastResult?.code == .timedOut && timed.pending == nil && timed.inputBlocked, "late timeout callbacks never revive input")

func client() -> (StreamClient, NWConnection) {
    let c = StreamClient(); let peer = NWConnection(); c.connection = peer
    c.admitVisionDisplays(lease: VisionWindowLease(window: UUID()), foreground: true)
    c.observeVisionDisplays(list(), from: peer)
    return (c, peer)
}
let (rotatedClient, rotatedPeer) = client()
rotatedClient.observeVisionDisplays(list(11, source: .desktop, required: false, epoch: displayed), from: rotatedPeer)
let rotatedToken = rotatedClient.visionDisplaySelection.token!
check(rotatedClient.selectAdjacentVisionDisplay(by: 1, expected: rotatedToken),
      "actual rotation adapter enters the existing monitor release transaction")
check(rotatedPeer.sent.isEmpty && rotatedClient.releaseCallbacks.count == 1,
      "rotation waits for actual input release before requesting a monitor")
check(!rotatedClient.selectAdjacentVisionDisplay(by: 1, expected: rotatedToken) && rotatedClient.releaseCallbacks.count == 1,
      "pending rotation cannot create another release transaction")
rotatedClient.releaseCallbacks[0](true); drain()
let rotatedSelection = rotatedPeer.sent.first.flatMap { Wire.decode(DisplaySelection.self,
    from: Data($0.dropFirst(StreamMessage.headerLength))) }
check(rotatedPeer.sent.count == 1 && rotatedPeer.sent[0].first == StreamMessageKind.selectDisplay.rawValue &&
      rotatedSelection == DisplaySelection(displayID: 22, inventoryID: inventory, origin: .human),
      "rotation sends one exact monitor ID and inventory over the existing scoped transport")
let (native, peer) = client()
let request = command(native.visionDisplaySelection)
_ = native.selectVisionDisplay(request)
check(peer.sent.isEmpty && native.releaseCallbacks.count == 1 && native.visionInputSession?.allowed == false &&
      native.draftRevocations == 1 && native.microphoneStops == 1 && native.visionAudio.stops == 1,
      "production adapter revokes input drafts microphone audio before release")
_ = native.selectVisionDisplay(request)
check(native.releaseCallbacks.count == 1 && peer.sent.isEmpty, "adapter duplicate does not release or send twice")
native.releaseCallbacks[0](true); drain()
check(peer.sent.count == 1 && peer.sent[0].first == StreamMessageKind.selectDisplay.rawValue, "production adapter sends only kind211")
let decoded = Wire.decode(DisplaySelection.self, from: Data(peer.sent[0].dropFirst(StreamMessage.headerLength)))
check(decoded == DisplaySelection(displayID: 22, inventoryID: inventory, origin: .human), "wire uses explicit desired display and exact inventory")
native.observeVisionDisplays(list(22, source: .desktop, generation: "g1", required: false, epoch: displayed), from: peer)
check(native.visionDisplaySelection.pending != nil, "adapter catalog observation is not causal ACK")
native.visionInputBinding = .presented(displayed); native.confirmVisionDisplayPresentation()
check(native.visionDisplaySelection.lastResult?.code == .observed, "adapter waits for presented epoch")

for denial in 0..<6 {
    let (c, p) = client(); let r = command(c.visionDisplaySelection); _ = c.selectVisionDisplay(r)
    let replacement = NWConnection()
    switch denial {
    case 0: c.releaseCallbacks[0](false)
    case 1: c.admitVisionDisplays(lease: c.visionDisplaySelection.lease, foreground: false); c.releaseCallbacks[0](true)
    case 2: c.admitVisionDisplays(lease: VisionWindowLease(window: UUID()), foreground: true); c.releaseCallbacks[0](true)
    case 3: c.connection = replacement; c.releaseCallbacks[0](true)
    case 4: c.observeVisionDisplays(list(source: .window(8), generation: "changed"), from: p); c.releaseCallbacks[0](true)
    default: c.visionDisplayDeadline!.perform(); c.releaseCallbacks[0](true)
    }
    drain()
    check(p.sent.isEmpty && replacement.sent.isEmpty && c.visionDisplaySelection.pending == nil,
          "production adapter refuses stale release and denial \(denial)")
}
for invalidation in 0..<4 {
    let (c, p) = client(); _ = c.link.hold(p)
    let r = command(c.visionDisplaySelection); _ = c.selectVisionDisplay(r); c.releaseCallbacks[0](true)
    switch invalidation {
    case 0: c.cancelVisionDisplaySelection()
    case 1: c.visionDisplayDeadline!.perform()
    case 2: c.observeVisionDisplays(list(inventoryID: UUID()), from: p)
    default: c.admitVisionDisplays(lease: nil, foreground: false)
    }
    _ = c.link.unhold(p); drain()
    check(p.sent.isEmpty && c.visionDisplaySelection.pending == nil && c.visionDisplaySelection.inputBlocked,
          "actual SessionLink removes cancelled held selection \(invalidation)")
}
let (late, latePeer) = client()
let lateCommand = command(late.visionDisplaySelection); _ = late.selectVisionDisplay(lateCommand)
late.releaseCallbacks[0](true)
late.visionDisplayDeadline!.perform(); drain()
late.observeVisionDisplays(list(22, source: .desktop, generation: "g1", required: false, epoch: displayed), from: latePeer)
late.visionInputBinding = .presented(displayed); late.confirmVisionDisplayPresentation()
check(late.visionDisplaySelection.lastResult?.code == .timedOut && late.visionDisplaySelection.inputBlocked,
      "submitted late completion cannot revive timed out selection")
let fresh = command(late.visionDisplaySelection)
check(late.selectVisionDisplay(fresh).code == .releasing, "timeout recovery requires a fresh explicit request")
late.cancelVisionDisplaySelection()
let (automatic, autoPeer) = client()
automatic.automatic(.desktop)
check(autoPeer.sent.isEmpty, "actual native request blocks automatic and direct desktop on modern host")
automatic.observeVisionDisplays(list(capability: 1, required: true), from: autoPeer)
automatic.automatic(.desktop)
check(autoPeer.sent.isEmpty, "required selection never triggers desktop fallback")
for queued in [false, true] {
    let (c, p) = client()
    let r = command(c.visionDisplaySelection)
    if queued { _ = c.link.hold(p) }
    _ = c.selectVisionDisplay(r)
    if queued { c.releaseCallbacks[0](true) }
    c.visionDisplayApplicationActive = false
    c.appWillResign()
    if queued { _ = c.link.unhold(p) }
    else { c.releaseCallbacks[0](true) }
    drain()
    check(p.sent.isEmpty && c.visionDisplaySelection.lastResult?.code == .foregroundRequired,
          "native willResign cancels release and queued flush \(queued)")
    c.visionDisplayApplicationActive = true
    c.admitVisionDisplays(lease: c.visionDisplaySelection.lease, foreground: true)
    c.releaseCallbacks[0](true); drain()
    check(p.sent.isEmpty && c.visionDisplaySelection.pending == nil, "foreground return never resumes old request \(queued)")
}
let (inactive, inactivePeer) = client()
let inactiveCommand = command(inactive.visionDisplaySelection)
inactive.visionDisplayApplicationActive = false
check(inactive.selectVisionDisplay(inactiveCommand).code == .foregroundRequired && inactivePeer.sent.isEmpty &&
      inactive.releaseCallbacks.isEmpty, "actual app inactive refuses scene-active selection")
let (race, racePeer) = client()
_ = race.selectVisionDisplay(command(race.visionDisplaySelection))
race.visionDisplayApplicationActive = false
race.releaseCallbacks[0](true); drain()
check(racePeer.sent.isEmpty && race.visionDisplaySelection.lastResult?.code == .foregroundRequired,
      "release callback rechecks actual app state before native phase notification")
let oldClient = StreamClient(); let oldPeer = NWConnection(); oldClient.connection = oldPeer
oldClient.observeVisionDisplays(list(capability: nil, required: false), from: oldPeer)
oldClient.automatic(.desktop)
check(oldPeer.sent.count == 1 && oldPeer.sent[0].first == StreamMessageKind.selectSource.rawValue,
      "legacy explicit desktop keeps its wire action")
native.cancelVisionDisplaySelection(); automatic.cancelVisionDisplaySelection()
var transitionCatalog = model()
transitionCatalog.observe(.init(list(nil, source: .window(7), generation: "old", required: false, epoch: epoch("old", source: .window(7)))))
let transitionCommand = command(transitionCatalog)
_ = transitionCatalog.begin(transitionCommand)
_ = transitionCatalog.released(transitionCommand.requestID, confirmed: true)
transitionCatalog.submitted(transitionCommand.requestID)
transitionCatalog.observe(.init(list(22, source: .window(7), generation: "next", required: false)))
let finalDisplayEpoch = epoch("next")
transitionCatalog.observe(.init(list(22, source: .desktop, generation: "next", required: false, epoch: finalDisplayEpoch)))
transitionCatalog.presented(finalDisplayEpoch)
check(transitionCatalog.lastResult?.code == .observed && !transitionCatalog.inputBlocked,
      "ordinary epochless host transition can converge without permanent input block")
var orphanModal = model()
orphanModal.setModal(true)
orphanModal.admit(lease: nil, foreground: false)
orphanModal.bind(peerEpoch: UUID())
orphanModal.admit(lease: VisionWindowLease(window: UUID()), foreground: true)
orphanModal.observe(.init(list()))
check(!orphanModal.inputBlocked, "released window cannot leave hidden chooser admission in replacement session")

var interruptedCatalog = model()
let interruptedCommand = command(interruptedCatalog)
_ = interruptedCatalog.begin(interruptedCommand)
_ = interruptedCatalog.released(interruptedCommand.requestID, confirmed: true)
interruptedCatalog.submitted(interruptedCommand.requestID)
interruptedCatalog.observe(.init(list(22, source: .desktop, generation: "g1", required: false, epoch: displayed)))
interruptedCatalog.observe(.init(list(generation: "next", required: false)))
interruptedCatalog.presented(displayed)
check(interruptedCatalog.pending?.code == .observing && interruptedCatalog.inputBlocked,
      "epochless transition invalidates prior convergence catalog without completing or cancelling")
let conflictingEpoch = epoch("conflict", source: .window(8))
interruptedCatalog.observe(.init(list(source: .window(8), generation: "conflict", required: false, epoch: conflictingEpoch)))
interruptedCatalog.presented(conflictingEpoch)
check(interruptedCatalog.pending == nil && interruptedCatalog.lastResult?.code == .sourceChanged && interruptedCatalog.inputBlocked,
      "conflicting final catalog after epochless transition remains rejected")
var cancelledModal = model()
cancelledModal.setModal(true)
let cancelledModalCommand = command(cancelledModal)
_ = cancelledModal.begin(cancelledModalCommand)
cancelledModal.admit(lease: VisionWindowLease(window: cancelledModal.lease!.window), foreground: true)
check(!cancelledModal.modal && cancelledModal.pending == nil &&
      cancelledModal.lastResult?.code == .admissionChanged && cancelledModal.inputBlocked,
      "replacement lease clears modal while cancelled selection remains unresolved")

let (startupDisplay, startupDisplayPeer) = client()
startupDisplay.session = .init(macID: "0123456789ABCDEF")
startupDisplay.trustedDisplayPeer = true
var startupDisplayCatalog = list()
startupDisplayCatalog.launchID = "host-launch"
startupDisplayCatalog.automaticDisplaySelection = 1
startupDisplayCatalog.selectionRevision = "r0"
startupDisplayCatalog = admissionCatalog(startupDisplayCatalog, admission())!
startupDisplay.observeVisionDisplays(startupDisplayCatalog, from: startupDisplayPeer)
check(startupDisplay.releaseCallbacks.count == 1 && startupDisplayPeer.sent.isEmpty,
      "인증한 최초 빈 화면은 별도 모드 없이 main 선택의 입력 해제를 시작한다")

startupDisplay.observeVisionDisplays(startupDisplayCatalog, from: startupDisplayPeer)
check(startupDisplay.releaseCallbacks.count == 1, "같은 inventory 반복 catalog는 자동 요청을 추가하지 않는다")
startupDisplay.releaseCallbacks[0](true); drain()
let initialAutomatic = startupDisplayPeer.sent.first.flatMap { Wire.decode(DisplaySelection.self, from: Data($0.dropFirst(StreamMessage.headerLength))) }
check(initialAutomatic?.displayID == 11 && initialAutomatic?.origin == .automatic && initialAutomatic?.selectionRevision == "r0",
      "main 자동 요청은 최초 revision과 명시적 automatic을 그대로 보낸다")
check(UserDefaults.standard.values.isEmpty, "제출만으로 마지막 화면을 저장하지 않는다")
var startupAccepted = startupDisplayCatalog
startupAccepted.selectionRevision = "r1"; startupAccepted.active = .desktop
startupAccepted.activeDisplayID = 11; startupAccepted.desktopSelectionRequired = false
startupAccepted.inputGeneration = "auto1"; startupAccepted.videoEpoch = epoch("auto1")
startupDisplay.observeVisionDisplays(startupAccepted, from: startupDisplayPeer)
check(UserDefaults.standard.values.isEmpty, "catalog만으로 실제 표시를 확정하거나 저장하지 않는다")
startupDisplay.visionInputBinding = .presented(startupAccepted.videoEpoch!)
startupDisplay.confirmVisionDisplayPresentation()
check(!startupDisplay.visionDisplaySelection.inputBlocked && UserDefaults.standard.values.isEmpty,
      "현재 catalog와 실제 표시 epoch가 수렴하면 입력을 열고 자동 선택은 영구 저장하지 않는다")

func automaticCatalog(inventoryID: UUID? = inventory, revision: String = "r0") -> WindowList {
    var result = list()
    result.launchID = "host-launch"; result.automaticDisplaySelection = 1
    result.selectionRevision = revision; result.displayInventoryID = inventoryID
    return admissionCatalog(result, admission())!
}
func automaticClient(_ catalog: WindowList = automaticCatalog(), trusted: Bool = true) -> (StreamClient, NWConnection) {
    UserDefaults.standard.values = [:]
    let (client, peer) = client()
    client.session = .init(macID: "0123456789ABCDEF"); client.trustedDisplayPeer = trusted
    client.observeVisionDisplays(catalog, from: peer)
    return (client, peer)
}
for invalid in ["legacy", "cap", "revision", "longRevision", "launch", "main", "twoMain", "unauthenticated"] {
    var catalog = automaticCatalog()
    switch invalid {
    case "legacy": catalog.automaticDisplaySelection = nil
    case "cap": catalog.automaticDisplaySelection = 2
    case "revision": catalog.selectionRevision = ""
    case "longRevision": catalog.selectionRevision = String(repeating: "가", count: 43)
    case "launch": catalog.launchID = ""
    case "main": catalog.displays = rows.map { var row = $0; row.isMain = false; return row }
    case "twoMain": catalog.displays = rows.map { var row = $0; row.isMain = true; return row }
    default: break
    }
    let (client, peer) = automaticClient(catalog, trusted: invalid != "unauthenticated")
    check(client.releaseCallbacks.isEmpty && peer.sent.isEmpty, "자동 시작 경계가 맞지 않으면 전송0 \(invalid)")
}
let (lateAuthentication, lateAuthenticationPeer) = automaticClient(trusted: false)
lateAuthentication.trustedDisplayPeer = true; lateAuthentication.reconcileVisionAutomaticDisplay()
check(lateAuthentication.releaseCallbacks.count == 1 && lateAuthenticationPeer.sent.isEmpty,
      "catalog보다 인증이 늦어도 새 catalog 없이 기존 입력 해제 경로로 진행한다")

let (topologyClient, topologyPeer) = automaticClient()
let topologyIDs = [inventory, UUID(), UUID()]
for index in 0..<topologyIDs.count {
    if index > 0 {
        topologyClient.observeVisionDisplays(automaticCatalog(inventoryID: nil), from: topologyPeer)
        topologyClient.observeVisionDisplays(automaticCatalog(inventoryID: topologyIDs[index]), from: topologyPeer)
    }
    check(topologyClient.releaseCallbacks.count == index + 1, "새 유효 inventory마다 최초 r0 기회를 한 번 이어간다 \(index)")
    topologyClient.releaseCallbacks[index](true); drain()
    topologyClient.observeVisionDisplays(automaticCatalog(inventoryID: topologyIDs[index]), from: topologyPeer)
    check(topologyClient.releaseCallbacks.count == index + 1, "같은 inventory 중복은 추가 제출0 \(index)")
}
let topologySelections = topologyPeer.sent.compactMap { Wire.decode(DisplaySelection.self, from: Data($0.dropFirst(StreamMessage.headerLength))) }
check(topologySelections.count == 3 && topologySelections.allSatisfy { $0.origin == .automatic && $0.selectionRevision == "r0" } && topologySelections.map(\.inventoryID) == topologyIDs,
      "A에서 B와 C로 바뀌어도 새 inventory와 원래 r0만 전송한다")
topologyClient.observeVisionDisplays(automaticCatalog(inventoryID: topologyIDs.last!, revision: "r1"), from: topologyPeer)
let afterAcceptanceCount = topologyClient.releaseCallbacks.count
let hostRecoveredInventory = UUID()
topologyClient.observeVisionDisplays(automaticCatalog(inventoryID: hostRecoveredInventory, revision: "r1"), from: topologyPeer)
check(topologyClient.releaseCallbacks.count == afterAcceptanceCount, "r1 뒤에는 새 inventory라도 client가 재기준화하지 않는다")
var recoveredCatalog = automaticCatalog(inventoryID: hostRecoveredInventory, revision: "r1")
recoveredCatalog.active = .desktop; recoveredCatalog.activeDisplayID = 11
recoveredCatalog.desktopSelectionRequired = false; recoveredCatalog.inputGeneration = "recovered"
recoveredCatalog.videoEpoch = epoch("recovered")
topologyClient.observeVisionDisplays(recoveredCatalog, from: topologyPeer)
check(topologyClient.visionDisplaySelection.inputBlocked && UserDefaults.standard.values.isEmpty,
      "host-owned 복구 catalog도 실제 표시 전에는 입력·저장 수렴이 아니다")
topologyClient.visionInputBinding = .presented(recoveredCatalog.videoEpoch!)
topologyClient.confirmVisionDisplayPresentation()
check(!topologyClient.visionDisplaySelection.inputBlocked && UserDefaults.standard.values.isEmpty,
      "host-owned 실제 새 epoch를 표시하면 취소된 자동 요청을 ACK로 바꾸지 않고 입력을 복원한다")

for mutation in ["auth", "mac", "host", "cap", "lease", "background", "modal"] {
    for queued in [false, true] {
        let (client, peer) = automaticClient()
        if queued { _ = client.link.hold(peer); client.releaseCallbacks[0](true) }
        switch mutation {
        case "auth": client.trustedDisplayPeer = false; client.reconcileVisionAutomaticDisplay()
        case "mac": client.session = .init(macID: "OTHER-MAC"); client.reconcileVisionAutomaticDisplay()
        case "host": var changed = automaticCatalog(); changed.launchID = "other-host"; client.observeVisionDisplays(changed, from: peer)
        case "cap": var changed = automaticCatalog(); changed.automaticDisplaySelection = nil; client.observeVisionDisplays(changed, from: peer)
        case "lease": client.admitVisionDisplays(lease: nil, foreground: false)
        case "background": client.visionDisplayApplicationActive = false; client.appWillResign()
        default: client.setVisionDisplayModal(true)
        }
        if queued { _ = client.link.unhold(peer) } else { client.releaseCallbacks[0](true) }
        drain()
        check(peer.sent.isEmpty, "해제 대기·실제 큐 전송 중 경계 변경은 이전 제출을 제거한다 \(mutation)/\(queued)")
    }
}
let (manualOverride, manualOverridePeer) = automaticClient()
_ = manualOverride.link.hold(manualOverridePeer); manualOverride.releaseCallbacks[0](true)
manualOverride.automatic(.window(81)); _ = manualOverride.link.unhold(manualOverridePeer); drain()
let manualWindow = manualOverridePeer.sent.first.flatMap { Wire.decode(SourceRequest.self, from: Data($0.dropFirst(StreamMessage.headerLength))) }
check(manualOverridePeer.sent.count == 1 && manualWindow?.source == .window(81) && manualWindow?.origin == .human,
      "명시적 창 선택은 대기 중 자동 화면을 취소하고 human 요청만 보낸다")
manualOverride.observeVisionDisplays(automaticCatalog(inventoryID: UUID()), from: manualOverridePeer)
check(manualOverride.releaseCallbacks.count == 1, "명시적 사람 선택 뒤에는 초기 자동 의도를 되살리지 않는다")

for kind in ["matching", "mac", "launch", "inventory", "malformed", "oversized"] {
    UserDefaults.standard.values = [:]
    let (client, peer) = client()
    client.session = .init(macID: "0123456789ABCDEF"); client.trustedDisplayPeer = true
    let remembered = VisionDisplaySelection.Remembered(macID: kind == "mac" ? "OTHER" : "0123456789ABCDEF",
        launchID: kind == "launch" ? "OTHER" : "host-launch", inventoryID: kind == "inventory" ? UUID() : inventory, displayID: 22)
    let bytes = kind == "malformed" ? Data([0, 1]) : kind == "oversized" ? Data(repeating: 0, count: 4097) : try! JSONEncoder().encode(remembered)
    UserDefaults.standard.values["SillVerifiedDisplay.0123456789ABCDEF"] = bytes
    client.observeVisionDisplays(automaticCatalog(), from: peer)
    client.releaseCallbacks[0](true); drain()
    let selected = peer.sent.first.flatMap { Wire.decode(DisplaySelection.self, from: Data($0.dropFirst(StreamMessage.headerLength))) }
    check(selected?.displayID == 11 && selected?.origin == .automatic && selected?.selectionRevision == "r0",
          "새 앱 실행은 이전 실행의 저장값보다 현재 main을 우선한다 \(kind)")
}

func confirmedManualDisplay() -> StreamClient {
    let (client, peer) = automaticClient()
    let manual = VisionDisplaySelection.Command(requestID: UUID(), displayID: 22, token: client.visionDisplaySelection.token!)
    check(client.selectVisionDisplay(manual).code == .releasing, "실제 수동 선택은 자동 시작보다 우선한다")
    client.releaseCallbacks.last!(true); drain()
    var shown = automaticCatalog(revision: "manual-r1")
    shown.active = .desktop; shown.activeDisplayID = 22; shown.desktopSelectionRequired = false
    shown.inputGeneration = "manual-shown"; shown.videoEpoch = epoch("manual-shown")
    client.observeVisionDisplays(shown, from: peer)
    client.visionInputBinding = .presented(shown.videoEpoch!)
    client.confirmVisionDisplayPresentation()
    check(client.visionDisplaySelection.lastResult?.code == .observed && !client.visionDisplaySelection.inputBlocked,
          "수동 선택은 catalog와 실제 표시 epoch가 일치해야 확인된다")
    return client
}
func reconnectDisplay(_ client: StreamClient, catalog: WindowList = automaticCatalog()) -> [DisplaySelection] {
    let window = client.visionDisplaySelection.lease!.window
    client.admitVisionDisplays(lease: nil, foreground: false)
    client.connection = nil
    client.visionInputBinding = .awaiting
    let peer = NWConnection(); client.connection = peer
    client.admitVisionDisplays(lease: VisionWindowLease(window: window), foreground: true)
    let releases = client.releaseCallbacks.count
    client.observeVisionDisplays(catalog, from: peer)
    if client.releaseCallbacks.count > releases { client.releaseCallbacks.last!(true); drain() }
    return peer.sent.compactMap { Wire.decode(DisplaySelection.self, from: Data($0.dropFirst(StreamMessage.headerLength))) }
}
let processManual = confirmedManualDisplay()
let processLease = processManual.visionDisplaySelection.lease!
let processReleaseCount = processManual.releaseCallbacks.count
processManual.admitVisionDisplays(lease: processLease, foreground: false)
processManual.admitVisionDisplays(lease: processLease, foreground: true)
check(processManual.releaseCallbacks.count == processReleaseCount && processManual.visionDisplaySelection.observedDisplay == 22,
      "foreground 복귀는 cold start가 아니며 같은 실행의 표시된 수동 선택을 유지한다")
let processRestored = reconnectDisplay(processManual)
check(processRestored.count == 1 && processRestored[0].displayID == 22 && processRestored[0].origin == .automatic &&
      processRestored[0].selectionRevision == "r0" && processRestored[0].inventoryID == inventory,
      "같은 프로세스 재접속은 확인된 수동 화면을 새 peer의 automatic CAS로 복원한다")
let (newProcess, newProcessPeer) = automaticClient()
newProcess.releaseCallbacks.last!(true); drain()
let newProcessSelection = newProcessPeer.sent.first.flatMap { Wire.decode(DisplaySelection.self, from: Data($0.dropFirst(StreamMessage.headerLength))) }
check(newProcessSelection?.displayID == 11, "다른 앱 실행은 이전 프로세스의 수동 화면을 상속하지 않는다")

for boundary in ["mac", "host", "inventory", "removed", "invalid", "source", "admission"] {
    let client = confirmedManualDisplay()
    var current = automaticCatalog()
    switch boundary {
    case "mac": client.session = .init(macID: "OTHER-MAC")
    case "host": current.launchID = "new-host-launch"
    case "inventory": current.displayInventoryID = UUID()
    case "removed": current.displays = [rows[0]]
    case "invalid": current.displays = [rows[0], rows[0]]
    case "source": current.active = .window(81); current.desktopSelectionRequired = false
    default: current = admissionCatalog(current, admission(2, ready: false))!
    }
    let selections = reconnectDisplay(client, catalog: current)
    if ["invalid", "source", "admission"].contains(boundary) {
        check(selections.isEmpty, "재접속도 유효 inventory·빈 source·준비 admission 없이는 전송0 \(boundary)")
    } else {
        check(selections.count == 1 && selections[0].displayID == 11 && selections[0].inventoryID == current.displayInventoryID,
              "같은 프로세스의 기억도 새 Mac·host·inventory·실제 목록을 통과해야 사용한다 \(boundary)")
    }
}
var movedMain = automaticCatalog()
movedMain.displays = rows.map { var row = $0; row.isMain = row.id == 22; return row }
let automaticOnly = startupDisplay
let movedMainSelections = reconnectDisplay(automaticOnly, catalog: movedMain)
check(movedMainSelections.count == 1 && movedMainSelections[0].displayID == 22,
      "이전 자동 선택의 표시는 수동 기억이 아니며 재접속은 현재 main을 사용한다")

let (unconfirmedManual, _) = automaticClient()
let unconfirmedCommand = VisionDisplaySelection.Command(requestID: UUID(), displayID: 22,
    token: unconfirmedManual.visionDisplaySelection.token!)
_ = unconfirmedManual.selectVisionDisplay(unconfirmedCommand)
unconfirmedManual.releaseCallbacks.last!(true); drain()
let unconfirmedRestored = reconnectDisplay(unconfirmedManual)
check(unconfirmedRestored.count == 1 && unconfirmedRestored[0].displayID == 11,
      "제출만 한 수동 화면은 표시 확인 전까지 다음 연결의 기억으로 승격하지 않는다")

var alreadyShown = automaticCatalog(revision: "already-shown")
alreadyShown.active = .desktop; alreadyShown.activeDisplayID = 22; alreadyShown.desktopSelectionRequired = false
alreadyShown.inputGeneration = "already-shown"; alreadyShown.videoEpoch = epoch("already-shown")
let (unchangedManual, _) = automaticClient(alreadyShown)
let unchangedCommand = command(unchangedManual.visionDisplaySelection)
check(unchangedManual.visionDisplaySelection.begin(unchangedCommand, presented: alreadyShown.videoEpoch,
    macID: "0123456789ABCDEF").code == .unchanged, "현재 표시 화면을 실제로 고른 경우에도 수동 선택을 기억한다")
let unchangedRestored = reconnectDisplay(unchangedManual)
check(unchangedRestored.count == 1 && unchangedRestored[0].displayID == 22,
      "변경 없는 수동 선택도 새 사용권의 재접속에서 main보다 우선한다")
let supersededManual = confirmedManualDisplay()
supersededManual.prepareVisionManualSource()
let supersededRestored = reconnectDisplay(supersededManual)
check(supersededRestored.count == 1 && supersededRestored[0].displayID == 11,
      "새 수동 source 의도는 이전 모니터 기억을 재접속으로 되살리지 않는다")
let (forgedAuto, forgedPeer) = client()
let forgedCommand = VisionDisplaySelection.Command(requestID: UUID(), displayID: 11,
    token: forgedAuto.visionDisplaySelection.token!, automaticRevision: "forged")
check(forgedAuto.selectVisionDisplay(forgedCommand).code == .staleScope && forgedAuto.releaseCallbacks.isEmpty && forgedPeer.sent.isEmpty,
      "외부 구조화 명령이 임의 automatic revision으로 준비·해제 효과를 만들지 않는다")
for boundary in ["foreground", "admission", "modal"] {
    let (client, peer) = automaticClient()
    let lease = client.visionDisplaySelection.lease!
    if boundary == "foreground" {
        client.admitVisionDisplays(lease: lease, foreground: false)
        client.admitVisionDisplays(lease: lease, foreground: true)
    } else if boundary == "admission" {
        client.admitVisionDisplays(lease: VisionWindowLease(window: lease.window), foreground: true)
    } else {
        client.setVisionDisplayModal(true); client.setVisionDisplayModal(false)
    }
    check(client.releaseCallbacks.count == 2, "정상 재입장에서는 같은 r0라도 새 사용권의 해제를 다시 확인한다 \(boundary)")
    client.releaseCallbacks[0](true); drain()
    check(peer.sent.isEmpty, "재입장 전 해제 완료는 새 사용권의 요청을 대신 보내지 않는다 \(boundary)")
    client.releaseCallbacks[1](true); drain()
    check(peer.sent.count == 1, "새 사용권의 실제 해제 뒤 한 번만 전송한다 \(boundary)")
}
let (remoteHuman, remoteHumanPeer) = automaticClient()
remoteHuman.releaseCallbacks[0](true); drain()
var remoteHumanCatalog = automaticCatalog(revision: "r1")
remoteHumanCatalog.active = .window(81); remoteHumanCatalog.desktopSelectionRequired = false
remoteHumanCatalog.inputGeneration = "human-window"; remoteHumanCatalog.videoEpoch = epoch("human-window", source: .window(81))
remoteHuman.observeVisionDisplays(remoteHumanCatalog, from: remoteHumanPeer)
remoteHuman.visionInputBinding = .presented(remoteHumanCatalog.videoEpoch!)
remoteHuman.confirmVisionDisplayPresentation()
check(!remoteHuman.visionDisplaySelection.inputBlocked && remoteHuman.visionDisplaySelection.lastResult?.code == .sourceChanged && UserDefaults.standard.values.isEmpty,
      "다른 사람 선택의 실제 표시를 따라가되 자동 선택 성공이나 모니터 저장으로 위조하지 않는다")

for stale in [false, true] {
    let (client, peer) = automaticClient()
    _ = client.link.hold(peer); client.releaseCallbacks[0](true)
    let oldDeadline = client.visionDisplayDeadline!
    let token = client.visionDisplaySelection.token!
    let manualToken = stale ? VisionDisplaySelection.Token(peerEpoch: token.peerEpoch, window: token.window,
        admission: token.admission, inventory: token.inventory, revision: token.revision + 1) : token
    let human = VisionDisplaySelection.Command(requestID: UUID(), displayID: 22, token: manualToken)
    let result = client.selectVisionDisplay(human)
    _ = client.link.unhold(peer); drain()
    check(peer.sent.isEmpty && oldDeadline.isCancelled,
          "직접 수동 모니터 명령은 거절돼도 이전 자동 큐와 deadline을 취소한다 \(stale)")
    if stale {
        check(result.code == .staleScope && client.releaseCallbacks.count == 1,
              "stale 수동 명령은 새 해제 효과를 만들지 않는다")
    } else {
        check(result.code == .releasing && client.releaseCallbacks.count == 2,
              "유효 수동 모니터는 독립적인 새 입력 해제를 기다린다")
        client.releaseCallbacks[1](true); drain()
        let sent = peer.sent.first.flatMap { Wire.decode(DisplaySelection.self, from: Data($0.dropFirst(StreamMessage.headerLength))) }
        check(peer.sent.count == 1 && sent?.origin == .human && sent?.displayID == 22,
              "직접 수동 해제가 끝난 뒤 human 모니터 명령만 한 번 보낸다")
    }
}
for malformed in ["duplicate", "inventory", "capability", "required"] {
    let (client, peer) = automaticClient()
    client.releaseCallbacks[0](true); drain()
    var display = automaticCatalog(revision: "r1")
    display.active = .desktop; display.activeDisplayID = 11; display.desktopSelectionRequired = false
    display.inputGeneration = "invalid-catalog"; display.videoEpoch = epoch("invalid-catalog")
    switch malformed {
    case "duplicate": display.displays = [rows[0], rows[0]]
    case "inventory": display.displayInventoryID = nil
    case "capability": display.displaySelection = 2
    default: display.desktopSelectionRequired = true
    }
    client.observeVisionDisplays(display, from: peer)
    client.visionInputBinding = .presented(display.videoEpoch!); client.confirmVisionDisplayPresentation()
    check(client.visionDisplaySelection.inputBlocked && UserDefaults.standard.values.isEmpty,
          "표시 epoch만 맞아도 잘못된 desktop 목록은 입력·저장을 수용하지 않는다 \(malformed)")
}

let (blockedSelection, blockedSelectionPeer) = automaticClient(admissionCatalog(automaticCatalog(), admission(1, ready: false))!)
check(blockedSelection.releaseCallbacks.isEmpty && blockedSelectionPeer.sent.isEmpty,
      "보호 준비 중에는 자동 선택의 해제와 전송 기회를 소모하지 않는다")
let readySelection = admissionCatalog(automaticCatalog(), admission(2))!
blockedSelection.observeVisionDisplays(readySelection, from: blockedSelectionPeer)
check(blockedSelection.releaseCallbacks.count == 1, "같은 inventory의 새 허용 세대에서 자동 선택을 시작한다")
blockedSelection.observeVisionDisplays(readySelection, from: blockedSelectionPeer)
check(blockedSelection.releaseCallbacks.count == 1, "같은 허용 세대의 반복 목록은 해제를 중복 요청하지 않는다")
if blockedSelection.releaseCallbacks.count == 1 { blockedSelection.releaseCallbacks[0](true); drain() }
check(blockedSelectionPeer.sent.count == 1, "새 허용 세대는 기존 입력 해제 뒤 한 번만 전송한다")

let (coalescedSelection, coalescedPeer) = automaticClient()
coalescedSelection.releaseCallbacks[0](true); drain()
let otherRemembered = VisionDisplaySelection.Remembered(macID: "0123456789ABCDEF", launchID: "host-launch", inventoryID: inventory, displayID: 22)
UserDefaults.standard.values["SillVerifiedDisplay.0123456789ABCDEF"] = try! JSONEncoder().encode(otherRemembered)
coalescedSelection.observeVisionDisplays(admissionCatalog(automaticCatalog(), admission(3))!, from: coalescedPeer)
check(coalescedSelection.releaseCallbacks.count == 2,
      "중간 불가 목록이 생략돼도 새 허용 세대에서 미확인 원래 선택을 재개한다")
if coalescedSelection.releaseCallbacks.count == 2 { coalescedSelection.releaseCallbacks[1](true); drain() }
check(coalescedPeer.sent.count == 2, "미확인 선택은 새 허용 세대에만 한 번 재제출한다")
coalescedSelection.observeVisionDisplays(admissionCatalog(automaticCatalog(), admission(3))!, from: coalescedPeer)
check(coalescedSelection.releaseCallbacks.count == 2 && coalescedPeer.sent.count == 2,
      "같은 세대의 반복 목록은 재전송하지 않는다")
let recoveredSelections = coalescedPeer.sent.compactMap { Wire.decode(DisplaySelection.self, from: Data($0.dropFirst(StreamMessage.headerLength))) }
check(recoveredSelections.count == 2 && recoveredSelections.allSatisfy { $0.displayID == 11 && $0.inventoryID == inventory && $0.selectionRevision == "r0" && $0.origin == .automatic },
      "재개는 원래 모니터와 inventory와 CAS와 자동 의도를 유지한다")

for invalidAdmission: [String: Any]? in [nil, admission(1, ready: false),
    ["schemaVersion": 2, "generation": 1, "ready": true], admission(0), admission(9_007_199_254_740_992),
    ["schemaVersion": 1, "generation": true, "ready": true],
    ["schemaVersion": 1, "generation": 1.5, "ready": true],
    ["schemaVersion": 1, "generation": 1, "ready": 1],
    ["schemaVersion": 1, "generation": "1", "ready": true]] {
    if let catalog = admissionCatalog(automaticCatalog(), invalidAdmission) {
        let (client, peer) = automaticClient(catalog)
        check(client.releaseCallbacks.isEmpty && peer.sent.isEmpty, "미확인·잘못된 선택 허가로 자동 효과를 만들지 않는다")
    } else { check(true, "잘못된 선택 허가는 원본 DTO에서 거부한다") }
}
let (backwardSelection, backwardPeer) = automaticClient(admissionCatalog(automaticCatalog(), admission(5, ready: false))!)
backwardSelection.observeVisionDisplays(admissionCatalog(automaticCatalog(), admission(4))!, from: backwardPeer)
check(backwardSelection.releaseCallbacks.isEmpty, "역행한 허용 세대로 자동 선택을 만들지 않는다")
backwardSelection.observeVisionDisplays(admissionCatalog(automaticCatalog(), admission(5))!, from: backwardPeer)
check(backwardSelection.releaseCallbacks.isEmpty, "같은 세대의 상충한 ready 값은 허가로 사용하지 않는다")
backwardSelection.observeVisionDisplays(admissionCatalog(automaticCatalog(), admission(6))!, from: backwardPeer)
check(backwardSelection.releaseCallbacks.count == 1, "상충 뒤의 새 정상 세대에서만 자동 선택을 진행한다")

let (manualStop, manualStopPeer) = automaticClient()
manualStop.releaseCallbacks[0](true); drain()
manualStop.automatic(.none)
manualStop.observeVisionDisplays(admissionCatalog(automaticCatalog(), admission(3))!, from: manualStopPeer)
check(manualStop.releaseCallbacks.count == 1, "사람이 화면 없음을 고르면 새 허용 세대가 자동 의도를 되살리지 않는다")
let (changedCAS, changedCASPeer) = automaticClient()
changedCAS.releaseCallbacks[0](true); drain()
changedCAS.observeVisionDisplays(admissionCatalog(automaticCatalog(revision: "r1"), admission(3))!, from: changedCASPeer)
check(changedCAS.releaseCallbacks.count == 1, "다른 선택 CAS에서는 새 허용 세대로 재기준화하지 않는다")

let (queuedRevocation, queuedRevocationPeer) = automaticClient()
_ = queuedRevocation.link.hold(queuedRevocationPeer)
queuedRevocation.releaseCallbacks[0](true)
queuedRevocation.observeVisionDisplays(admissionCatalog(automaticCatalog(), admission(2, ready: false))!, from: queuedRevocationPeer)
_ = queuedRevocation.link.unhold(queuedRevocationPeer); drain()
check(queuedRevocationPeer.sent.isEmpty && queuedRevocation.visionDisplaySelection.pending == nil,
      "준비 허가가 회수되면 실제 SessionLink 보류 티켓을 취소한다")
queuedRevocation.observeVisionDisplays(admissionCatalog(automaticCatalog(), admission(3))!, from: queuedRevocationPeer)
check(queuedRevocation.releaseCallbacks.count == 2, "새 허용 세대는 폐기된 큐의 입력 해제를 재사용하지 않는다")
if queuedRevocation.releaseCallbacks.count == 2 { queuedRevocation.releaseCallbacks[1](true); drain() }
check(queuedRevocationPeer.sent.count == 1, "큐 폐기 뒤 새 세대의 원래 선택만 한 번 전송한다")

let (invalidatedCatalog, invalidatedPeer) = automaticClient()
invalidatedCatalog.invalidateVisionDisplayCatalog(from: NWConnection())
check(invalidatedCatalog.visionDisplaySelection.pending != nil, "다른 연결의 잘못된 목록은 현재 선택을 취소하지 않는다")
invalidatedCatalog.invalidateVisionDisplayCatalog(from: invalidatedPeer)
invalidatedCatalog.releaseCallbacks[0](true); drain()
check(invalidatedCatalog.visionDisplaySelection.catalog == nil && invalidatedPeer.sent.isEmpty,
      "현재 연결의 목록 해석 실패는 선택 범위와 늦은 해제 콜백을 폐기한다")
invalidatedCatalog.observeVisionDisplays(automaticCatalog(), from: invalidatedPeer)
check(invalidatedCatalog.releaseCallbacks.count == 1, "목록 복구만으로 이미 사용한 허용 세대를 재사용하지 않는다")
invalidatedCatalog.observeVisionDisplays(admissionCatalog(automaticCatalog(), admission(3))!, from: invalidatedPeer)
check(invalidatedCatalog.releaseCallbacks.count == 2, "목록 복구 뒤 새 허용 세대에서만 원래 선택을 재개한다")

let (changedRows, changedRowsPeer) = automaticClient()
changedRows.releaseCallbacks[0](true); drain()
var changedRowsCatalog = admissionCatalog(automaticCatalog(), admission(3))!
changedRowsCatalog.displays = [rows[0]]
changedRows.observeVisionDisplays(changedRowsCatalog, from: changedRowsPeer)
check(changedRows.releaseCallbacks.count == 1, "같은 inventory 식별자라도 원래 모니터 목록이 바뀌면 재개하지 않는다")

let (manualOnly, manualOnlyPeer) = automaticClient(admissionCatalog(automaticCatalog(), nil)!)
check(manualOnly.releaseCallbacks.isEmpty, "준비 신호가 없는 옛 호스트에는 자동 선택을 보내지 않는다")
_ = manualOnly.selectVisionDisplay(command(manualOnly.visionDisplaySelection))
check(manualOnly.releaseCallbacks.count == 1, "준비 신호가 없어도 명시적 수동 모니터 선택은 기존 해제 경로를 유지한다")
if manualOnly.releaseCallbacks.count == 1 { manualOnly.releaseCallbacks[0](true); drain() }
check(manualOnlyPeer.sent.count == 1, "명시적 수동 선택은 기존 서버 guard에 제출한다")

let (networkFailure, networkFailurePeer) = automaticClient()
let malformedQueued = DispatchSemaphore(value: 0)
DispatchQueue.global().async {
    networkFailure.receiveMalformedWindowList(from: networkFailurePeer)
    malformedQueued.signal()
}
check(malformedQueued.wait(timeout: .now() + 1) == .success, "실제 해석 실패 분기를 네트워크 큐에서 실행한다")
drain()
networkFailure.releaseCallbacks[0](true); drain()
check(networkFailure.visionDisplaySelection.catalog == nil && networkFailurePeer.sent.isEmpty,
      "실제 네트워크 분기는 메인 큐에서 선택을 무효화하고 늦은 콜백을 폐기한다")

let (lateInvalidation, lateInvalidationPeer) = automaticClient()
let oldInvalidationQueued = DispatchSemaphore(value: 0)
DispatchQueue.global().async {
    lateInvalidation.receiveMalformedWindowList(from: lateInvalidationPeer)
    oldInvalidationQueued.signal()
}
check(oldInvalidationQueued.wait(timeout: .now() + 1) == .success, "이전 연결의 실패 처리를 메인 큐에 보류한다")
let replacementDisplayPeer = NWConnection()
lateInvalidation.connection = replacementDisplayPeer
lateInvalidation.observeVisionDisplays(automaticCatalog(), from: replacementDisplayPeer)
let replacementCommand = lateInvalidation.visionDisplaySelection.pending?.command
drain()
check(replacementCommand != nil && lateInvalidation.visionDisplaySelection.pending?.command == replacementCommand,
      "이전 연결의 늦은 실패 처리가 새 연결의 선택을 취소하지 않는다")


func stableCatalog(_ catalog: WindowList, identities: [String?]) -> WindowList {
    var object = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(catalog)) as! [String: Any]
    var displays = object["displays"] as! [[String: Any]]
    for index in displays.indices { displays[index]["stableIdentity"] = identities[index] }
    object["displays"] = displays
    return try! JSONDecoder().decode(WindowList.self, from: JSONSerialization.data(withJSONObject: object))
}
let physicalA = "cgdisplay:11111111-1111-1111-1111-111111111111"
let physicalB = "cgdisplay:22222222-2222-2222-2222-222222222222"
var independentCatalog = stableCatalog(automaticCatalog(), identities: [physicalA, physicalB])
independentCatalog.independentStreams = 1
independentCatalog.sourceSelectionEffects = 0
var chooserModel = model()
chooserModel.observe(.init(independentCatalog))
let targetA = chooserModel.windowTarget(macID: "mac-A", displayID: 11)!
let targetB = chooserModel.windowTarget(macID: "mac-A", displayID: 22)!
check(targetA != targetB && Set([targetA, targetB]).count == 2, "two actual display identities yield distinct window values")
let restoredB = try! JSONDecoder().decode(VisionDisplaySelection.WindowTarget.self, from: JSONEncoder().encode(targetB))
check(restoredB == targetB, "close and reopen retains exact target identity")
check(!targetB.matches(macID: "mac-B", catalog: .init(independentCatalog)), "same display number on another Mac never matches")
var newerHost = independentCatalog; newerHost.launchID = "replacement-host"
check(targetB.matches(macID: "mac-A", catalog: .init(newerHost)), "host restart revalidates the unique physical identity")
var newerInventory = independentCatalog; newerInventory.displayInventoryID = UUID()
check(targetB.matches(macID: "mac-A", catalog: .init(newerInventory)), "changed inventory revalidates the unique physical identity")
var noIndependence = independentCatalog; noIndependence.independentStreams = nil
chooserModel.observe(.init(noIndependence))
check(chooserModel.windowTarget(macID: "mac-A", displayID: 22) == nil, "displaySelection alone cannot offer independent windows")
noIndependence.independentStreams = 1; noIndependence.sourceSelectionEffects = 1
chooserModel.observe(.init(noIndependence))
check(!chooserModel.independentWindowsAvailable, "shared source effects refuse independent window creation")
let (unsupportedPinned, unsupportedPeer) = client()
unsupportedPinned.session = .init(macID: "mac-A"); unsupportedPinned.trustedDisplayPeer = true
unsupportedPinned.visionDisplaySelection.windowTarget = targetB
unsupportedPinned.observeVisionDisplays(noIndependence, from: unsupportedPeer)
check(unsupportedPinned.releaseCallbacks.isEmpty && unsupportedPeer.sent.isEmpty,
      "pinned reconnect never requests a display on a host with shared source effects")
let unsupportedCommand = VisionDisplaySelection.Command(requestID: UUID(), displayID: 22, token: unsupportedPinned.visionDisplaySelection.token!)
check(unsupportedPinned.visionDisplaySelection.preview(unsupportedCommand).code == .unsupportedCapability,
      "manual pinned selection also refuses host independence downgrade")
let (windowA, peerA) = client()
let (windowB, peerB) = client()
for (window, target, peer) in [(windowA, targetA, peerA), (windowB, targetB, peerB)] {
    window.session = .init(macID: "mac-A"); window.trustedDisplayPeer = true
    window.visionDisplaySelection.windowTarget = target
    window.observeVisionDisplays(independentCatalog, from: peer)
}
check(windowA.visionDisplaySelection.pending?.command.displayID == 11 &&
      windowB.visionDisplaySelection.pending?.command.displayID == 22, "each real adapter requests its pinned display rather than main")
windowA.releaseCallbacks[0](true); windowB.releaseCallbacks[0](true); drain()
let selectedA = peerA.sent.compactMap { Wire.decode(DisplaySelection.self, from: Data($0.dropFirst(StreamMessage.headerLength))) }.last
let selectedB = peerB.sent.compactMap { Wire.decode(DisplaySelection.self, from: Data($0.dropFirst(StreamMessage.headerLength))) }.last
check(selectedA?.displayID == 11 && selectedB?.displayID == 22, "two window peers submit different display IDs on the existing wire")
let beforeCloseB = windowB.visionDisplaySelection.pending?.command
windowA.admitVisionDisplays(lease: nil, foreground: false)
windowA.connection = nil
check(windowB.visionDisplaySelection.pending?.command == beforeCloseB, "closing A does not cancel B selection")
let targetEpoch = epoch("target-B")
var presentedB = independentCatalog
presentedB.active = .desktop; presentedB.activeDisplayID = 22
presentedB.desktopSelectionRequired = false; presentedB.inputGeneration = "target-B"; presentedB.videoEpoch = targetEpoch
windowB.observeVisionDisplays(presentedB, from: peerB)
windowB.visionInputBinding = .presented(targetEpoch)
windowB.confirmVisionDisplayPresentation()
check(windowB.visionDisplaySelection.windowTargetPresented(macID: "mac-A", epoch: targetEpoch), "target admits only matching catalog and presented epoch")
var swapped = presentedB; swapped.activeDisplayID = 11
windowB.observeVisionDisplays(swapped, from: peerB)
check(!windowB.visionDisplaySelection.windowTargetPresented(macID: "mac-A", epoch: targetEpoch), "source replacement hides foreign display even with a presented epoch")
let wrongPinnedCommand = VisionDisplaySelection.Command(requestID: UUID(), displayID: 11, token: windowB.visionDisplaySelection.token!)
check(windowB.visionDisplaySelection.preview(wrongPinnedCommand).code == .ready, "fresh manual selection can retarget a pinned window")
let (reopenedB, reopenedPeer) = client()
reopenedB.session = .init(macID: "mac-A"); reopenedB.trustedDisplayPeer = true
reopenedB.visionDisplaySelection.windowTarget = restoredB
reopenedB.observeVisionDisplays(independentCatalog, from: reopenedPeer)
check(reopenedB.visionDisplaySelection.pending?.command.displayID == 22, "reopened window selects B rather than preferred main")
reopenedB.connection = nil
check(reopenedB.visionDisplaySelection.windowTarget == targetB && reopenedB.visionDisplaySelection.catalog == nil,
      "disconnect clears catalog and preserves only explicit target intent")

var physicalCatalog = stableCatalog(independentCatalog, identities: [physicalA, physicalB])
var recovery = model(); recovery.observe(.init(physicalCatalog))
let persistentB = recovery.windowTarget(macID: "mac-A", displayID: 22)!
recovery.windowTarget = persistentB
var changedC = physicalCatalog
changedC.displayInventoryID = UUID()
changedC.displays!.append(DisplayInfo(id: 33, name: "C", width: 1920, height: 1080, isMain: false))
changedC.active = .desktop; changedC.activeDisplayID = 22; changedC.desktopSelectionRequired = false
let keptEpoch = epoch("kept-B"); changedC.inputGeneration = "kept-B"; changedC.videoEpoch = keptEpoch
recovery.observe(.init(changedC))
check(recovery.windowTargetPresented(macID: "mac-A", epoch: keptEpoch), "P1 unrelated C inventory keeps B presented")
var restart = physicalCatalog
restart.launchID = "new-host"; restart.displayInventoryID = UUID(); restart.displays![1].id = 222
check(persistentB.matches(macID: "mac-A", catalog: .init(restart)), "P1 stable B survives host restart and numeric reassignment")
recovery.observe(.init(restart))
check(recovery.automaticCommand(macID: "mac-A")?.displayID == 222, "P1 recovery requests current numeric B with fresh admission")
let freshB = recovery.windowTarget(macID: "mac-A", displayID: 222)!
check(freshB == persistentB && Set([freshB, persistentB]).count == 1, "P1 window dedup ignores ephemeral inventory and launch")
var removed = restart; removed.displayInventoryID = UUID(); removed.displays!.removeLast()
check(!persistentB.matches(macID: "mac-A", catalog: .init(removed)), "P1 removed B stays blocked")
var duplicate = restart; duplicate.displayInventoryID = UUID(); duplicate.displays![0].id = 333
duplicate = stableCatalog(duplicate, identities: [physicalB, physicalB])
check(!persistentB.matches(macID: "mac-A", catalog: .init(duplicate)), "P1 duplicate stable identity cannot auto-restore")
var legacyCatalog = stableCatalog(independentCatalog, identities: [nil, nil])
var legacyRecovery = model(); legacyRecovery.observe(.init(legacyCatalog))
let legacyTarget = legacyRecovery.windowTarget(macID: "mac-A", displayID: 22)!
legacyRecovery.windowTarget = legacyTarget
check(legacyRecovery.automaticCommand(macID: "mac-A") == nil, "P1 legacy target has no automatic restoration authority")
legacyCatalog.displayInventoryID = UUID()
legacyRecovery.observe(.init(legacyCatalog))
let freshLegacy = command(legacyRecovery)
check(legacyRecovery.begin(freshLegacy, macID: "mac-A").code == .releasing, "P1 legacy fresh explicit selection recovers existing window")
var foreign = model(); foreign.windowTarget = targetB; foreign.observe(.init(newerInventory))
check(foreign.begin(command(foreign), macID: "mac-B").code == .staleScope, "P1 explicit recovery cannot switch authenticated Mac")

let (recoveringClient, recoveringPeer) = client()
recoveringClient.session = .init(macID: "mac-A"); recoveringClient.trustedDisplayPeer = true
recoveringClient.visionDisplaySelection.windowTarget = persistentB
recoveringClient.observeVisionDisplays(physicalCatalog, from: recoveringPeer)
recoveringClient.releaseCallbacks.last!(true); drain()
let originalEpoch = epoch("original-B")
var currentB = physicalCatalog; currentB.active = .desktop; currentB.activeDisplayID = 22
currentB.desktopSelectionRequired = false; currentB.inputGeneration = "original-B"; currentB.videoEpoch = originalEpoch
recoveringClient.observeVisionDisplays(currentB, from: recoveringPeer)
recoveringClient.visionInputBinding = .presented(originalEpoch); recoveringClient.confirmVisionDisplayPresentation()
check(!recoveringClient.visionDisplaySelection.inputBlocked, "P1 original B request completes through production adapter")
recoveringClient.observeVisionDisplays(changedC, from: recoveringPeer)
recoveringClient.visionInputBinding = .presented(keptEpoch); recoveringClient.confirmVisionDisplayPresentation()
check(recoveringClient.visionDisplaySelection.windowTargetPresented(macID: "mac-A", epoch: keptEpoch) &&
      !recoveringClient.visionDisplaySelection.inputBlocked, "P1 unrelated C preserves B video and input through production adapter")
recoveringClient.observeVisionDisplays(restart, from: recoveringPeer)
check(recoveringClient.visionDisplaySelection.pending?.command.displayID == 222, "P1 same window automatically requests reassigned B after restart")
recoveringClient.releaseCallbacks.last!(true); drain()
let restartedEpoch = epoch("restarted-B")
restart.active = .desktop; restart.activeDisplayID = 222; restart.desktopSelectionRequired = false
restart.inputGeneration = "restarted-B"; restart.videoEpoch = restartedEpoch
recoveringClient.observeVisionDisplays(restart, from: recoveringPeer)
check(!recoveringClient.visionDisplaySelection.windowTargetPresented(macID: "mac-A", epoch: keptEpoch), "P1 old epoch never admits restarted B")
recoveringClient.visionInputBinding = .presented(restartedEpoch); recoveringClient.confirmVisionDisplayPresentation()
check(recoveringClient.visionDisplaySelection.windowTargetPresented(macID: "mac-A", epoch: restartedEpoch) &&
      !recoveringClient.visionDisplaySelection.inputBlocked, "P1 same adapter converges recovered B on current epoch")
recoveringClient.observeVisionDisplays(legacyCatalog, from: recoveringPeer)
check(!recoveringClient.visionDisplaySelection.windowTargetPresented(macID: "mac-A", epoch: restartedEpoch), "P1 absent stable B stays blocked")
let explicitLegacy = command(recoveringClient.visionDisplaySelection)
check(recoveringClient.selectVisionDisplay(explicitLegacy).code == .releasing, "P1 latest explicit choice recovers same existing window")
recoveringClient.releaseCallbacks.last!(true); drain()
var legacyPresented = legacyCatalog; let legacyEpoch = epoch("legacy-fresh")
legacyPresented.active = .desktop; legacyPresented.activeDisplayID = 22; legacyPresented.desktopSelectionRequired = false
legacyPresented.inputGeneration = "legacy-fresh"; legacyPresented.videoEpoch = legacyEpoch
recoveringClient.observeVisionDisplays(legacyPresented, from: recoveringPeer)
recoveringClient.visionInputBinding = .presented(legacyEpoch); recoveringClient.confirmVisionDisplayPresentation()
check(recoveringClient.visionDisplaySelection.windowTargetPresented(macID: "mac-A", epoch: legacyEpoch) &&
      !recoveringClient.visionDisplaySelection.inputBlocked, "P1 explicit legacy recovery completes without reopening a window")
recoveringClient.bindVisionDisplays(to: nil)
recoveringClient.observeVisionDisplays(legacyPresented, from: recoveringPeer)
check(!recoveringClient.visionDisplaySelection.windowTargetPresented(macID: "mac-A", epoch: legacyEpoch), "P1 legacy manual admission never survives peer replacement")

var openingIntents = VisionDisplaySelection.OpeningIntents()
let openingTarget = openingIntents.issue(legacyTarget, now: 100)!
check(openingIntents.consume(openingTarget, now: 101), "explicit window opening is consumed once")
check(!openingIntents.consume(openingTarget, now: 102), "window opening replay has no authority")
let expiredOpening = openingIntents.issue(legacyTarget, now: 103)!
check(!openingIntents.consume(expiredOpening, now: 118), "expired window opening cannot authorize restored scene")
let alteredOpening = openingIntents.issue(legacyTarget, now: 120)!
var alteredTarget = alteredOpening
alteredTarget = .init(macID: "foreign-Mac", launchID: alteredTarget.launchID,
                      inventoryID: alteredTarget.inventoryID, displayID: alteredTarget.displayID,
                      stableDisplayIdentity: nil, openingID: alteredTarget.openingID)
check(!openingIntents.consume(alteredTarget, now: 121), "opening cannot be reassigned to another Mac")

let newVirtual = StreamClient()
newVirtual.session = .init(macID: "mac-A"); newVirtual.trustedDisplayPeer = true
newVirtual.visionDisplaySelection.windowTarget = openingTarget
newVirtual.visionDisplaySelection.admitInitialWindowSelection(openingTarget)
let virtualPeer = NWConnection(); newVirtual.connection = virtualPeer
newVirtual.admitVisionDisplays(lease: VisionWindowLease(window: UUID()), foreground: true)
var initialVirtualCatalog = legacyCatalog
initialVirtualCatalog.active = .none
initialVirtualCatalog.launchID = openingTarget.launchID
initialVirtualCatalog.displayInventoryID = openingTarget.inventoryID
newVirtual.observeVisionDisplays(initialVirtualCatalog, from: virtualPeer)
check(newVirtual.visionDisplaySelection.pending?.command.displayID == 22,
      "first explicit virtual window requests its chosen screen without a second selection")
newVirtual.releaseCallbacks.last!(true); drain()
var freshVirtualPresented = legacyPresented
freshVirtualPresented.launchID = openingTarget.launchID
freshVirtualPresented.displayInventoryID = openingTarget.inventoryID
newVirtual.observeVisionDisplays(freshVirtualPresented, from: virtualPeer)
newVirtual.visionInputBinding = .presented(legacyEpoch); newVirtual.confirmVisionDisplayPresentation()
check(newVirtual.visionDisplaySelection.windowTargetPresented(macID: "mac-A", epoch: legacyEpoch),
      "first virtual window admits only its freshly observed video epoch")
newVirtual.bindVisionDisplays(to: nil)
newVirtual.observeVisionDisplays(initialVirtualCatalog, from: virtualPeer)
check(newVirtual.visionDisplaySelection.pending == nil,
      "virtual opening authority does not survive peer replacement")

var retarget = model(); retarget.windowTarget = persistentB
retarget.observe(.init(currentB))
let toA = command(retarget, 11)
check(retarget.begin(toA, macID: "mac-A").code == .releasing && retarget.windowTarget?.displayID == 11,
      "valid B window accepts explicit A through the normal release transaction")
check(!retarget.windowTargetPresented(macID: "mac-A", epoch: originalEpoch),
      "explicit retarget never admits the old B image as A")

// Real adapter + SessionLink with the actual typed registry admission boundary.
let (guarded, guardedPeer) = client()
guarded.session = .init(macID: "mac-A"); guarded.trustedDisplayPeer = true
guarded.visionDisplaySelection.windowTarget = persistentB
guarded.observeVisionDisplays(currentB, from: guardedPeer)
guarded.visionInputBinding = .presented(originalEpoch)
guarded.confirmVisionDisplayPresentation()
guarded.cancelVisionDisplaySelection()
var admitted = VisionMonitorWindows()
let guardedLease = guarded.visionDisplaySelection.lease!
let otherLease = VisionWindowLease(window: UUID())
_ = admitted.claim(persistentB, scene: .primary, lease: guardedLease, now: 1)
let occupiedA = guarded.visionDisplaySelection.windowTarget(macID: "mac-A", displayID: 11)!
_ = admitted.claim(occupiedA, scene: .left, lease: otherLease, now: 1)
guarded.visionDisplayTargetAdmission = { admitted.update($0, lease: guardedLease, now: 20) }
let beforeTarget = guarded.visionDisplaySelection.windowTarget
let beforeToken = guarded.visionDisplaySelection.token
let beforeBlocked = guarded.visionDisplaySelection.inputBlocked
let beforeCallbacks = guarded.releaseCallbacks.count
let beforeSent = guardedPeer.sent.count
let occupiedCommand = command(guarded.visionDisplaySelection, 11)
check(guarded.selectVisionDisplay(occupiedCommand).code == .displayInUse, "P2-001 real adapter explicitly rejects occupied display")
check(guarded.visionDisplaySelection.windowTarget == beforeTarget && guarded.visionDisplaySelection.token == beforeToken &&
      guarded.visionDisplaySelection.inputBlocked == beforeBlocked,
      "P2-001 rejection preserves selected target, admission, and recovery state")
check(guarded.releaseCallbacks.count == beforeCallbacks && guardedPeer.sent.count == beforeSent,
      "P2-001 duplicate rejected before input-release callback or wire submission")
check(guarded.selectVisionDisplay(occupiedCommand).code == .displayInUse && guarded.releaseCallbacks.count == beforeCallbacks,
      "P2-001 duplicate rejection remains idempotent")
_ = admitted.release(otherLease)
let availableCommand = command(guarded.visionDisplaySelection, 11)
check(guarded.selectVisionDisplay(availableCommand).code == .releasing &&
      admitted.contains(occupiedA, now: 20) && !admitted.contains(persistentB, now: 20),
      "P2-001 accepted retarget atomically updates registry before actual source submission")
guarded.releaseCallbacks.last!(true); drain()
check(guardedPeer.sent.count > beforeSent, "P2-001 now-free target follows existing SessionLink submission")

print("RESULT_ASSERTIONS \(assertions)")
exit(failures == 0 ? 0 : 1)

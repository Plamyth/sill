import Foundation
import StreamProtocol

setbuf(stdout, nil)
var assertions = 0
var failures = 0
func check(_ value: @autoclosure () -> Bool, _ label: String) {
    assertions += 1
    if !value() { print("FAIL \(label)"); failures += 1 }
}
let inventory = UUID()
func monitor(_ id: UInt32, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
             pixels: (Int, Int)? = nil) -> DisplayInfo {
    .init(id: id, name: "원본 모니터 \(id)", width: pixels?.0 ?? Int(w), height: pixels?.1 ?? Int(h),
          isMain: id == 1, role: "physical", stableIdentity: "cgdisplay:\(id)",
          bounds: .init(x: x, y: y, width: w, height: h))
}
let displays = [monitor(1, 0, 0, 1440, 900, pixels: (2880, 1800)),
                monitor(2, -900, 0, 900, 1440), monitor(3, 0, -900, 1440, 900),
                monitor(4, 1440, 0, 1920, 1080)]
func list(_ displays: [DisplayInfo], inventory: UUID = inventory, active: UInt32 = 1, generation: String = "lane-1") -> WindowList {
    var list = WindowList(macName: "Mac", windows: [], active: .desktop)
    list.displaySelection = 1; list.independentStreams = 1; list.sourceSelectionEffects = 0
    list.displays = displays; list.displayInventoryID = inventory; list.launchID = "launch"
    list.activeDisplayID = active; list.inputGeneration = generation
    let display = displays.first { $0.id == active }!
    let b = display.bounds ?? .init(x: 0, y: 0, width: Double(display.width), height: Double(display.height))
    list.videoEpoch = .init(id: UUID(), generation: generation, source: .desktop,
                           geometry: .init(x: b.x, y: b.y, width: b.width, height: b.height),
                           width: display.width, height: display.height)
    return list
}
func selection(_ displays: [DisplayInfo] = displays) -> VisionDisplaySelection {
    var result = VisionDisplaySelection()
    result.bind(peerEpoch: UUID())
    result.admit(lease: .init(window: UUID()), foreground: true)
    result.observe(.init(list(displays)))
    return result
}
var selected = selection()
let targets = displays.map { selected.windowTarget(macID: "mac", displayID: $0.id)! }
let layout = VisionSpatialMonitorLayout(selection: selected, macID: "mac")!
check(layout.inventoryID == inventory && Set(layout.panels.map(\.target)).count == 4, "four distinct physical targets")
check(layout.direction(of: targets[1], relativeTo: targets[0]) == .left, "negative origin portrait left")
check(layout.direction(of: targets[2], relativeTo: targets[0]) == .above, "above placement")
check(layout.direction(of: targets[3], relativeTo: targets[0]) == .right, "right placement")
let below = selection([displays[0], monitor(5, 0, 900, 1440, 900)])
check(VisionSpatialMonitorLayout(selection: below, macID: "mac")!.direction(of: below.windowTarget(macID: "mac", displayID: 5)!, relativeTo: targets[0]) == .below, "below placement")
check(layout.panels[0].bounds.width == 1440 && displays[0].width == 2880, "HiDPI geometry distinct from video pixels")
for panel in layout.panels {
    let r = panel.normalizedRect
    check(r.x >= 0 && r.y >= 0 && r.x + r.width <= 1.0000001 && r.y + r.height <= 1.0000001, "normalized actual arrangement")
}
check(layout.panels[1].normalizedRect.x == 0, "left panel normalized from negative CG origin")
var invalid = displays
invalid[1].bounds = nil
check(VisionSpatialMonitorLayout(selection: selection(invalid), macID: "mac") == nil, "unknown geometry never falls back to name or ID")
invalid = displays; invalid[1].bounds = displays[0].bounds
check(VisionSpatialMonitorLayout(selection: selection(invalid), macID: "mac") == nil, "mirrored and overlapping displays rejected")
invalid = displays; invalid[1].stableIdentity = invalid[0].stableIdentity
check(VisionSpatialMonitorLayout(selection: selection(invalid), macID: "mac") == nil, "duplicate stable identity rejected")
for bad in [DisplayBounds(x: .infinity, y: 0, width: 1, height: 1), .init(x: 0, y: 0, width: .nan, height: 1),
            .init(x: 0, y: 0, width: 0, height: 1), .init(x: 0, y: 0, width: 32769, height: 1)] {
    check(!bad.isValid, "invalid bounds wire contract")
}
invalid = [monitor(1, Double.greatestFiniteMagnitude, 0, 1440, 900)]
check(VisionSpatialMonitorLayout(selection: selection(invalid), macID: "mac") == nil, "extreme origin cannot collapse extent")
invalid = [monitor(1, -Double.greatestFiniteMagnitude, 0, 1440, 900), monitor(2, Double.greatestFiniteMagnitude, 0, 900, 1440)]
check(VisionSpatialMonitorLayout(selection: selection(invalid), macID: "mac") == nil, "overflow cannot become layout")
let diagonal = selection([displays[0], monitor(2, -900, -900, 900, 900)])
check(VisionSpatialMonitorLayout(selection: diagonal, macID: "mac")!.direction(of: targets[1], relativeTo: targets[0]) == nil, "diagonal remains default")
let data = try! JSONEncoder().encode(displays[0])
check(try! JSONDecoder().decode(DisplayInfo.self, from: data) == displays[0], "bounds wire roundtrip")
let old = Data(#"{"id":1,"name":"원본","width":1920,"height":1080,"isMain":true}"#.utf8)
let legacy = try! JSONDecoder().decode(DisplayInfo.self, from: old)
check(legacy.bounds == nil && legacy.role == nil && legacy.stableIdentity == nil, "old Host optional fields")

var registry = VisionMonitorWindows()
let mainLease = VisionWindowLease(window: UUID()), leftLease = VisionWindowLease(window: UUID())
check(registry.claim(targets[0], scene: .primary, lease: mainLease, now: 1), "claim primary")
check(registry.scene(for: targets[1], selection: selected) == .left, "typed actual scene selection")
check(registry.scene(for: targets[1], selection: selection([legacy])) == .primary, "nil geometry manual independent scene")
var opening = targets[1]; opening.openingID = UUID()
check(registry.reserve(opening, scene: .left, now: 2), "reserve one opening")
check(!registry.reserve(opening, scene: .right, now: 2), "duplicate open across groups rejected")
check(registry.canPlace(.left, contextIDs: ["mac"], now: 3), "same Host unique primary native anchor")
check(!registry.canPlace(.left, contextIDs: ["mac", "mac"], now: 3), "multiple proxies cannot identify Host")
let directory = VisionMonitorPlacementDirectory()
directory.publish(registry)
let placementFromBackground = DispatchQueue.global().sync {
    directory.canPlace(.left, contextIDs: ["mac"], now: 3)
}
check(placementFromBackground, "nonisolated placement reads value snapshot safely off main thread")
var changedDirectory = registry
changedDirectory.release(mainLease)
check(directory.canPlace(.left, contextIDs: ["mac"], now: 3), "published snapshot immutable after registry changes")
directory.publish(changedDirectory)
check(!directory.canPlace(.left, contextIDs: ["mac"], now: 3), "missing anchor snapshot defaults")
var foreign = targets[2]; foreign = .init(macID: "foreign", launchID: foreign.launchID, inventoryID: inventory, displayID: 3, stableDisplayIdentity: foreign.stableDisplayIdentity, openingID: UUID())
check(registry.reserve(foreign, scene: .left, now: 3), "foreign target separate reservation")
check(!registry.canPlace(.left, contextIDs: ["mac"], now: 4), "foreign Host group refuses guessed placement")
check(registry.claim(opening, scene: .left, lease: leftLease, now: 4), "claim exact opening")
check(!registry.claim(opening, scene: .right, lease: .init(window: UUID()), now: 4), "restore cannot duplicate live target")
let staleLease = VisionWindowLease(window: leftLease.window)
check(!registry.release(staleLease), "stale close token cannot close current window")
check(registry.release(leftLease) && registry.contains(targets[0], now: 20), "close secondary preserves primary")
check(!registry.release(leftLease), "duplicate close inert")
var changed = displays
changed[1].id = 222
let newInventory = UUID()
var reconnected = selected
reconnected.bind(peerEpoch: UUID()); reconnected.admit(lease: mainLease, foreground: true)
reconnected.observe(.init(list(changed, inventory: newInventory)))
check(targets[1].resolvedDisplayID(macID: "mac", catalog: reconnected.catalog) == 222, "reconnect changed numeric ID follows unique OS identity")
check(targets[1].resolvedDisplayID(macID: "foreign", catalog: reconnected.catalog) == nil, "foreign Mac never resolves same ID")
changed[1].stableIdentity = nil
reconnected.observe(.init(list(changed, inventory: UUID())))
check(targets[1].resolvedDisplayID(macID: "mac", catalog: reconnected.catalog) == nil, "no name or numeric ID fallback")
let pendingTarget = registry.targetsToOpen(selection: selected, macID: "mac", now: 20)
check(Set(pendingTarget).count == 3, "expired reservations no longer hide available targets")
var geometryChanged = selected
var nextGeometry = displays; nextGeometry[1].bounds?.x = -1000
geometryChanged.observe(.init(list(nextGeometry, inventory: UUID())))
check(registry.contains(targets[0], now: 20) && registry.primaryTarget(macID: "mac") == targets[0], "geometry change never moves or recreates live windows")

// The production session claim/release and UI opener execute against inert I/O.
let unbound = VisionAppSession()
unbound.client.visionDisplaySelection = selected
unbound.claim(UUID())
check(unbound.openingTargets().isEmpty, "unbound initial window cannot auto-duplicate a pending primary monitor")
if let lease = unbound.windowLease { unbound.release(lease) }
let primary = VisionAppSession()
primary.client.visionDisplaySelection = selected
primary.client.visionDisplaySelection.windowTarget = targets[0]
let pw = UUID(); primary.claim(pw)
let primaryToken = primary.windowLease!
let workspace = Workspace(primary)
for target in primary.openingTargets() { workspace.open(target) }
check(workspace.opened.count == 3 && Set(workspace.opened.map { $0.1 }).count == 3, "real opener opens remaining distinct targets once")
for target in targets { workspace.open(target) }
check(workspace.opened.count == 3, "real opener duplicate and primary suppressed")
var staleTarget = targets[2]
staleTarget = .init(macID: staleTarget.macID, launchID: staleTarget.launchID, inventoryID: UUID(),
                    displayID: staleTarget.displayID, stableDisplayIdentity: staleTarget.stableDisplayIdentity)
workspace.open(staleTarget)
check(workspace.opened.count == 3, "stale explicit opening scope rejected despite stable identity")
workspace.open(foreign)
check(workspace.opened.count == 3, "real opener rejects foreign Mac")
let second = VisionAppSession(scene: .left)
second.client.visionDisplaySelection = selected
second.client.visionDisplaySelection.windowTarget = workspace.opened.first { $0.0 == "mac-left" }!.1
let sw = UUID(); second.claim(sw)
let secondaryToken = second.windowLease!
second.release(VisionWindowLease(window: sw))
check(second.client.disconnects == 0, "foreign close does not release lane")
second.release(secondaryToken)
check(second.client.disconnects == 1 && second.input.releases == 1 && second.windowLease == nil, "actual release closes own lane and owned input")
check(primary.client.disconnects == 0 && primary.owns(primaryToken) && primary.input.releases == 0, "primary untouched by secondary close")
second.release(secondaryToken)
check(second.client.disconnects == 1, "late duplicate release inert")
check(!second.owns(secondaryToken), "late input callback lease invalid")
workspace.open(targets[1])
check(workspace.opened.count == 4 && workspace.opened.last?.1 == targets[1], "only closed display reopens")
workspace.phase = .inactive
workspace.open(targets[2])
check(workspace.opened.count == 4, "inactive opener has no authority")

for (index, display) in displays.enumerated() {
    var lane = selection()
    let generation = "lane-\(index)"
    lane.observe(.init(list(displays, active: display.id, generation: generation)))
    lane.windowTarget = targets[index]
    let epoch = lane.catalog!.epoch!
    check(lane.windowTargetPresented(macID: "mac", epoch: epoch), "own monitor source and epoch presented")
    check(!lane.windowTargetPresented(macID: "mac", epoch: selected.catalog!.epoch!), "other lane epoch refused")
    let geometry = VisionPointer.Geometry(bounds: CGRect(x: 0, y: 0, width: display.width, height: display.height),
                                         video: CGSize(width: display.width, height: display.height))
    let normalized = VisionViewport().point(CGPoint(x: Double(display.width) / 4, y: Double(display.height) / 2), in: geometry)
    check(normalized == CGPoint(x: 0.25, y: 0.5), "per-monitor normalized input independent of global CG origin and HiDPI")
}
func audioContext() -> VisionRemoteAudioIntent.Context {
    var c = VisionRemoteAudioIntent.Context()
    c.hostKey = "mac-key"
    c.scope = .init(connection: UUID(), window: UUID(), admission: UUID(), video: UUID(), foreground: UUID(), privacy: 1)
    c.connected = true; c.authenticated = true; c.foreground = true; c.presented = true
    c.inputBlocked = false; c.privacyVersion = 2; c.protected = true; c.cleanupReady = true
    c.nativeBindingReady = true; c.playbackAvailable = true; c.microphoneAvailable = true; c.recordPermissionGranted = true
    return c
}
var authority = VisionRemoteAudioAuthority()
let audioMain = UUID(), audioSecondary = UUID(), mainContext = audioContext(), secondContext = audioContext()
authority.update(audioMain, context: mainContext)
authority.setDesired(true, direction: .playback, hostKey: "mac-key", preferred: audioMain)
authority.setDesired(true, direction: .microphone, hostKey: "mac-key", preferred: audioMain)
_ = authority.advance(cleanupReady: true)
authority.observedCatalog(audioMain, epoch: authority.epoch, scope: mainContext.scope!)
let micTicket = authority.request(audioMain, direction: .microphone)!
let audioEpoch = authority.epoch
authority.update(audioSecondary, context: secondContext)
check(authority.advance(cleanupReady: true) == nil && authority.owner == audioMain, "new spatial window does not steal audio owner")
check(authority.request(audioSecondary, direction: .microphone) == nil && authority.request(audioSecondary, direction: .playback) == nil, "secondary cannot duplicate mic or speaker start")
authority.update(audioSecondary, context: nil)
_ = authority.advance(cleanupReady: true)
check(authority.owner == audioMain && authority.epoch == audioEpoch && authority.isCurrent(micTicket), "secondary close preserves main audio ticket and owner")
check(authority.permits(audioMain, direction: .microphone) && authority.permits(audioMain, direction: .playback), "single owner permissions survive secondary close")
// Reproduce the review's production observer, initial pin and expiry paths.
VisionAppSession.monitorWindows = VisionMonitorWindows()
let collisionOwner = VisionAppSession()
collisionOwner.client.visionDisplaySelection = selected
collisionOwner.client.visionDisplaySelection.windowTarget = targets[0]
collisionOwner.claim(UUID())
let collision = VisionAppSession()
collision.client.visionDisplaySelection = selected
collision.client.visionDisplaySelection.windowTarget = targets[2]
collision.claim(UUID())
let collisionLease = collision.windowLease!
let collisionUI = Workspace(collision)
let collisionCommand = VisionDisplaySelection.Command(requestID: UUID(), displayID: 1,
    token: collision.client.visionDisplaySelection.token!)
_ = collision.client.visionDisplaySelection.begin(collisionCommand, macID: "mac")
collisionUI.revisionChanged()
check(collision.owns(collisionLease) && collision.client.disconnects == 0,
      "P2-001 duplicate target observer preserves current lease and recovery UI")

let legacyMain = VisionAppSession()
var legacyRows = displays
for i in legacyRows.indices { legacyRows[i].stableIdentity = nil; legacyRows[i].bounds = nil; legacyRows[i].role = nil }
legacyMain.client.visionDisplaySelection = selection(legacyRows)
legacyMain.claim(UUID())
legacyMain.client.visionInputBinding = .presented(legacyMain.client.visionDisplaySelection.catalog!.epoch!)
let legacyUI = Workspace(legacyMain)
legacyUI.pin()
check(legacyMain.client.visionDisplaySelection.windowTarget != nil,
      "P2-002 first nil-identity presented display pins in current scope")
check(legacyMain.openingTargets().count == 3,
      "P2-002 explicit legacy secondary opening remains available without geometry")

var expired = VisionMonitorWindows()
let expiringLease = VisionWindowLease(window: UUID())
_ = expired.claim(targets[0], scene: .primary, lease: expiringLease, now: 1)
var expiringTarget = targets[1]; expiringTarget.openingID = UUID()
_ = expired.reserve(expiringTarget, scene: .left, now: 2)
check(expired.update(targets[1], lease: expiringLease, now: 17), "P2-003 expired pending no longer refuses normal update")
legacyUI.open(legacyMain.openingTargets()[0])
check(legacyUI.opened.count == 1 && legacyUI.opened[0].0 == "mac",
      "P2-002 actual UI opener uses a manual native scene when geometry is nil")
let pinnedLegacy = legacyMain.client.visionDisplaySelection
check(pinnedLegacy.windowTargetPresented(macID: "mac", epoch: pinnedLegacy.catalog!.epoch!),
      "P2-002 scoped nil-identity pin admits current source and epoch")
var legacyPeerChange = pinnedLegacy
legacyPeerChange.bind(peerEpoch: UUID()); legacyPeerChange.admit(lease: .init(window: UUID()), foreground: true)
legacyPeerChange.observe(.init(list(legacyRows)))
check(!legacyPeerChange.windowTargetPresented(macID: "mac", epoch: legacyPeerChange.catalog!.epoch!),
      "P2-002 nil identity never restores automatically across peers")
var stalePin = selection(legacyRows)
check(stalePin.pinPresentedWindowTarget(macID: nil, epoch: stalePin.catalog!.epoch!) == nil,
      "P2-002 missing authenticated Mac cannot pin a presented display")
check(stalePin.pinPresentedWindowTarget(macID: "mac", epoch: VideoEpoch(generation: "stale", source: .desktop, geometry: .init(x: 0, y: 0, width: 1, height: 1), width: 1, height: 1)) == nil,
      "P2-002 stale epoch cannot pin a presented display")

var exactExpiry = VisionMonitorWindows()
_ = exactExpiry.claim(targets[0], scene: .primary, lease: expiringLease, now: 1)
_ = exactExpiry.reserve(expiringTarget, scene: .left, now: 2)
check(!exactExpiry.update(targets[1], lease: expiringLease, now: 16.999), "P2-003 pending is exclusive just before TTL")
check(exactExpiry.contains(targets[1], now: 16.999), "P2-003 contains sees live pending")
check(!exactExpiry.contains(targets[1], now: 17), "P2-003 contains expires pending exactly at TTL without another registry call")
check(exactExpiry.update(targets[1], lease: expiringLease, now: 17), "P2-003 update accepts target at exact TTL")
let competing = VisionWindowLease(window: UUID())
_ = exactExpiry.claim(targets[0], scene: .primary, lease: competing, now: 18)
check(!exactExpiry.update(targets[1], lease: competing, now: 1000), "P2-003 real live lease remains exclusive after TTL")
check(!exactExpiry.update(targets[2], lease: VisionWindowLease(window: expiringLease.window), now: 1000),
      "P2-003 stale admission cannot retarget current lease")
check(!exactExpiry.update(targets[2], lease: expiringLease, now: .nan), "P2-003 invalid clock fails closed")
check(!exactExpiry.release(VisionWindowLease(window: expiringLease.window)), "P2-003 late close remains inert")

let closing = VisionAppSession()
closing.claim(UUID())
let firstLease = closing.windowLease!
let oldClose = rootClose(closing, lease: firstLease)
closing.release(firstLease)
closing.claim(firstLease.window)
let nextLease = closing.windowLease!
let nextClose = rootClose(closing, lease: nextLease)
oldClose()
check(closing.owns(nextLease) && closing.client.disconnects == 1,
      "actual UI onDisappear closure passes old immutable lease after a newer claim")
nextClose()
check(closing.windowLease == nil && closing.client.disconnects == 2,
      "current UI onDisappear releases only its own lane")
check(primary.owns(primaryToken) && primary.client.disconnects == 0,
      "UI close does not clean up another session or global audio")
print("RESULT_ASSERTIONS \(assertions) FAILURES \(failures)")
exit(failures == 0 ? 0 : 1)

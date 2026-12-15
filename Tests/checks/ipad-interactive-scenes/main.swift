import Foundation
import Combine

var passes = 0
func check(_ ok: @autoclosure () -> Bool, _ label: String) {
    precondition(ok(), label)
    passes += 1
}
func packet(_ kind: UInt8) -> Data { Data([kind] + Array(repeating: 0, count: 13)) }
let main = SessionLink(), secondary = SessionLink(allowsMessage: IPadInteractivePolicy.allowsMessage)
let a = NWConnection(), b = NWConnection()
main.connection = a; secondary.connection = b
for raw in UInt8.min...UInt8.max {
    main.send(packet(raw)); secondary.send(packet(raw))
    check(IPadInteractivePolicy.allowsMessage(packet(raw)) == IPadInteractivePolicy.outgoing.contains(raw), "wire contract \(raw)")
}
check(a.sent.count == 256, "primary transport unchanged")
check(Set(b.sent.compactMap(\.first)) == IPadInteractivePolicy.outgoing, "secondary sends only admitted video/input/app controls")
check(IPadInteractivePolicy.allowsMessage(packet(227)), "secondary app activation uses kind227")
check(IPadInteractivePolicy.allowsMessage(packet(45)), "Pencil uses the physical scene input permit")
for kind: UInt8 in [4,5,24,50,228] {
    check(IPadInteractivePolicy.acceptsInbound(kind), "secondary admits own app catalog/result \(kind)")
}
check(!IPadInteractivePolicy.allowsMessage(Data()), "no empty message")
for kind: UInt8 in [6,7,15,17,19,21,28,32,34,47,49,200,204,206,209,210,213,217,221,223,225] {
    check(!IPadInteractivePolicy.allowsMessage(packet(kind)), "no secondary side effect \(kind)")
}
for kind: UInt8 in [0,1,16,19,20,32,33,34,43,49,201,205,207,208,214,218,222,224,226] {
    check(!IPadInteractivePolicy.acceptsInbound(kind), "no legacy/audio/service dispatch \(kind)")
}
let epoch = UUID(), oldPermit = UUID(), newPermit = UUID()
secondary.observeInputEpoch(epoch, modern: true)
check(secondary.setInputPermit(oldPermit, epoch: epoch), "existing epoch permit")
check(secondary.hold(b), "hold queued input")
let before = b.sent.count
check(secondary.send(packet(8), onlyOn: b, permit: oldPermit), "input queued")
secondary.setInputPermit(nil)
_ = secondary.cancelInputs(onlyOn: b, releases: { [] })
_ = secondary.unhold(b)
check(b.sent.count == before, "selection revocation discards queued input")
check(secondary.setInputPermit(newPermit, epoch: epoch), "new presentation token in same epoch")
check(!secondary.send(packet(8), onlyOn: b, permit: oldPermit), "old captured input stays retired")
check(secondary.send(packet(8), onlyOn: b, permit: newPermit), "fresh input may submit")
secondary.replaceConnection(nil, releases: { [] })
check(!secondary.send(packet(8), onlyOn: b, permit: newPermit), "closed peer cannot input")
check(main.connection === a, "secondary close preserves primary peer")

let scenes = IPadInteractiveScenes()
let first = UUID(), second = UUID(), duplicate = UUID()
scenes.claim(.primary, owner: first); scenes.claim(.secondary, owner: second)
scenes.claim(.secondary, owner: duplicate)
check(scenes.slots.owners.count == 2 && scenes.slots.owners[.secondary] == second, "bounded admission includes duplicate restore")
scenes.retire(.secondary, owner: duplicate)
check(scenes.slots.owners[.secondary] == second, "stale close cannot release another owner")
let macA = IPadInteractiveTarget(macID: "fixture-a", pin: Data(repeating: 1, count: 32))
let macB = IPadInteractiveTarget(macID: "fixture-b", pin: Data(repeating: 2, count: 32))
let primary = scenes.client(for: .primary)!, other = StreamClient()
primary.interactivePrimaryTarget = macA; other.interactivePrimaryTarget = macA
scenes.bindPrimary(primary)
check(scenes.permits(macA) && !scenes.permits(macB), "only the authenticated primary Mac")
check(scenes.prepareOpen(from: other) == nil, "another client cannot open a companion")
check(scenes.takeExplicitOpen(.secondary) == nil, "restoration supplies no connection authority")
var cancellations = 0
scenes.onRetire(owner: second) { cancellations += 1 }
primary.interactivePrimaryTarget = macB
// objectWillChange is intentionally delivered before mutation, just as in the app.
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
check(scenes.target == macB && cancellations == 1, "primary manual Mac change cancels companion")
check(!scenes.permits(macA), "old Mac admission revoked")
primary.interactivePrimaryTarget = nil
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
check(scenes.target == nil && cancellations == 2, "primary trust loss cancels companion")
scenes.retire(.secondary, owner: second)
primary.interactivePrimaryTarget = macA; scenes.bindPrimary(primary)
let opened = scenes.prepareOpen(from: primary)
check(opened != nil, "explicit primary open accepted")
check(scenes.takeExplicitOpen(opened!) == macA && scenes.takeExplicitOpen(opened!) == nil, "open authority consumed once")
check(scenes.slots.owners[.primary] == first, "companion close preserves primary slot")
check((try? JSONDecoder().decode(IPadSceneSlot.self, from: Data("\"third\"".utf8))) == nil, "no third restoration role")

// Actual observeDisplaySelection tail, compiled below with deterministic protocol stand-ins.
let peer = NWConnection()
func fixture() -> Observer {
    let o = Observer()
    o.pendingDisplaySelection = .init(display: .init(macID: "fixture-a", launchID: "boot", inventoryID: o.inventory,
        displayID: 7), origin: .human, peer: ObjectIdentifier(peer), intent: 1, revision: "before", epoch: epoch)
    o.displayInventoryID = o.inventory
    o.visionInputBinding = .init(isConfirmed: true, epoch: .init(id: epoch, generation: "generation"))
    return o
}
func catalog(_ o: Observer) -> WindowList {
    WindowList(selectionRevision: "after", launchID: "boot", displayInventoryID: o.inventory,
        activeDisplayID: 7, displays: [.init(id: 7)], videoEpoch: .init(id: epoch, generation: "generation"))
}
let same = fixture(); same.observeDisplaySelection(catalog(same), peer: peer)
check(same.secondarySelection?.display == 7 && same.pendingDisplaySelection == nil, "Host246 same-display new revision same epoch ACK")
check(Observer.rememberedDisplays.isEmpty, "secondary ACK never writes primary display memory")
let primaryAck = fixture(); primaryAck.isSecondaryScene = false
primaryAck.observeDisplaySelection(catalog(primaryAck), peer: peer)
check(primaryAck.pendingDisplaySelection != nil, "primary old epoch requirement unchanged")
let newEpoch = fixture(); var next = catalog(newEpoch); next.videoEpoch?.id = UUID()
newEpoch.observeDisplaySelection(next, peer: peer)
check(newEpoch.secondarySelection != nil, "new epoch ACK accepted")
for fault in 0..<10 {
    let o = fixture(); var list = catalog(o)
    switch fault {
    case 0: list.selectionRevision = "before"
    case 1: list.displayInventoryID = UUID()
    case 2: list.activeDisplayID = 8
    case 3: list.launchID = "other-boot"
    case 4: list.inputGeneration = "other-generation"
    case 5: list.displays = [.init(id: 7, role: "ipadExtended")]
    case 6: list.displays = [.init(id: 7), .init(id: 7)]
    case 7: o.allowed = false
    case 8: o.currentMac = "other-mac"
    default: o.explicitSourceIntent = 2
    }
    o.observeDisplaySelection(list, peer: peer)
    check(o.secondarySelection == nil, "invalid same-display ACK refused \(fault)")
}
let wrongPeer = fixture(); wrongPeer.observeDisplaySelection(catalog(wrongPeer), peer: NWConnection())
check(wrongPeer.secondarySelection == nil, "another peer cannot confirm")
let notPresented = fixture(); notPresented.visionInputBinding.isConfirmed = false
notPresented.observeDisplaySelection(catalog(notPresented), peer: peer)
check(notPresented.secondarySelection == nil && notPresented.secondaryPendingAck != nil, "ACK waits for actual presentation proof")
notPresented.visionInputBinding.isConfirmed = true
let ack = notPresented.secondaryPendingAck!
notPresented.observeDisplaySelection(ack.list, peer: ack.peer)
check(notPresented.secondarySelection != nil, "confirmed presentation can finish the pending same-epoch ACK")
print("PASS \(passes) isolated scene/transport/ACK checks")

// Continuation is evidence of the existing primary reconnect, never a new scene-opening authority.
let retained = IPadInteractiveScenes(), retainedPrimary = StreamClient()
retained.claim(.primary, owner: UUID()); let retainedOwner = UUID()
retained.claim(.secondary, owner: retainedOwner)
retainedPrimary.interactivePrimaryTarget = macA
retainedPrimary.savedMacs = [.init(macID: macA.macID, fingerprintData: macA.pin)]
FixtureDefaults.standard.value = String(data: try! JSONEncoder().encode(retainedPrimary.savedMacs), encoding: .utf8)
retained.bindPrimary(retainedPrimary)
var retainedStops = 0
retained.onRetire(owner: retainedOwner) { retainedStops += 1 }
retainedPrimary.connected = false
retainedPrimary.reconnect = .init(macID: macA.macID)
retainedPrimary.interactivePrimaryTarget = nil
retained.bindPrimary(retainedPrimary)
check(retained.permits(macA) && retained.target == macA && retainedStops == 0, "primary transport loss preserves only existing same-identity binding")
check(retained.prepareOpen(from: retainedPrimary) == nil, "offline primary cannot authorize a new secondary scene")
check(retained.authenticatedTarget == nil && !retained.permitsNewConnection(macA), "continuation never authorizes a fresh connection while primary is offline")
retainedPrimary.connected = true
retainedPrimary.interactivePrimaryTarget = macA
retained.bindPrimary(retainedPrimary)
check(retained.permits(macA) && retainedStops == 0, "primary returns without cancelling secondary video")
retainedPrimary.connected = false; retainedPrimary.interactivePrimaryTarget = nil
retainedPrimary.reconnect = .init(macID: macB.macID)
retained.bindPrimary(retainedPrimary)
check(!retained.permits(macA) && retainedStops == 1, "manual primary Mac change cancels old binding")
for fault in 0..<6 {
    let p = StreamClient(); p.connected = false; p.reconnect = .init(macID: macA.macID)
    p.savedMacs = [.init(macID: macA.macID, fingerprintData: macA.pin)]
    FixtureDefaults.standard.value = String(data: try! JSONEncoder().encode(p.savedMacs), encoding: .utf8)
    switch fault {
    case 0: p.reconnect = nil
    case 1: p.reconnect?.remoteAllowed = false
    case 2: p.session = .init(macID: macB.macID)
    case 3: p.savedMacs[0].revoked = true
    case 4: p.savedMacs[0].fingerprintData = macB.pin
    default: FixtureDefaults.standard.value = nil
    }
    check(!p.permitsInteractiveContinuation(macA), "unconfirmed/revoked primary continuation refused \(fault)")
}

let chosenInventory = UUID()
let choice = IPadSecondaryDisplayRecovery.Choice(target: macA, launchID: "boot-a", inventory: chosenInventory, display: 7)
func recovery() -> IPadSecondaryDisplayRecovery { var p = IPadSecondaryDisplayRecovery(); p.remember(choice); return p }
var kept = recovery()
kept.transportChanged()
check(kept.resolve(target: macA, launchID: "boot-a", inventory: chosenInventory, physical: [1,7]) == 7, "secondary transport loss keeps confirmed physical display")
let firstPeer = NSObject(), nextPeer = NSObject()
check(kept.reserve(peer: ObjectIdentifier(firstPeer), revision: "r1", admission: 1), "one automatic restore per admission")
check(!kept.reserve(peer: ObjectIdentifier(firstPeer), revision: "r1", admission: 1), "duplicate catalog does not resubmit")
kept.transportChanged()
check(kept.reserve(peer: ObjectIdentifier(nextPeer), revision: "r2", admission: 1), "new peer requires a fresh automatic admission")
for fault in 0..<7 {
    var p = recovery(); var target: IPadInteractiveTarget? = macA
    var launch: String? = "boot-a"; var inv: UUID? = chosenInventory; var physical: [UInt32] = [7]
    switch fault {
    case 0: target = macB
    case 1: target = .init(macID: macA.macID, pin: macB.pin)
    case 2: launch = "new-boot"
    case 3: inv = UUID()
    case 4: physical = [7,7]
    case 5: physical = []
    default: launch = nil; inv = nil
    }
    check(p.resolve(target: target, launchID: launch, inventory: inv, physical: physical) == nil && p.choice == nil,
          "changed or unknown restore evidence requires human selection \(fault)")
}
var closed = recovery(); closed.cancel(); closed.transportChanged()
check(closed.resolve(target: macA, launchID: "boot-a", inventory: chosenInventory, physical: [7]) == nil, "close/detach cancels restoration permanently")
var restored = IPadSecondaryDisplayRecovery()
check(restored.choice == nil && !restored.reserve(peer: ObjectIdentifier(nextPeer), revision: "r", admission: 1), "UIKit restored slot has no saved connection/display authority")
print("PASS \(passes) scene/recovery policy checks total")

// UUID UI identities do not restore Mac credentials or display selections.
for identity in [IPadSceneSlot.primary, .secondary, .workspace(UUID()), .workspace(UUID())] {
    check(try! JSONDecoder().decode(IPadSceneSlot.self, from: JSONEncoder().encode(identity)) == identity, "legacy and UUID identities roundtrip")
}
let restoredScene = IPadInteractiveScenes()
restoredScene.claim(.secondary, owner: UUID())
check(restoredScene.client(for: .secondary) == nil, "legacy secondary restore cannot bootstrap an owner")
let many = IPadInteractiveScenes(), controlID = IPadSceneSlot.workspace(UUID()), controlOwner = UUID()
many.claim(controlID, owner: controlOwner)
let control = many.client(for: controlID)!
control.interactivePrimaryTarget = macA; many.bindPrimary(control)
many.reportForeground(controlID, owner: controlOwner, active: true, visible: true)
var extra: [(IPadSceneSlot, UUID, StreamClient)] = []
for index in 0..<7 {
    let id = many.prepareOpen(from: control)!, owner = UUID()
    many.claim(id, owner: owner)
    let client = many.client(for: id)!
    check(client !== control && client.isSecondaryScene && client.connections == 0, "additional StateObject has no inherited peer or automatic restore")
    many.openRequested(id, owner: owner); many.openRequested(id, owner: owner)
    check(client.connections == 1, "one explicit open consumed once per UUID")
    client.selectedDisplay = UInt32(index + 10)
    many.reportForeground(id, owner: owner, active: true, visible: true)
    extra.append((id, owner, client))
}
check(Set(extra.map { ObjectIdentifier($0.2) }).count == 7 && Set(extra.map { $0.2.videoEpoch }).count == 7, "all viewers own separate clients and epochs")
check(many.slots.viewerCount == 8 && many.prepareOpen(from: control) == nil, "owner plus windows reserve at most eight remote slots")
many.claim(extra[0].0, owner: UUID())
check(many.slots.owners[extra[0].0] == extra[0].1, "duplicate restored UUID does not create or steal a viewer")
many.retire(controlID, owner: controlOwner)
check(control.ownerCloses == 0 && control.connected && extra.allSatisfy { $0.2.closes == 0 }, "closing control UI keeps its audio owner and every other peer")
check(control.remoteAudioControl.backgrounds == 0 && control.sound.foreground.last == true, "other foreground window keeps shared audio foreground")
check(many.slots.viewerCount == 8, "hidden owner still consumes its remote session budget")
check(extra.map { $0.2.selectedDisplay } == (10...16).map { UInt32($0) }, "closing another UI never mirrors or changes selections")
let detached = extra.removeFirst()
many.retire(detached.0, owner: detached.1)
check(detached.2.closes == 1 && extra.allSatisfy { $0.2.closes == 0 } && control.ownerCloses == 0, "one window close affects only its own peer")
let reserved = many.prepareOpen(from: extra[0].2)!
check(many.slots.viewerCount == 8 && many.prepareOpen(from: extra[0].2) == nil, "new-window requests from another admitted viewer also reserve capacity")
many.claim(reserved, owner: UUID())
check(many.client(for: reserved)!.connections == 0, "claim itself supplies no Mac connection proof")
// The owner UI can be reattached without a new connection or another audio engine.
let reattached = UUID(); many.claim(controlID, owner: reattached)
check(many.client(for: controlID) === control && many.slots.viewerCount == 8, "same control identity reuses retained client and budget")
let beforeAudio = control.audioEvents.count
NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
check(control.audioEvents.count == beforeAudio + 1 && extra.allSatisfy { $0.2.audioEvents.isEmpty }, "one registry audio observer routes only to control owner")
let exhausted = IPadSceneSlots.maximumViewers
check(exhausted == 8, "local budget equals known remote session ceiling, not free Host capacity")
let lifetime = IPadInteractiveScenes(), lifetimeID = IPadSceneSlot.workspace(UUID()), lifetimeOwner = UUID()
lifetime.claim(lifetimeID, owner: lifetimeOwner)
let lifetimeClient = lifetime.client(for: lifetimeID)!
lifetime.retire(lifetimeID, owner: lifetimeOwner); lifetime.retire(lifetimeID, owner: lifetimeOwner)
check(lifetimeClient.ownerCloses == 1 && lifetime.slots.control == nil, "last actual window release tears down owner exactly once")
print("PASS \(passes) total independent workspace/registry/transport/ACK checks")

// Execute the production native attachment method with inert UIView/window/scene endpoints.
func drainAttach() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
let nativeRegistry = IPadInteractiveScenes(), nativeID = IPadSceneSlot.workspace(UUID()), nativeOwner = UUID()
let nativeScene = UIWindowScene(), nativeWindow = UIWindow(); nativeWindow.windowScene = nativeScene
var attaches = 0, retires = 0
let native = LifetimeView(attached: { attaches += 1; nativeRegistry.claim(nativeID, owner: nativeOwner) },
                          disconnected: { retires += 1; nativeRegistry.retire(nativeID, owner: nativeOwner) })
native.window = nativeWindow; native.didMoveToWindow()
NotificationCenter.default.post(name: UIScene.didDisconnectNotification, object: nativeScene)
drainAttach()
check(attaches == 0 && retires == 1 && nativeRegistry.slots.control == nil, "disconnect before queued production attach cannot create a headless owner")
native.didMoveToWindow(); drainAttach()
check(attaches == 0, "retired native root cannot claim again with the same owner")
NotificationCenter.default.post(name: UIScene.didDisconnectNotification, object: nativeScene)
check(retires == 1, "production native retirement is idempotent")
var currentAttaches = 0
let moved = LifetimeView(attached: { currentAttaches += 1 }, disconnected: {})
let previousWindow = UIWindow(), previousScene = UIWindowScene(); previousWindow.windowScene = previousScene
moved.window = previousWindow; moved.didMoveToWindow()
moved.window = nil; moved.didMoveToWindow(); drainAttach()
check(currentAttaches == 0, "window removal invalidates queued generation")
moved.window = previousWindow; moved.didMoveToWindow()
let nextWindow = UIWindow(), nextScene = UIWindowScene(); nextWindow.windowScene = nextScene
moved.window = nextWindow; moved.didMoveToWindow(); drainAttach()
check(currentAttaches == 1, "only latest production window and attach generation claims")
moved.didMoveToWindow(); nextWindow.windowScene = previousScene; drainAttach()
check(currentAttaches == 1, "same UIWindow with changed scene identity cannot run stale attach")
let unattached = LifetimeView(attached: { currentAttaches += 1 }, disconnected: {})
let unboundScene = UIWindowScene(); unboundScene.activationState = .unattached
let unboundWindow = UIWindow(); unboundWindow.windowScene = unboundScene
unattached.window = unboundWindow; unattached.didMoveToWindow(); drainAttach()
check(currentAttaches == 1, "unattached OS scene is not connection admission")
NotificationCenter.default.post(name: UIScene.didActivateNotification, object: previousScene)
drainAttach()
check(currentAttaches == 1, "another scene cannot retry this window's deferred attach")
unboundScene.activationState = .foregroundActive
NotificationCenter.default.post(name: UIScene.didActivateNotification, object: unboundScene)
drainAttach()
check(currentAttaches == 2, "restored native scene becomes admitted when activated without moving its window again")
NotificationCenter.default.post(name: UIScene.didActivateNotification, object: unboundScene)
drainAttach()
check(currentAttaches == 2, "later foreground activity does not claim the same attachment again")
let liveRegistry = IPadInteractiveScenes(), liveID = IPadSceneSlot.workspace(UUID()), liveOwner = UUID()
let liveScene = UIWindowScene(), liveWindow = UIWindow(); liveWindow.windowScene = liveScene
let live = LifetimeView(attached: { liveRegistry.claim(liveID, owner: liveOwner) },
                       disconnected: { liveRegistry.retire(liveID, owner: liveOwner) })
live.window = liveWindow; live.didMoveToWindow(); drainAttach()
let nativeControl = liveRegistry.client(for: liveID)!
live.didMoveToWindow()
live.window = nil; live.didMoveToWindow()
NotificationCenter.default.post(name: UIScene.didDisconnectNotification, object: liveScene)
drainAttach()
check(nativeControl.ownerCloses == 1 && liveRegistry.slots.control == nil && liveRegistry.client(for: liveID) == nil, "final native close plus delayed attach leaves no retained connection")
print("PASS \(passes) total workspace/native lifetime checks")

let abandoned = IPadInteractiveScenes(), abandonedID = IPadSceneSlot.workspace(UUID()), abandonedOwner = UUID()
abandoned.claim(abandonedID, owner: abandonedOwner)
let abandonedClient = abandoned.client(for: abandonedID)!
abandonedClient.interactivePrimaryTarget = macA; abandoned.bindPrimary(abandonedClient)
let neverAttached = abandoned.prepareOpen(from: abandonedClient)!
abandoned.retire(abandonedID, owner: abandonedOwner)
check(abandonedClient.ownerCloses == 0 && abandoned.slots.viewerCount == 2, "pending OS window reserves owner plus its own slot")
abandoned.cancelOpen(neverAttached)
check(abandonedClient.ownerCloses == 1 && abandoned.slots.viewerCount == 0, "expired unattached reservation releases last retained owner")
check(many.prepareOpen(from: control) == nil, "detached control UI cannot issue a stale new-window request")
print("PASS \(passes) final workspace/native cancellation checks")

let virtualOwner = StreamClient(), physicalViewer = StreamClient(secondaryScene: true)
check(virtualOwner.canSelectIPadExtendedDesktop, "control owner retains existing virtual display action")
check(!physicalViewer.canSelectIPadExtendedDesktop, "additional common UI accurately disables owner-only virtual creation")
print("PASS \(passes) final shared workspace checks")

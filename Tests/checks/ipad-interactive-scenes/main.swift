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
check(Set(b.sent.compactMap(\.first)) == IPadInteractivePolicy.outgoing, "secondary sends only video/input controls")
check(!IPadInteractivePolicy.allowsMessage(Data()), "no empty message")
for kind: UInt8 in [6,7,15,17,19,21,25,27,28,32,47,200,204,206,209,210,213,217,221,223,225,227] {
    check(!IPadInteractivePolicy.allowsMessage(packet(kind)), "no secondary side effect \(kind)")
}
for kind: UInt8 in [0,1,16,19,20,24,32,33,43,201,205,207,208,214,218,222,224,226,228] {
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
let primary = StreamClient(), other = StreamClient()
primary.interactivePrimaryTarget = macA; other.interactivePrimaryTarget = macA
scenes.bindPrimary(primary)
check(scenes.permits(macA) && !scenes.permits(macB), "only the authenticated primary Mac")
check(!scenes.prepareOpen(from: other), "another client cannot open a companion")
check(scenes.takeExplicitOpen() == nil, "restoration supplies no connection authority")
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
check(scenes.prepareOpen(from: primary), "explicit primary open accepted")
check(scenes.takeExplicitOpen() == macA && scenes.takeExplicitOpen() == nil, "open authority consumed once")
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

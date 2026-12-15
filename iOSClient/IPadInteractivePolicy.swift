import Foundation

/// A UI identity, never saved Mac trust, source selection or input proof.
/// Legacy primary/secondary restoration strings remain decodable.
enum IPadSceneSlot: Hashable, Codable {
    case primary, secondary, workspace(UUID)

    var rawValue: String {
        switch self {
        case .primary: return "primary"
        case .secondary: return "secondary"
        case .workspace(let id): return id.uuidString
        }
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let raw = try c.decode(String.self)
        switch raw {
        case "primary": self = .primary
        case "secondary": self = .secondary
        default:
            guard let id = UUID(uuidString: raw) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "invalid workspace identity")
            }
            self = .workspace(id)
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

struct IPadInteractiveTarget: Equatable {
    let macID: String
    let pin: Data
}

struct IPadSceneSlots {
    static let maximumViewers = 8
    private(set) var owners: [IPadSceneSlot: UUID] = [:]
    private(set) var pending: Set<IPadSceneSlot> = []
    private(set) var control: IPadSceneSlot?

    // The control connection survives its UI while another window/reservation still needs it.
    var viewerCount: Int { owners.count + pending.count + (control.map { owners[$0] == nil ? 1 : 0 } ?? 0) }
    var canReserve: Bool { control != nil && viewerCount < Self.maximumViewers }

    mutating func reserve(_ slot: IPadSceneSlot) -> Bool {
        guard canReserve, slot != control, owners[slot] == nil, !pending.contains(slot) else { return false }
        pending.insert(slot)
        return true
    }
    mutating func cancelReservation(_ slot: IPadSceneSlot) {
        pending.remove(slot)
        if owners.isEmpty && pending.isEmpty { control = nil }
    }
    mutating func claim(_ slot: IPadSceneSlot, owner: UUID) -> Bool {
        if let current = owners[slot] { return current == owner }
        guard control != nil || slot != .secondary else { return false }
        guard pending.contains(slot) || slot == control || viewerCount < Self.maximumViewers else { return false }
        if control == nil { control = slot }
        pending.remove(slot)
        owners[slot] = owner
        return true
    }
    @discardableResult mutating func release(_ slot: IPadSceneSlot, owner: UUID) -> Bool {
        guard owners[slot] == owner else { return false }
        owners[slot] = nil
        if owners.isEmpty && pending.isEmpty { control = nil }
        return true
    }
}

/// Existing wire numbers, checked against StreamMessageKind by the focused check. No new protocol.
enum IPadInteractivePolicy {
    static let outgoing: Set<UInt8> = [8, 9, 10, 12, 23, 25, 27, 44, 45, 211, 212, 227]
    static let incoming: Set<UInt8> = [2, 4, 5, 11, 13, 14, 18, 22, 24, 26, 50, 202, 203, 228]

    static func allowsMessage(_ bytes: Data) -> Bool {
        bytes.count >= 14 && bytes.first.map(outgoing.contains) == true
    }

    static func acceptsInbound(_ kind: UInt8) -> Bool { incoming.contains(kind) }
}

/// Process-local evidence from an acknowledged physical selection. Never encoded for UIKit restore.
struct IPadSecondaryDisplayRecovery {
    struct Choice: Equatable {
        let target: IPadInteractiveTarget
        let launchID: String
        let inventory: UUID
        let display: UInt32
        var physicalUUID: UUID? = nil
    }
    private struct Attempt: Equatable {
        let peer: ObjectIdentifier
        let revision: String
        let admission: UInt64
    }
    private(set) var choice: Choice?
    private var attempt: Attempt?

    static func physicalUUID(_ identity: String?) -> UUID? {
        guard let identity, identity.hasPrefix("cgdisplay:"), identity.utf8.count == 46 else { return nil }
        return UUID(uuidString: String(identity.dropFirst(10)))
    }

    mutating func remember(_ choice: Choice) {
        guard !choice.target.macID.isEmpty, choice.target.pin.count == 32, !choice.launchID.isEmpty else { cancel(); return }
        self.choice = choice
        attempt = nil
    }
    func matches(target: IPadInteractiveTarget?, launchID: String?, inventory: UUID?, physical: [UInt32]) -> Bool {
        guard let choice else { return false }
        return target == choice.target && launchID == choice.launchID && inventory == choice.inventory &&
            physical.filter { $0 == choice.display }.count == 1
    }
    mutating func resolve(target: IPadInteractiveTarget?, launchID: String?, inventory: UUID?, physical: [UInt32],
                          identities: [(id: UInt32, uuid: UUID)] = []) -> UInt32? {
        if let choice, let uuid = choice.physicalUUID {
            let candidates = identities.filter { $0.uuid == uuid }
            guard target == choice.target, let launchID, !launchID.isEmpty, let inventory,
                  candidates.count == 1, let id = candidates.first?.id,
                  physical.filter({ $0 == id }).count == 1 else { cancel(); return nil }
            self.choice = Choice(target: choice.target, launchID: launchID, inventory: inventory,
                                 display: id, physicalUUID: uuid)
            return id
        }
        guard matches(target: target, launchID: launchID, inventory: inventory, physical: physical) else { cancel(); return nil }
        return choice?.display
    }
    mutating func reserve(peer: ObjectIdentifier, revision: String, admission: UInt64) -> Bool {
        guard choice != nil, !revision.isEmpty, revision.utf8.count <= 128 else { return false }
        let next = Attempt(peer: peer, revision: revision, admission: admission)
        guard attempt != next else { return false }
        attempt = next
        return true
    }
    mutating func transportChanged() { attempt = nil }
    mutating func cancel() { choice = nil; attempt = nil }
}

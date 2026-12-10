import Foundation

/// Finite restoration values; these identify a place, never a trusted Mac, display or input proof.
enum IPadSceneSlot: String, Codable, CaseIterable {
    case primary, secondary
}

struct IPadInteractiveTarget: Equatable {
    let macID: String
    let pin: Data
}

struct IPadSceneSlots {
    private(set) var owners: [IPadSceneSlot: UUID] = [:]

    mutating func claim(_ slot: IPadSceneSlot, owner: UUID) -> Bool {
        guard owners[slot] == nil || owners[slot] == owner else { return false }
        owners[slot] = owner
        return true
    }

    @discardableResult mutating func release(_ slot: IPadSceneSlot, owner: UUID) -> Bool {
        guard owners[slot] == owner else { return false }
        owners[slot] = nil
        return true
    }
}

/// Existing wire numbers, checked against StreamMessageKind by the focused check. No new protocol.
enum IPadInteractivePolicy {
    static let outgoing: Set<UInt8> = [8, 9, 10, 12, 23, 44, 211, 212, 227]
    static let incoming: Set<UInt8> = [2, 4, 5, 11, 13, 14, 18, 22, 26, 202, 203, 228]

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
    }
    private struct Attempt: Equatable {
        let peer: ObjectIdentifier
        let revision: String
        let admission: UInt64
    }
    private(set) var choice: Choice?
    private var attempt: Attempt?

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
    mutating func resolve(target: IPadInteractiveTarget?, launchID: String?, inventory: UUID?, physical: [UInt32]) -> UInt32? {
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

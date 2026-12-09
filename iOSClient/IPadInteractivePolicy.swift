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
    static let outgoing: Set<UInt8> = [8, 9, 10, 12, 23, 44, 211, 212]
    static let incoming: Set<UInt8> = [2, 11, 13, 14, 18, 22, 26, 202, 203]

    static func allowsMessage(_ bytes: Data) -> Bool {
        bytes.count >= 14 && bytes.first.map(outgoing.contains) == true
    }

    static func acceptsInbound(_ kind: UInt8) -> Bool { incoming.contains(kind) }
}

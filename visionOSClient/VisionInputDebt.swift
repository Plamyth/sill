import Foundation
import Network
import StreamProtocol

enum VisionInputBinding: Equatable {
    case awaitingCatalog
    case confirmedLegacy
    case scoped(generation: String)
    case awaitingPresentation(VideoEpoch?)
    case presented(VideoEpoch)

    init(catalog: WindowList) {
        if catalog.presentationInput == 1 {
            if let epoch = catalog.videoEpoch, epoch.matches(source: catalog.active, generation: catalog.inputGeneration) {
                self = .awaitingPresentation(epoch)
            } else { self = .awaitingPresentation(nil) }
        }
        else if let generation = catalog.inputGeneration { self = .scoped(generation: generation) }
        else { self = .confirmedLegacy }
    }

    var epoch: VideoEpoch? {
        switch self {
        case .awaitingPresentation(let epoch): return epoch
        case .presented(let epoch): return epoch
        default: return nil
        }
    }

    var isModern: Bool {
        switch self {
        case .awaitingPresentation, .presented: return true
        default: return false
        }
    }

    var isLegacy: Bool {
        switch self {
        case .confirmedLegacy, .scoped: return true
        default: return false
        }
    }

    var isConfirmed: Bool {
        switch self {
        case .awaitingCatalog, .awaitingPresentation: return false
        case .confirmedLegacy, .scoped, .presented: return true
        }
    }

    func capture(_ event: InputEvent) -> CapturedVisionInput? {
        switch self {
        case .awaitingCatalog, .awaitingPresentation: return nil
        case .presented(let epoch): return CapturedVisionInput(event: event, generation: epoch.generation, videoEpoch: epoch.id)
        case .confirmedLegacy: return CapturedVisionInput(event: event, generation: nil)
        case .scoped(let generation): return CapturedVisionInput(event: event, generation: generation)
        }
    }
}

struct CapturedVisionInput {
    let event: InputEvent
    let generation: String?
    var videoEpoch: UUID? = nil

    var payload: Data { SourceInput.payload(event, generation: generation, videoEpoch: videoEpoch) }

    func replacing(_ event: InputEvent) -> Self {
        Self(event: event, generation: generation, videoEpoch: videoEpoch)
    }
}

// Accessed only while SessionLink holds its send lock. Queued inputs own no release debt.
final class VisionInputDebt {
    private struct HeldKey {
        let usage: UInt16
        let input: CapturedVisionInput
    }
    private var peer: NWConnection?
    private var keys: [HeldKey] = []
    private var left: CapturedVisionInput?
    private var right: CapturedVisionInput?
    private var scroll: CapturedVisionInput?
    private var magnify: CapturedVisionInput?
    private var rotate: CapturedVisionInput?

    func permits(_ input: CapturedVisionInput, on connection: NWConnection) -> Bool {
        func matches(_ held: CapturedVisionInput?) -> Bool {
            peer === connection && held?.generation == input.generation && held?.videoEpoch == input.videoEpoch && held != nil
        }
        switch input.event {
        case .key(let key, false, _): return matches(keys.first { $0.usage == key }?.input)
        case .pointer(.leftUp, _, _): return matches(left)
        case .pointer(.rightUp, _, _): return matches(right)
        case .scrollGesture(.ended, _, _), .scrollGesture(.momentumEnded, _, _): return matches(scroll)
        case .magnify(.changed, _, _, _), .magnify(.ended, _, _, _): return matches(magnify)
        case .rotate(.changed, _, _, _), .rotate(.ended, _, _, _): return matches(rotate)
        default: return true
        }
    }

    func record(_ input: CapturedVisionInput, on connection: NWConnection) {
        if peer !== connection {
            peer = connection
            keys = []; left = nil; right = nil; scroll = nil; magnify = nil; rotate = nil
        }
        switch input.event {
        case .key(let key, let down, let flags):
            keys.removeAll { held in
                guard held.usage != key, let modifier = KeyModifiers.flag(forKey: held.usage) else { return false }
                return flags & modifier.rawValue == 0
            }
            keys.removeAll { $0.usage == key }
            if down { keys.append(HeldKey(usage: key, input: input)) }
        case .pointer(let action, let x, let y):
            switch action {
            case .leftDown: left = input
            case .rightDown: right = input
            case .leftUp: left = nil
            case .rightUp: right = nil
            case .move:
                left = left?.replacing(.pointer(.leftDown, x: x, y: y))
                right = right?.replacing(.pointer(.rightDown, x: x, y: y))
            }
        case .scrollGesture(let phase, _, _):
            switch phase {
            case .began, .momentumBegan: scroll = input
            case .ended, .momentumEnded: scroll = nil
            }
        case .text:
            keys.removeAll { KeyModifiers.flag(forKey: $0.usage) != nil }
        case .magnify(let phase, _, _, _):
            magnify = phase == .ended ? nil : input
        case .rotate(let phase, _, _, _):
            rotate = phase == .ended ? nil : input
        case .scroll, .globe: break
        }
    }

    func release(on connection: NWConnection?) -> [CapturedVisionInput] {
        guard peer === connection else { return [] }
        var out: [CapturedVisionInput] = []
        if let left, case .pointer(_, let x, let y) = left.event {
            out.append(left.replacing(.pointer(.leftUp, x: x, y: y)))
        }
        if let right, case .pointer(_, let x, let y) = right.event {
            out.append(right.replacing(.pointer(.rightUp, x: x, y: y)))
        }
        if let scroll, case .scrollGesture(_, let x, let y) = scroll.event {
            out.append(scroll.replacing(.scrollGesture(.ended, x: x, y: y)))
        }
        if let magnify, case .magnify(_, let x, let y, _) = magnify.event {
            out.append(magnify.replacing(.magnify(.ended, x: x, y: y, amount: 0)))
        }
        if let rotate, case .rotate(_, let x, let y, _) = rotate.event {
            out.append(rotate.replacing(.rotate(.ended, x: x, y: y, degrees: 0)))
        }
        while let key = keys.popLast() {
            let flags = keys.reduce(UInt64(0)) { $0 | (KeyModifiers.flag(forKey: $1.usage)?.rawValue ?? 0) }
            out.append(key.input.replacing(.key(hidUsage: key.usage, down: false, modifiers: flags)))
        }
        peer = nil; left = nil; right = nil; scroll = nil; magnify = nil; rotate = nil
        return out
    }
}

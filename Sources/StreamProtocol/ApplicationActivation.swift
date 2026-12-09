import Foundation

public struct ActivateApplication: Codable, Equatable, Sendable {
    public var requestID: UUID
    public var bundleID: String
    public var generation: String
    public var videoEpoch: UUID?
    public var windowID: UInt32?

    public init(requestID: UUID, bundleID: String, generation: String, videoEpoch: UUID?, windowID: UInt32? = nil) {
        self.requestID = requestID
        self.bundleID = bundleID
        self.generation = generation
        self.videoEpoch = videoEpoch
        self.windowID = windowID
    }
}

public struct ApplicationActivationResult: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case activated, refused, failed
    }

    public var requestID: UUID
    public var status: Status
    public var note: String?

    public init(requestID: UUID, status: Status, note: String? = nil) {
        self.requestID = requestID
        self.status = status
        self.note = note
    }
}

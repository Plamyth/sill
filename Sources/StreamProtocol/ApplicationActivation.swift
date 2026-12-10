import Foundation

public struct ActivateApplication: Codable, Equatable, Sendable {
    public var requestID: UUID
    public var bundleID: String
    public var generation: String
    public var videoEpoch: UUID?
    public var windowID: UInt32?
    public var displayID: UInt32?
    public var displayInventoryID: UUID?

    public init(requestID: UUID, bundleID: String, generation: String, videoEpoch: UUID?, windowID: UInt32? = nil,
                displayID: UInt32? = nil, displayInventoryID: UUID? = nil) {
        self.requestID = requestID
        self.bundleID = bundleID
        self.generation = generation
        self.videoEpoch = videoEpoch
        self.windowID = windowID
        self.displayID = displayID
        self.displayInventoryID = displayInventoryID
    }

    public var hasValidDisplayScope: Bool { (displayID == nil) == (displayInventoryID == nil) }

    private enum CodingKeys: String, CodingKey {
        case requestID, bundleID, generation, videoEpoch, windowID, displayID, displayInventoryID
    }

    public func encode(to encoder: Encoder) throws {
        guard hasValidDisplayScope else {
            throw EncodingError.invalidValue(self, .init(codingPath: encoder.codingPath,
                debugDescription: "displayID and displayInventoryID must be provided together"))
        }
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(requestID, forKey: .requestID)
        try values.encode(bundleID, forKey: .bundleID)
        try values.encode(generation, forKey: .generation)
        try values.encodeIfPresent(videoEpoch, forKey: .videoEpoch)
        try values.encodeIfPresent(windowID, forKey: .windowID)
        try values.encodeIfPresent(displayID, forKey: .displayID)
        try values.encodeIfPresent(displayInventoryID, forKey: .displayInventoryID)
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        requestID = try values.decode(UUID.self, forKey: .requestID)
        bundleID = try values.decode(String.self, forKey: .bundleID)
        generation = try values.decode(String.self, forKey: .generation)
        videoEpoch = try values.decodeIfPresent(UUID.self, forKey: .videoEpoch)
        windowID = try values.decodeIfPresent(UInt32.self, forKey: .windowID)
        displayID = try values.decodeIfPresent(UInt32.self, forKey: .displayID)
        displayInventoryID = try values.decodeIfPresent(UUID.self, forKey: .displayInventoryID)
        guard hasValidDisplayScope else {
            throw DecodingError.dataCorruptedError(forKey: .displayID, in: values,
                debugDescription: "displayID and displayInventoryID must be provided together")
        }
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

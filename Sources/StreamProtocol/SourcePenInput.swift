import Foundation

public struct SourcePenInput: Codable, Sendable, Equatable {
    public var pen: PenInput
    public var generation: String
    public var videoEpoch: UUID?

    public init(pen: PenInput, generation: String, videoEpoch: UUID? = nil) {
        self.pen = pen
        self.generation = generation
        self.videoEpoch = videoEpoch
    }

    private enum CodingKeys: String, CodingKey { case generation, videoEpoch }

    public init(from decoder: Decoder) throws {
        pen = try PenInput(from: decoder)
        let values = try decoder.container(keyedBy: CodingKeys.self)
        generation = try values.decode(String.self, forKey: .generation)
        videoEpoch = try values.decodeIfPresent(UUID.self, forKey: .videoEpoch)
    }

    public func encode(to encoder: Encoder) throws {
        try pen.encode(to: encoder)
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(generation, forKey: .generation)
        try values.encodeIfPresent(videoEpoch, forKey: .videoEpoch)
    }

    public static func payload(_ pen: PenInput, generation: String?, videoEpoch: UUID? = nil) -> Data {
        guard let generation else { return Wire.encode(pen) }
        return Wire.encode(SourcePenInput(pen: pen, generation: generation, videoEpoch: videoEpoch))
    }
}

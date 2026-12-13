import Foundation

/// Retain the official kind-45 shape; CCR checks the same selection and frame as kind 8.
public struct SourcePenInput: Codable, Equatable, Sendable {
    public let pen: PenInput
    public let generation: String
    public let videoEpoch: UUID?

    public init(pen: PenInput, generation: String, videoEpoch: UUID? = nil) {
        self.pen = pen
        self.generation = generation
        self.videoEpoch = videoEpoch
    }

    private enum CodingKeys: String, CodingKey { case generation, videoEpoch }

    public init(from decoder: Decoder) throws {
        pen = try PenInput(from: decoder)
        let meta = try decoder.container(keyedBy: CodingKeys.self)
        generation = try meta.decode(String.self, forKey: .generation)
        videoEpoch = try meta.decodeIfPresent(UUID.self, forKey: .videoEpoch)
    }

    public func encode(to encoder: Encoder) throws {
        try pen.encode(to: encoder)
        var meta = encoder.container(keyedBy: CodingKeys.self)
        try meta.encode(generation, forKey: .generation)
        try meta.encodeIfPresent(videoEpoch, forKey: .videoEpoch)
    }

    public static func payload(_ pen: PenInput, generation: String?, videoEpoch: UUID? = nil) -> Data {
        guard let generation else { return Wire.encode(pen) }
        return Wire.encode(SourcePenInput(pen: pen, generation: generation, videoEpoch: videoEpoch))
    }
}

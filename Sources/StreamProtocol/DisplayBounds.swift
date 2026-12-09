public struct DisplayBounds: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    public var isValid: Bool {
        x.isFinite && y.isFinite && width.isFinite && height.isFinite &&
            width > 0 && height > 0 && width <= 32768 && height <= 32768 &&
            (x + width).isFinite && (y + height).isFinite
    }
}

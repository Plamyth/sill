import CoreGraphics

enum WindowDisplayScope {
    static func valid(_ frame: CGRect) -> Bool {
        frame.minX.isFinite && frame.minY.isFinite && frame.width.isFinite && frame.height.isFinite &&
            frame.width > 0 && frame.height > 0 && frame.maxX.isFinite && frame.maxY.isFinite
    }

    static func owner(of frame: CGRect, displays: [UInt32: CGRect]) -> UInt32? {
        guard valid(frame), !displays.isEmpty, displays.values.allSatisfy(valid) else { return nil }
        var owner: UInt32?, largest: CGFloat = 0, tied = false
        for (id, display) in displays {
            let intersection = display.intersection(frame)
            guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else { continue }
            let area = intersection.width * intersection.height
            guard area.isFinite else { return nil }
            if area > largest { owner = id; largest = area; tied = false }
            else if area == largest { tied = true }
        }
        return tied ? nil : owner
    }
}

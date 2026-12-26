import Foundation

var failures = 0, checks = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL (line \(line)): \(what())") }
}
func r(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> PresetRect { PresetRect(x: x, y: y, width: w, height: h) }

// MARK: Cells on a round area

let area = r(0, 25, 900, 600)
check(WindowPreset.full.tiles(in: area) == [area], "full is the area: \(WindowPreset.full.tiles(in: area))")
check(WindowPreset.leftRight.tiles(in: area) == [r(0, 25, 450, 600), r(450, 25, 450, 600)], "left and right halves")
check(WindowPreset.topBottom.tiles(in: area) == [r(0, 25, 900, 300), r(0, 325, 900, 300)], "top and bottom halves")
check(WindowPreset.quarters.tiles(in: area) == [r(0, 25, 450, 300), r(450, 25, 450, 300), r(0, 325, 450, 300), r(450, 325, 450, 300)],
      "four quarters, left to right, top to bottom")
check(WindowPreset.bigLeft.tiles(in: area) == [r(0, 25, 600, 600), r(600, 25, 300, 300), r(600, 325, 300, 300)],
      "two thirds on the left, two stacked thirds' width on the right: \(WindowPreset.bigLeft.tiles(in: area))")
check(Set(WindowPreset.allCases.map(\.rawValue)).count == 5 && WindowPreset.allCases.map(\.slots) == [1, 2, 2, 4, 3], "five presets, their cells")
check(Set(WindowPreset.allCases.map(\.title)).count == 5 && WindowPreset.full.title == "전체" && WindowPreset.leftRight.title == "좌우 반반"
      && WindowPreset.topBottom.title == "위아래 반반" && WindowPreset.quarters.title == "4분할" && WindowPreset.bigLeft.title == "왼쪽 크게",
      "the Korean labels")

// MARK: A thumbnail's cells

let thumb = WindowPreset.leftRight.thumbnailCells(in: CGSize(width: 44, height: 32), gap: 3)
check(thumb == [CGRect(x: 1.5, y: 1.5, width: 19, height: 29), CGRect(x: 23.5, y: 1.5, width: 19, height: 29)], "a thumbnail shows a gap between cells: \(thumb)")
check(WindowPreset.bigLeft.thumbnailCells(in: CGSize(width: 45, height: 30), gap: 0) == [CGRect(x: 0, y: 0, width: 30, height: 30), CGRect(x: 30, y: 0, width: 15, height: 15), CGRect(x: 30, y: 15, width: 15, height: 15)], "the thumbnail's cells are the Mac's")
check(WindowPreset.allCases.allSatisfy { $0.thumbnailCells(in: CGSize(width: 44, height: 32), gap: 3).count == $0.slots }, "a cell for each window")

// MARK: Fewer windows than cells

check(WindowPreset.quarters.tiles(in: area, count: 2) == [r(0, 25, 450, 300), r(450, 25, 450, 300)], "two windows take the first two quarters")
check(WindowPreset.leftRight.tiles(in: area, count: 1) == [r(0, 25, 450, 600)], "one window takes the left half")
check(WindowPreset.full.tiles(in: area, count: 0).isEmpty && WindowPreset.full.tiles(in: area, count: -3).isEmpty, "none")
check(WindowPreset.full.tiles(in: area, count: 9).count == 1, "never more than the preset's cells")

// MARK: Odd areas: cells touch exactly, never overlap, stay inside and cover

func area(of t: PresetRect) -> Double { t.width * t.height }
let odd = [r(0.4, 24.6, 1001.2, 700.7), r(-1512, 38, 1511, 899), r(7, 7, 3, 3), r(100.5, 0.5, 1180.5, 777.5), r(0, 0, 1366, 718)]
for a in odd {
    let outer = (x0: a.x.rounded(), y0: a.y.rounded(), x1: (a.x + a.width).rounded(), y1: (a.y + a.height).rounded())
    for preset in WindowPreset.allCases {
        let t = preset.tiles(in: a)
        check(t.count == preset.slots, "\(preset) on \(a): \(t.count) cells")
        check(t.allSatisfy { $0.x >= outer.x0 && $0.y >= outer.y0 && $0.x + $0.width <= outer.x1 && $0.y + $0.height <= outer.y1 && $0.width > 0 && $0.height > 0 },
              "\(preset) on \(a): inside the area: \(t)")
        check(t.allSatisfy { $0.x == $0.x.rounded() && $0.y == $0.y.rounded() && $0.width == $0.width.rounded() && $0.height == $0.height.rounded() },
              "\(preset) on \(a): whole points: \(t)")
        var overlap = false
        for i in 0..<t.count { for j in (i + 1)..<max(t.count, i + 1) {
            let w = min(t[i].x + t[i].width, t[j].x + t[j].width) - max(t[i].x, t[j].x)
            let h = min(t[i].y + t[i].height, t[j].y + t[j].height) - max(t[i].y, t[j].y)
            if w > 0 && h > 0 { overlap = true }
        } }
        check(!overlap, "\(preset) on \(a): no two cells overlap: \(t)")
        check(t.reduce(0) { $0 + area(of: $1) } == (outer.x1 - outer.x0) * (outer.y1 - outer.y0), "\(preset) on \(a): the cells cover the area: \(t)")
    }
}

// MARK: The windows a preset takes

let display: UInt32 = 7
func frame(_ display: UInt32?, z: Int) -> WindowFrame { WindowFrame(x: 0, y: 0, width: 100, height: 100, display: display, z: z) }
let listed: [(id: UInt32, frame: WindowFrame?)] = [(1, frame(7, z: 3)), (2, frame(9, z: 0)), (3, frame(7, z: 1)), (4, nil), (5, frame(nil, z: 2)),
                                                    (6, frame(7, z: 0)), (8, frame(7, z: 5)), (9, frame(7, z: 4))]
check(WindowPresetPlan.order(listed, on: display) == [6, 3, 1, 9, 8], "this display's windows, front to back: \(WindowPresetPlan.order(listed, on: display))")
check(WindowPresetPlan.order([(5, frame(7, z: 1)), (4, frame(7, z: 1))], on: display) == [4, 5], "a tie goes by id")
check(WindowPresetPlan.order(listed, on: 99).isEmpty && WindowPresetPlan.order([], on: display).isEmpty, "no window there")

var asked: [UInt32] = []
let moves = WindowPresetPlan.plan(.leftRight, windows: listed, on: display, area: area) { asked.append($0); return true }
check(moves.map(\.id) == [6, 3], "the two front windows: \(moves)")
check(moves.map(\.rect) == WindowPreset.leftRight.tiles(in: area), "the front window takes the first cell")
check(asked == [6, 3], "no window is asked about past the cells: \(asked)")

let skipping = WindowPresetPlan.plan(.leftRight, windows: listed, on: display, area: area) { $0 != 6 }
check(skipping.map(\.id) == [3, 1], "a window the host cannot move is skipped and the next takes its cell: \(skipping)")
check(WindowPresetPlan.plan(.quarters, windows: listed, on: display, area: area, usable: { _ in true }).map(\.id) == [6, 3, 1, 9], "four windows")
let fewer = WindowPresetPlan.plan(.quarters, windows: listed, on: display, area: area, usable: { $0 == 3 || $0 == 8 })
check(fewer.map(\.id) == [3, 8] && fewer.map(\.rect) == WindowPreset.quarters.tiles(in: area, count: 2), "fewer usable windows than cells fill the first cells: \(fewer)")
check(WindowPresetPlan.plan(.full, windows: listed, on: display, area: area, usable: { _ in false }).isEmpty, "nothing usable")
check(WindowPresetPlan.plan(.full, windows: listed, on: 99, area: area, usable: { _ in true }).isEmpty, "another display")
check(WindowPresetPlan.plan(.full, windows: listed, on: display, area: area, usable: { _ in true }).map(\.id) == [6], "full takes the front window only")

// MARK: The message

let message = ArrangeWindows(action: WindowPreset.bigLeft.rawValue, displayID: 12)
check(Wire.decode(ArrangeWindows.self, from: Wire.encode(message)) == message, "round trip")
check(Wire.encode(message).count <= ArrangeWindows.maximumPayload && Wire.encode(ArrangeWindows(action: ArrangeWindows.undo, displayID: nil)).count <= ArrangeWindows.maximumPayload, "fits its limit")
check(ArrangeWindows.undo == "undo" && WindowPreset(rawValue: ArrangeWindows.undo) == nil && WindowPreset(rawValue: "someday") == nil, "undo is no preset, an unknown word is no preset")
check(WindowPreset.allCases.allSatisfy { WindowPreset(rawValue: $0.rawValue) == $0 }, "every preset by its word")

check(StreamMessageKind(rawValue: 54) == .arrangeWindows, "kind 54")
let taken = [UInt8](0...255).compactMap { StreamMessageKind(rawValue: $0) }.filter { $0 != .arrangeWindows }.map(\.rawValue)
check(!taken.contains(54) && StreamMessageKind.arrangeWindows.rawValue == 54, "no other kind has 54")
check(StreamMessage.clientPayloadLimit(for: .arrangeWindows) == ArrangeWindows.maximumPayload, "a device may send it")
check(StreamMessage.hostPayloadLimit(for: .arrangeWindows) == -1, "a host never sends it")

check(MacParity.windowPresets == "windowPresets" && MacParity.all.contains(MacParity.windowPresets), "the host names it")
var list = WindowList(macName: "Mac", windows: [], active: .none)
check(!MacParity.has(MacParity.windowPresets, in: list.macParity), "an older host names none")
list.macParity = MacParity.all.filter { $0 != MacParity.windowPresets }
check(!MacParity.has(MacParity.windowPresets, in: list.macParity) && MacParity.has(MacParity.screenshot, in: list.macParity), "a host without it")
list.macParity = MacParity.all
check(MacParity.has(MacParity.windowPresets, in: Wire.decode(WindowList.self, from: Wire.encode(list))?.macParity), "a host with it, round trip")

print("window-presets: \(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)

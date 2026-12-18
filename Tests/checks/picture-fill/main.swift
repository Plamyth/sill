import CoreGraphics
import Foundation

var failures = 0, checks = 0
func check(_ ok: @autoclosure () -> Bool, _ what: @autoclosure () -> String) {
    checks += 1
    if !ok() { failures += 1; print("FAIL \(what())") }
}
func near(_ a: CGFloat, _ b: CGFloat, _ eps: CGFloat = 0.0005) -> Bool { abs(a - b) <= eps }

let ipad = CGRect(x: 0, y: 0, width: 1366, height: 1024)
let ipadUpright = CGRect(x: 0, y: 0, width: 1024, height: 1366)
let panes = [ipad, ipadUpright, CGRect(x: 0, y: 0, width: 1366, height: 950), CGRect(x: 10, y: 30, width: 900, height: 600)]
let videos: [CGSize] = [
    CGSize(width: 3024, height: 1964),   // the MacBook, 1.54:1
    CGSize(width: 1512, height: 982),
    CGSize(width: 3840, height: 2160),   // 16:9
    CGSize(width: 1920, height: 1200),   // 16:10
    CGSize(width: 2732, height: 2048),   // the iPad's own 4:3
    CGSize(width: 1000, height: 1500),   // taller than every landscape pane: the vertical axis overflows
]
let pans = [PicturePan(x: 0, y: 0), PicturePan(), PicturePan(x: 1, y: 1), PicturePan(x: 0.25, y: 0.75)]

// 1. The fill rect: covers the pane, keeps the picture's shape, touches the pane on the side that does not overflow,
// and at pan 0 / 1 puts the picture's own edge on the pane's.
for pane in panes {
    for video in videos {
        let size = PictureFit.fillSize(in: pane, videoSize: video)
        check(near(size.width / size.height, video.width / video.height, 0.00001), "shape \(pane) \(video)")
        check(size.width >= pane.width - 0.001 && size.height >= pane.height - 0.001, "covers \(pane) \(video)")
        check(near(size.width, pane.width) || near(size.height, pane.height), "one side exact \(pane) \(video)")
        for pan in pans {
            let rect = PictureFit.rect(in: pane, videoSize: video, screenScale: 2, pan: pan)
            check(rect == PictureFit.fillRect(in: pane, videoSize: video, pan: pan), "rect is fillRect")
            check(rect.insetBy(dx: -0.001, dy: -0.001).contains(pane), "pane inside the picture \(pane) \(video) \(pan)")
            if pan.x == 0 { check(near(rect.minX, pane.minX), "left edge shown") }
            if pan.x == 1 { check(near(rect.maxX, pane.maxX), "right edge shown") }
            if pan.y == 0 { check(near(rect.minY, pane.minY), "top edge shown") }
            if pan.y == 1 { check(near(rect.maxY, pane.maxY), "bottom edge shown") }
            // A touch's round trip: pane point to the Mac's fraction, and back, lands where it started; every point of
            // the pane is on the picture (no letterbox to reject).
            for fx in stride(from: CGFloat(0), through: 1, by: 0.25) {
                for fy in stride(from: CGFloat(0), through: 1, by: 0.25) {
                    let point = CGPoint(x: pane.minX + fx * pane.width, y: pane.minY + fy * pane.height)
                    let n = CGPoint(x: (point.x - rect.minX) / rect.width, y: (point.y - rect.minY) / rect.height)
                    check(n.x >= -0.00001 && n.x <= 1.00001 && n.y >= -0.00001 && n.y <= 1.00001, "touch on the picture \(point)")
                    let back = CGPoint(x: rect.minX + n.x * rect.width, y: rect.minY + n.y * rect.height)
                    check(near(back.x, point.x) && near(back.y, point.y), "round trip \(point)")
                }
            }
        }
    }
}

// 2. Same shape: the picture is the pane, whatever the pan, and following changes nothing.
for pane in panes {
    let video = CGSize(width: pane.width * 2, height: pane.height * 2)
    for pan in pans {
        check(PictureFit.fillRect(in: pane, videoSize: video, pan: pan).insetBy(dx: -0.001, dy: -0.001).contains(pane), "same shape covers")
        let rect = PictureFit.fillRect(in: pane, videoSize: video, pan: pan)
        check(near(rect.minX, pane.minX) && near(rect.minY, pane.minY) && near(rect.width, pane.width) && near(rect.height, pane.height),
              "same shape: no pan \(pane) \(pan)")
        for c in [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1)] {
            check(PictureFit.follow(pan, cursor: c, in: pane, videoSize: video) == pan, "same shape: follow keeps the pan")
        }
    }
}

// 3. The Mac's pointer at 0 or 1 brings that end of the Mac's screen to the pane's edge, from any pan, any axis.
for pane in panes {
    for video in videos {
        for pan in pans {
            let left = PictureFit.follow(pan, cursor: CGPoint(x: 0, y: 0), in: pane, videoSize: video)
            let leftRect = PictureFit.fillRect(in: pane, videoSize: video, pan: left)
            check(near(leftRect.minX, pane.minX) && near(leftRect.minY, pane.minY), "cursor 0: top left shown \(pane) \(video) \(pan)")
            let right = PictureFit.follow(pan, cursor: CGPoint(x: 1, y: 1), in: pane, videoSize: video)
            let rightRect = PictureFit.fillRect(in: pane, videoSize: video, pan: right)
            check(near(rightRect.maxX, pane.maxX) && near(rightRect.maxY, pane.maxY), "cursor 1: bottom right shown \(pane) \(video) \(pan)")
        }
    }
}

// 4. The MacBook on the iPad, by the numbers: 1.54:1 on 4:3 crops the sides only, 210.7 pt in all.
do {
    let video = CGSize(width: 3024, height: 1964)
    let size = PictureFit.fillSize(in: ipad, videoSize: video)
    check(near(size.height, 1024) && near(size.width, 1576.7, 0.1), "fill size of the MacBook on the iPad \(size)")
    let middle = PictureFit.fillRect(in: ipad, videoSize: video, pan: PicturePan())
    check(near(middle.minX, -105.35, 0.1) && near(middle.minY, 0), "centered \(middle)")
    // The Apple menu at the Mac's 1.5 % from the left is off screen at first (-81.7 pt) and on once the pointer went left.
    let apple = middle.minX + 0.015 * middle.width
    check(apple < 0, "the Apple menu starts off screen")
    let after = PictureFit.follow(PicturePan(), cursor: CGPoint(x: 0.05, y: 0.01), in: ipad, videoSize: video)
    let shown = PictureFit.fillRect(in: ipad, videoSize: video, pan: after)
    check(shown.minX + 0.015 * shown.width >= 0, "the Apple menu shows after the pointer went to the left")
}

// 5. Inside the band the pan stays; the band's edge moves it just enough; the same pointer again changes nothing.
do {
    let video = CGSize(width: 3024, height: 1964)
    let fill = PictureFit.fillSize(in: ipad, videoSize: video)
    let over = fill.width - ipad.width
    let band = PictureFit.edgeBand * ipad.width
    let start = PicturePan(x: 0.5, y: 0.5)
    let shownStart = over * 0.5
    func cursorAt(screenX: CGFloat) -> CGPoint { CGPoint(x: (shownStart + screenX) / fill.width, y: 0.5) }
    for x in [band + 1, 400, 683, 1000, ipad.width - band - 1] {
        check(PictureFit.follow(start, cursor: cursorAt(screenX: x), in: ipad, videoSize: video) == start, "inside the band stays \(x)")
    }
    let near0 = PictureFit.follow(start, cursor: cursorAt(screenX: band - 40), in: ipad, videoSize: video)
    check(near0.x < start.x, "a band's edge pans left")
    let r0 = PictureFit.fillRect(in: ipad, videoSize: video, pan: near0)
    let c0 = r0.minX + cursorAt(screenX: band - 40).x * r0.width
    check(near(c0, band), "the pointer rests a band from the edge \(c0)")
    check(PictureFit.follow(near0, cursor: cursorAt(screenX: band - 40), in: ipad, videoSize: video) == near0
          || near(PictureFit.follow(near0, cursor: cursorAt(screenX: band - 40), in: ipad, videoSize: video).x, near0.x, 0.0001), "asking twice is the same")
    let sameAgain = PictureFit.follow(near0, cursor: CGPoint(x: (c0 - r0.minX) / r0.width, y: 0.5), in: ipad, videoSize: video)
    check(near(sameAgain.x, near0.x, 0.0001), "the pointer where it rests keeps the pan")
    let past = PictureFit.follow(start, cursor: CGPoint(x: 0.001, y: 0.5), in: ipad, videoSize: video)
    check(past.x == 0, "a pointer near the Mac's edge ends at the edge")
    let ahead = PictureFit.follow(start, cursor: CGPoint(x: 0.999, y: 0.5), in: ipad, videoSize: video)
    check(ahead.x == 1, "a pointer near the Mac's other edge ends there")
}

// 6. Without a pan the picture is letterboxed as before (the portrait screens, windows, external screens).
do {
    let video = CGSize(width: 3024, height: 1964)
    let fit = PictureFit.rect(in: ipad, videoSize: video, screenScale: 2)
    check(near(fit.width, 1366) && fit.height < 1024 && near(fit.midY, 512), "no pan: letterboxed \(fit)")
    check(PictureFit.rect(in: ipad, videoSize: .zero, screenScale: 2, pan: PicturePan()) == .zero, "no picture yet: zero")
    check(PictureFit.rect(in: .zero, videoSize: video, screenScale: 2, pan: PicturePan()) == .zero, "no pane: zero")
    check(PictureFit.follow(PicturePan(x: 0.3, y: 0.4), cursor: CGPoint(x: CGFloat.nan, y: 0), in: ipad, videoSize: video) == PicturePan(x: 0.3, y: 0.4), "a bad pointer changes nothing")
}

// 7. Random pointer walks: the pan stays in 0...1, the pointer is always on the pane after following, and a pointer that
// did not leave the shown part's inside never moves the pan.
do {
    var rng = SystemRandomNumberGenerator()
    var walks = 0
    for _ in 0..<20_000 {
        let pane = panes.randomElement(using: &rng)!, video = videos.randomElement(using: &rng)!
        var pan = PicturePan(x: .random(in: 0...1, using: &rng), y: .random(in: 0...1, using: &rng))
        for _ in 0..<5 {
            let cursor = CGPoint(x: .random(in: 0...1, using: &rng), y: .random(in: 0...1, using: &rng))
            let before = PictureFit.fillRect(in: pane, videoSize: video, pan: pan)
            let wasInside = (cursor.x * before.width + before.minX) > pane.minX + PictureFit.edgeBand * pane.width
                && (cursor.x * before.width + before.minX) < pane.maxX - PictureFit.edgeBand * pane.width
                && (cursor.y * before.height + before.minY) > pane.minY + PictureFit.edgeBand * pane.height
                && (cursor.y * before.height + before.minY) < pane.maxY - PictureFit.edgeBand * pane.height
            let next = PictureFit.follow(pan, cursor: cursor, in: pane, videoSize: video)
            let rect = PictureFit.fillRect(in: pane, videoSize: video, pan: next)
            let at = CGPoint(x: rect.minX + cursor.x * rect.width, y: rect.minY + cursor.y * rect.height)
            check(next.x >= 0 && next.x <= 1 && next.y >= 0 && next.y <= 1, "pan in range")
            check(at.x >= pane.minX - 0.01 && at.x <= pane.maxX + 0.01 && at.y >= pane.minY - 0.01 && at.y <= pane.maxY + 0.01,
                  "pointer on the pane \(at) \(pane) \(video)")
            if wasInside { check(next == pan, "inside: the pan stays") }
            check(PictureFit.follow(next, cursor: cursor, in: pane, videoSize: video) == next, "at rest")
            pan = next
            walks += 1
        }
    }
    check(walks == 100_000, "walks")
}

// The trackpad's pad over a filling picture (build 113): its strokes measured against what shows, not the pane.
check(PictureFit.padSpan(pane: CGSize(width: 1180, height: 820), picture: CGRect(x: -80, y: 0, width: 1340, height: 820)) == CGSize(width: 1340, height: 820), "the pad spans the shown picture")
check(PictureFit.padSpan(pane: CGSize(width: 1180, height: 820), picture: CGRect(x: 0, y: 40, width: 1180, height: 740)) == CGSize(width: 1180, height: 740), "a letterboxed picture's own height")
check(PictureFit.padSpan(pane: CGSize(width: 1180, height: 820), picture: .zero) == CGSize(width: 1180, height: 820), "no picture yet: the pane")

// Fit at the edges only (EdgeFit, build 115; the owner: "가장자리만 맞춤").
do {
    // The bands: the menu bar's 3% and the Dock's band, which is DockScrub's.
    check(near(CGFloat(EdgeFit.bottomEnter), CGFloat(1 - DockScrub.bandFraction), 0.000001), "the bottom band is the Dock's stroke's band")
    check(EdgeFit.topEnter < EdgeFit.topLeave && EdgeFit.bottomLeave < EdgeFit.bottomEnter, "each band is left farther in than it is entered")
    var e = EdgeFit()
    let walk: [(Double, Bool, String)] = [
        (0.5, false, "the middle: filling"), (0.04, false, "near the top, outside the band: filling"),
        (0.03, true, "the menu bar's band: fitted"), (0.045, true, "just out of it, inside the way back: still fitted"),
        (0.06, false, "past the way back: filling"), (0.9, false, "just above the Dock's band: filling"),
        (0.91, true, "the Dock's band: fitted"), (0.89, true, "just above, inside the way back: still fitted"),
        (0.87, false, "past the way back: filling"), (1.0, true, "the bottom edge: fitted"), (0.0, true, "straight to the top: fitted"),
        (0.5, false, "the middle again: filling"), (.nan, false, "no reading: as it was"),
    ]
    for (y, wants, what) in walk { e.pointer(y: y); check(e.wantsFit == wants, "pointer at \(y): \(what)") }
    // The change: 0.2 s, held while pressed, and back.
    e = EdgeFit()
    e.pointer(y: 0.95)
    check(e.moving && e.amount == 0, "wanted, not moved yet")
    check(e.step(0.1, held: false) && near(e.amount, 0.5), "half way in 0.1 s")
    check(!e.step(0.5, held: true) && near(e.amount, 0.5), "held: nothing moves under a press")
    check(e.step(0.15, held: false) && e.amount == 1 && !e.moving, "fitted by 0.2 s, and it stops")
    check(!e.step(0.1, held: false), "fitted: no more frames")
    e.pointer(y: 0.5)
    check(e.step(0.05, held: false) && near(e.amount, 0.75), "back toward filling")
    e.reset()
    check(e.amount == 0 && !e.wantsFit && !e.moving, "a reset fills again at once")
    check(EdgeFit.eased(0) == 0 && EdgeFit.eased(1) == 1 && near(EdgeFit.eased(0.5), 0.5), "eased ends and middle")
    var last: CGFloat = -1
    for i in 0...100 { let v = EdgeFit.eased(CGFloat(i) / 100); check(v >= last, "eased only grows"); last = v }

    // The rect: filling at 0, the whole picture fitted at 1 (the letterboxed rect), and every frame between one rect
    // that a touch maps through and back to the same place.
    for pane in panes {
        for video in videos {
            for pan in pans {
                var p0 = pan; p0.fit = 0
                var p1 = pan; p1.fit = 1
                check(PictureFit.rect(in: pane, videoSize: video, screenScale: nil, pan: p0) == PictureFit.fillRect(in: pane, videoSize: video, pan: PicturePan(x: pan.x, y: pan.y)), "fit 0 is the fill")
                let fitted = PictureFit.rect(in: pane, videoSize: video, screenScale: nil, pan: p1)
                let letterbox = PictureFit.rect(in: pane, videoSize: video, screenScale: nil)
                check(near(fitted.minX, letterbox.minX, 0.01) && near(fitted.minY, letterbox.minY, 0.01)
                      && near(fitted.width, letterbox.width, 0.01) && near(fitted.height, letterbox.height, 0.01),
                      "fit 1 is the whole picture in the pane's middle \(pane) \(video): \(fitted) vs \(letterbox)")
                check(pane.insetBy(dx: -0.01, dy: -0.01).contains(fitted), "fitted: the whole picture inside the pane")
                var previous = PictureFit.rect(in: pane, videoSize: video, screenScale: nil, pan: p0)
                for step in 1...10 {
                    var p = pan; p.fit = CGFloat(step) / 10
                    let r = PictureFit.rect(in: pane, videoSize: video, screenScale: nil, pan: p)
                    check(near(r.width / r.height, video.width / video.height, 0.0001), "every frame keeps the picture's shape")
                    check(r.width <= previous.width + 0.001, "the picture only shrinks toward fitted")
                    previous = r
                    let point = CGPoint(x: pane.midX + 0.3 * pane.width, y: pane.maxY - 2)
                    let n = CGPoint(x: (point.x - r.minX) / r.width, y: (point.y - r.minY) / r.height)
                    let back = CGPoint(x: r.minX + n.x * r.width, y: r.minY + n.y * r.height)
                    check(near(back.x, point.x) && near(back.y, point.y), "a touch's round trip at every frame")
                }
            }
        }
    }
}

// The work screen (build 117: the Mac's 4:3 virtual display made its main display, role ipadExtendedDesktop) fills the
// iPad's main scene as a monitor does. The fill is what the one-finger edge swipes (MacEdgeSwipe: the menu bar, Control
// Center, Notification Center) hang on (InputOverlay's `fillPan`), so a work screen that did not fill had none of them.
do {
    func fills(onIPad: Bool = true, mainScene: Bool = true, desktop: Bool = true, external: Bool = false, role: String? = nil) -> Bool {
        PictureFit.fills(onIPad: onIPad, mainScene: mainScene, desktop: desktop, onExternalDisplay: external, role: role)
    }
    check(fills(), "a monitor fills the iPad's main scene")
    check(fills(role: "ipadExtendedDesktop"), "the work screen fills the iPad's main scene too: its edge swipes are on")
    check(!fills(onIPad: false) && !fills(onIPad: false, role: "ipadExtendedDesktop"), "an iPhone's picture is letterboxed")
    check(!fills(mainScene: false) && !fills(mainScene: false, role: "ipadExtendedDesktop"), "the second scene's picture is letterboxed")
    check(!fills(desktop: false) && !fills(desktop: false, role: "ipadExtendedDesktop"), "a window's picture is letterboxed")
    check(!fills(external: true) && !fills(external: true, role: "ipadExtendedDesktop"), "a screen on an external display is letterboxed")
    // Filling changes nothing of how the work screen is drawn: its 2732 × 2048 pixels are the 1366 × 1024 pt pane at 2x.
    let work = CGSize(width: 2732, height: 2048)
    let letterbox = PictureFit.rect(in: ipad, videoSize: work, screenScale: 2)
    for pan in pans {
        for fit in [CGFloat(0), 0.5, 1] {
            var p = pan; p.fit = fit
            let r = PictureFit.rect(in: ipad, videoSize: work, screenScale: 2, pan: p)
            check(near(r.minX, letterbox.minX) && near(r.minY, letterbox.minY) && near(r.width, letterbox.width) && near(r.height, letterbox.height)
                  && near(r.width, ipad.width) && near(r.height, ipad.height), "the work screen filled is the pane itself \(p): \(r)")
        }
        check(PictureFit.follow(pan, cursor: CGPoint(x: 0.99, y: 0.01), in: ipad, videoSize: work) == pan, "the work screen never pans")
    }
}

if failures == 0 { print("PASS picture fill: \(checks) checks (rects, round trip, both ends reach the edges, band, same shape, letterbox without a pan, random walks, the work screen fills)") }
else { print("\(failures) of \(checks) FAILED"); exit(1) }

import CoreGraphics

/// Where the streamed picture is drawn in its pane: as the video layer's `resizeAspect` draws it (the largest rectangle of
/// the picture's shape inside the pane, in its middle), except where the picture is the pane's own pixels less a hairline,
/// which is drawn one picture pixel on one screen pixel (2026-11-25).
///
/// Why: an iPhone's Virtual Desktop is made pixel for pixel (Noah, 2026-11-24: "middle one for iPhones"): its picture's
/// space counted in the iPhone's pixels, made as a 2x desktop of that many pixels. A 2x desktop has an even number of
/// pixels a side, and an iPhone's side can be odd (an iPhone 15 Pro upright with Full Screen: 393 × 793 points, 1179 ×
/// 2379 pixels; its desktop 589 × 1189 points, 1178 × 2378 pixels). Fitted aspect-fit, that picture would be scaled by
/// 1179/1178, a hair, which resamples every pixel and softens a one-pixel text stem where it lands between two. So a
/// picture whose pixels are at most `spare` fewer than the pane's each way, and never more, is drawn at its own size from
/// the pane's top-left pixel, and the spare pixel is a hairline at its right or bottom edge. Every other picture (a
/// window, a desktop larger than the pane, an iPad's) is fitted as before; one that already fills the pane exactly is the
/// same either way.
///
/// Filling (Noah, 2026-12-17: "the Mac's screen as it is, filling the iPad with no letterbox"): on the iPad's main
/// scene a real monitor is drawn to fill the pane, as `resizeAspectFill` does, the side that overflows cropped
/// (the Mac's 1.54:1 monitor on the iPad's 4:3 loses its left and right). A `PicturePan` says which part of the
/// overflow is shown, and it follows the Mac's pointer (`PictureFit.follow`): the pointer at the picture's edge
/// brings that edge to the pane's edge, so the Apple menu and the clock, at the Mac's far left and right, can
/// still be reached. `rect` is the one place that knows, with or without a pan.
///
/// One rule for the picture's drawing and for every touch: the stream view's frame (`ZoomedStreamView`), the pointer
/// sprite (`HEVCDisplayView`) and a touch's place in the picture (`InputOverlay`) all ask `rect`. Pure (CoreGraphics),
/// checked by Tests/checks/picture-fit.
enum PictureFit {
    /// The most pixels a side the picture may be short of its pane and still be drawn one for one: an odd side's one,
    /// and a pane whose points are not whole pixels' fraction.
    static let spare: CGFloat = 2

    /// Whether a picture of `videoSize` pixels is drawn one for one in a pane of `bounds` on a screen of `screenScale`
    /// pixels a point: each side at most the pane's pixels and at most `spare` fewer. False with no picture, no pane or
    /// no scale.
    static func oneToOne(in bounds: CGRect, videoSize: CGSize, screenScale: CGFloat?) -> Bool {
        guard let s = screenScale, s.isFinite, s > 0, usable(videoSize), usable(bounds.size) else { return false }
        let pane = CGSize(width: bounds.width * s, height: bounds.height * s)
        // Within a thousandth of a pixel: a pane's points times its scale need not be a whole number.
        let wide = pane.width + 0.001 - videoSize.width, high = pane.height + 0.001 - videoSize.height
        return wide >= 0 && high >= 0 && wide <= spare + 0.002 && high <= spare + 0.002
    }

    /// The rectangle the picture is drawn in, in `bounds`' coordinates: one for one at the pane's top-left (`oneToOne`),
    /// else the largest of its shape in the pane's middle, as `resizeAspect` draws it. `.zero` while the picture's size
    /// is unknown, so a caller can tell "no video" from "top left".
    ///
    /// With a `pan` the picture fills the pane instead (`fillRect`): its rect is larger than `bounds` on the overflowing
    /// axis, and a caller that clips to the pane shows the part the pan says. Nil is the picture as before.
    static func rect(in bounds: CGRect, videoSize: CGSize, screenScale: CGFloat?, pan: PicturePan? = nil) -> CGRect {
        guard usable(videoSize), usable(bounds.size) else { return .zero }
        if let pan { return fillRect(in: bounds, videoSize: videoSize, pan: pan) }
        if oneToOne(in: bounds, videoSize: videoSize, screenScale: screenScale), let s = screenScale {
            return CGRect(x: bounds.minX, y: bounds.minY, width: videoSize.width / s, height: videoSize.height / s)
        }
        let scale = min(bounds.width / videoSize.width, bounds.height / videoSize.height)
        let size = CGSize(width: videoSize.width * scale, height: videoSize.height * scale)
        return CGRect(x: bounds.minX + (bounds.width - size.width) / 2,
                      y: bounds.minY + (bounds.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    // MARK: Filling the pane

    /// Whether the picture fills its pane (`StreamClient.pictureFillPan`): the iPad's main scene, a Mac screen, on the
    /// iPad's own screen. A monitor and the work screen alike (the Mac's iPad-shaped display, build 117): the work
    /// screen has the pane's shape, so filling draws it as before, and the Mac's edge swipes, which ride on the fill
    /// (InputOverlay's `fillPan`), are on for it too.
    static func fills(onIPad: Bool, mainScene: Bool, desktop: Bool, onExternalDisplay: Bool) -> Bool {
        onIPad && mainScene && desktop && !onExternalDisplay
    }

    /// How much of the pane's length the pointer must come within, at an edge of what shows, before the pan follows it
    /// (a tenth of the pane): inside it the picture stays where it is, so a tap in the middle never moves what was tapped.
    static let edgeBand: CGFloat = 0.1

    /// The size the picture is drawn at when it fills `bounds`: the larger of the two scales, so neither side is short.
    /// `.zero` while the picture's size is unknown.
    static func fillSize(in bounds: CGRect, videoSize: CGSize) -> CGSize {
        guard usable(videoSize), usable(bounds.size) else { return .zero }
        let scale = max(bounds.width / videoSize.width, bounds.height / videoSize.height)
        return CGSize(width: videoSize.width * scale, height: videoSize.height * scale)
    }

    /// The rectangle a filling picture is drawn in: `fillSize`, its origin moved off the pane's top-left by `pan` of
    /// what overflows each way (0 shows the left or top edge, 1 the right or bottom one). Equal to `bounds` where the
    /// picture's shape is the pane's, whatever the pan. `.zero` while the picture's size is unknown.
    ///
    /// With the pan's `fit` above 0 (EdgeFit, build 115) the rect goes, eased, toward the whole picture fitted in the
    /// pane's middle (`resizeAspect`'s rect), and is that rect at 1: the one rect the drawing and every touch read, at
    /// every frame of the change too.
    static func fillRect(in bounds: CGRect, videoSize: CGSize, pan: PicturePan) -> CGRect {
        let size = fillSize(in: bounds, videoSize: videoSize)
        guard size != .zero else { return .zero }
        let x = min(max(pan.x, 0), 1), y = min(max(pan.y, 0), 1)
        let fill = CGRect(x: bounds.minX - x * max(0, size.width - bounds.width),
                          y: bounds.minY - y * max(0, size.height - bounds.height),
                          width: size.width, height: size.height)
        let t = EdgeFit.eased(pan.fit)
        guard t > 0 else { return fill }
        let scale = min(bounds.width / videoSize.width, bounds.height / videoSize.height)
        let fitted = CGRect(x: bounds.minX + (bounds.width - videoSize.width * scale) / 2,
                            y: bounds.minY + (bounds.height - videoSize.height * scale) / 2,
                            width: videoSize.width * scale, height: videoSize.height * scale)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * t }
        return CGRect(x: mix(fill.minX, fitted.minX), y: mix(fill.minY, fitted.minY),
                      width: mix(fill.width, fitted.width), height: mix(fill.height, fitted.height))
    }

    /// The pan after the Mac's pointer moved to `cursor` (a fraction of the frame), from the pan it had. Each axis
    /// alone: the pointer inside the shown part, a band's width from its edges, leaves the pan as it was; closer to an
    /// edge, or past it, the shown part moves just far enough to put the pointer a band from that edge; and at the
    /// picture's own edge (0 or 1) the shown part ends there. So only a pointer that goes out toward an edge pans, and
    /// the pan comes to rest at once: the same pointer again changes nothing.
    static func follow(_ pan: PicturePan, cursor: CGPoint, in bounds: CGRect, videoSize: CGSize) -> PicturePan {
        let fill = fillSize(in: bounds, videoSize: videoSize)
        guard fill != .zero, cursor.x.isFinite, cursor.y.isFinite else { return pan }
        return PicturePan(x: follow(pan.x, cursor: cursor.x, pane: bounds.width, fill: fill.width),
                          y: follow(pan.y, cursor: cursor.y, pane: bounds.height, fill: fill.height))
    }

    private static func follow(_ pan: CGFloat, cursor: CGFloat, pane: CGFloat, fill: CGFloat) -> CGFloat {
        let over = fill - pane
        guard over > 0.001 else { return pan }
        let band = min(edgeBand * pane, pane / 2)
        let at = min(max(cursor, 0), 1) * fill
        var start = min(max(pan, 0), 1) * over
        if at < start + band { start = at - band } else if at > start + pane - band { start = at - pane + band }
        return min(max(start / over, 0), 1)
    }

    /// The span a trackpad laid over the picture measures its strokes against (Trackpad mode, build 113): the picture
    /// as drawn in the pane, `rect`, which a filling picture makes larger than the pane on the axis it overflows; the
    /// pane itself while there is no picture.
    static func padSpan(pane: CGSize, picture: CGRect) -> CGSize {
        picture.width > 0 && picture.height > 0 ? picture.size : pane
    }

    private static func usable(_ s: CGSize) -> Bool { s.width.isFinite && s.height.isFinite && s.width > 0 && s.height > 0 }
}

/// Which part of a filling picture's overflow shows, per axis: 0 the left or top edge, 1 the right or bottom one, the
/// middle at first (`PictureFit.fillRect`, `PictureFit.follow`). `fit`: how far the picture has gone from filling the
/// pane to fitted whole in it (EdgeFit's `amount`), 0 filling. Nothing stored: it lives with the stream's client.
struct PicturePan: Equatable {
    var x: CGFloat = 0.5
    var y: CGFloat = 0.5
    var fit: CGFloat = 0
}

/// Fit at the edges only (build 115; the owner, 2026-12-17: "가장자리만 맞춤"): the iPad's main scene shows the Mac's
/// screen filling the pane (build 111), and while the Mac's pointer is in the band of its menu bar at the top or of its
/// Dock at the bottom, the whole picture fitted in the pane instead (its full width, black above and below), so the
/// menu bar's far ends and the whole Dock show. The pointer is the Mac's, wherever it was moved from: the locked pointer,
/// a finger on the picture, a stroke along the Dock. A band is entered at `topEnter` / `bottomEnter` and left only past
/// `topLeave` / `bottomLeave`, so a pointer at a band's edge does not flicker the picture. The change takes `duration`.
///
/// Where a touch lands: the drawing and every touch read the one rect (`PictureFit.fillRect` with the pan's `fit`), at
/// every frame of the change. And while anything is pressed on the picture (a finger, the Pencil, a click), the change
/// waits (`step`'s `held`): nothing moves under a press, so a finger on a Dock icon lifts on that icon, and the change
/// runs once it has lifted. A rect kept for each touch from its start would keep a touch to what it first hit, but
/// then what is drawn and what is touched would differ until the touch ended; holding the change keeps them one. Pure.
struct EdgeFit: Equatable {
    /// The Mac's menu bar: 24 to 37 pt of a 900 to 1117 pt tall screen, about 3%.
    static let topEnter = 0.03
    static let topLeave = 0.05
    /// The Dock's band, DockScrub.bandFraction's 9% (Tests/checks/picture-fill holds them equal).
    static let bottomEnter = 1 - 0.09
    static let bottomLeave = 1 - 0.12
    static let duration = 0.2

    /// The pointer is in a band: the picture goes to fitted.
    private(set) var wantsFit = false
    /// 0 filling, 1 fitted, linear in time (the rect eases it, `eased`).
    private(set) var amount: CGFloat = 0

    /// The Mac's pointer is at `y`, a fraction of its screen from the top.
    mutating func pointer(y: Double) {
        guard y.isFinite else { return }
        wantsFit = wantsFit ? (y < Self.topLeave || y > Self.bottomLeave) : (y <= Self.topEnter || y >= Self.bottomEnter)
    }

    /// `dt` seconds on: the amount moves toward what is wanted, unless something is pressed (`held`). Whether it moved.
    mutating func step(_ dt: Double, held: Bool) -> Bool {
        let target: CGFloat = wantsFit ? 1 : 0
        guard !held, amount != target, dt > 0, dt.isFinite else { return false }
        let delta = CGFloat(dt / Self.duration)
        amount = target > amount ? min(target, amount + delta) : max(target, amount - delta)
        return true
    }

    /// Whether the amount still has to move (a frame is wanted).
    var moving: Bool { amount != (wantsFit ? 1 : 0) }

    /// Back to filling at once: a new session, another source.
    mutating func reset() { wantsFit = false; amount = 0 }

    /// The amount as the rect uses it: smoothstep, so the change starts and ends gently.
    static func eased(_ amount: CGFloat) -> CGFloat {
        let a = min(max(amount, 0), 1)
        return a * a * (3 - 2 * a)
    }
}

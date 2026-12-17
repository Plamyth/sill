import Foundation

/// The encoder's running bitrate under the quality the user picked (H8, 2026-12-17: "최고화질에
/// 레티나로 무조건"): the picked bitrate is a cap, never a promise. When a device's link cannot carry
/// it, the encoder's target comes down at once; when the link keeps up again it climbs back, step by
/// step, to the cap. The resolution (Retina) and the saved settings never move. Under a squeezed link
/// the encoder's frame rate goes first and each frame keeps its full share of bits (`plan`), the
/// bitrate only after; a still picture is sharpened back to the top quality (`StillRefine`). Only the
/// running session's properties change and frames are let through at the lower rate
/// (HEVCEncoder.setTarget), so the capture never restarts.
///
/// One per device, judged once a second from the same second LinkJudge closes (StreamServer's
/// sweep), so it reuses what the judge already measures: a short second (frames withheld), a dead
/// one, and the carried rate. The device's frame age adds the one signal the judge lacks: on
/// 2026-12-17 (Seoul → Ulsan over Tailscale, Extreme) frames stopped being withheld only because
/// they queued, and the picture aged 493–593 ms with an rtt of 578 ms.
///
/// The host runs one encoder for every device, so the encoder follows the device whose link carries
/// the most (`StreamServer.governRate`): one device's bad link never lowers another's picture; that
/// device keeps today's per-device drops and keyframe waits. Pure (Foundation only), checked with
/// swiftc (Tests/checks/rate-governor).
struct RateGovernor {
    /// One second of one device's link, as the sweep closed it.
    struct Second: Equatable {
        /// LinkJudge.isShort: at least 3 frames withheld, a tenth of the second's frames.
        var short: Bool
        /// Frames withheld from it this second.
        var withheld: Int
        /// Bytes waiting, none taken and nothing heard (LinkJudge's stalled second).
        var dead: Bool
        /// LinkJudge.carriedKbps: what the link carried while it set the pace; nil until measured.
        var carriedKbps: Int?
        /// The device's median frame age this second (ClientStats), nil without a report.
        var frameAgeMs: Int?
    }

    /// Never below 1 Mbps, HostConfig.validated()'s own floor: under it a Retina keyframe alone
    /// (1–1.6 MB) outlasts any second, so a lower target cannot help and per-device pacing takes
    /// over.
    static let floor = 1_000_000
    /// Down to this share of what the link carried: LinkJudge.headroom, the share its suggestions
    /// already fit in, so a cut lands where the host's own suggestion would.
    static let headroom = 0.7
    /// Without a measure (the judge needs 3 seconds with bytes waiting) a cut halves the target.
    static let blindCut = 0.5
    /// A cut takes at least 15 % off, even when the measure says the link carried more: frames
    /// withheld or aging say it did not keep up at this rate.
    static let leastCut = 0.85
    /// Seconds of congestion in a row that make a cut: two, so a single burst (one keyframe on a
    /// slow link) never does, and a link that is really behind is cut within 2 s, before
    /// LinkJudge's 3 of 5 calls it behind.
    static let congestedToCut = 2
    /// Frame age this far above the device's own best this connection is congestion. Relative, so
    /// a clock offset between Mac and device (frame age assumes synced clocks) never counts: normal
    /// is 8–10 ms on home Wi-Fi and 39–46 ms remote (docs/remote-bundle-plan.md), the frozen
    /// picture of 2026-12-17 was 493–593 ms.
    static let ageOver = 250
    /// A clean second: nothing withheld and the frame age within this of the device's best.
    static let ageClean = 100
    /// A climb multiplies the target by 1.5: from the floor to Extreme at 120 fps (300 Mbps) in
    /// 14 steps, from Low's 4 Mbps in 11.
    static let raise = 1.5
    /// Clean seconds in a row before a climb: LinkJudge.cleanToFine, the same 5 s the judge waits
    /// before it calls a link fine again.
    static let cleanToRaise = 5
    /// A cut within this many seconds of a climb means the climb overshot: the wait before the next
    /// climb doubles (5, 10, 20, 40, 60 s), so a link that wavers settles instead of sawing.
    static let relapseWithin = 10
    /// The longest wait, and the steady spell after a climb that forgives it back to 5 s.
    static let longestWait = 60

    /// The device's target, at most the cap of the last second closed.
    private(set) var target: Int
    private var congestedRun = 0
    private var cleanRun = 0
    private(set) var cleanNeeded = cleanToRaise
    /// Seconds since the last climb; nil when the last change was a cut (or none yet).
    private var sinceRaise: Int?
    /// The device's best frame age this connection.
    private var ageFloor: Int?
    /// The cap of the last second closed.
    private var lastCap: Int?

    /// Starts at `start`: the cap for a first device, the running target for one that joins it.
    init(start: Int) { target = start }

    /// Closes a second at the cap (the stream's bitrate the user picked, scaled to its frame rate).
    /// A target that was at the last cap follows a new one at once (the user picked another quality);
    /// one held below it stays, and is clamped by a lower cap.
    mutating func close(_ s: Second, cap: Int) {
        let lowest = min(Self.floor, cap)
        if let last = lastCap, target >= last { target = cap }
        lastCap = cap
        target = min(max(target, lowest), cap)

        var aboveBest: Int?
        if let age = s.frameAgeMs, age >= 0 {
            ageFloor = min(ageFloor ?? age, age)
            aboveBest = age - (ageFloor ?? age)
        }
        let late = (aboveBest ?? 0) >= Self.ageOver
        let congested = s.short || s.dead || late
        sinceRaise = sinceRaise.map { $0 + 1 }

        if congested {
            cleanRun = 0
            congestedRun += 1
            guard congestedRun >= Self.congestedToCut else { return }
            congestedRun = 0
            let fit = s.carriedKbps.map { Int(Double($0) * 1000 * Self.headroom) } ?? Int(Double(target) * Self.blindCut)
            let cut = max(min(fit, Int(Double(target) * Self.leastCut)), lowest)
            if let since = sinceRaise, since <= Self.relapseWithin { cleanNeeded = min(cleanNeeded * 2, Self.longestWait) }
            sinceRaise = nil
            target = cut
            return
        }
        congestedRun = 0
        cleanRun = s.withheld == 0 && (aboveBest ?? 0) < Self.ageClean ? cleanRun + 1 : 0
        if let since = sinceRaise, since >= Self.longestWait { cleanNeeded = Self.cleanToRaise }
        guard cleanRun >= cleanNeeded, target < cap else { return }
        cleanRun = 0
        sinceRaise = 0
        target = min(cap, Int(Double(target) * Self.raise))
    }

    // MARK: What the encoder runs: frame rate or picture first (H8, 2026-12-17)

    /// The encoder's frame rate and bitrate for a link budget.
    struct Plan: Equatable {
        var fps: Int
        var bitrate: Int
    }

    /// The rates a squeezed stream steps down through, below the stream's own (the user, 2026-12-17:
    /// "알아서 조절하더라도 최고품질", fps 60 → 30 → 20 before the picture).
    static let fpsLadder = [60, 30, 20]

    /// What runs on `target` bits a second under `cap` at the stream's `fps`. The picture first (the
    /// default, `prioritizeSpeed` off): the highest rate of the ladder whose frames each get the full
    /// share of the cap (cap / fps), so every frame stays as sharp as at the top quality; only below
    /// the ladder's last rate do the frames get fewer bits. Speed first (`prioritizeSpeed` on, the
    /// Mac's "Prioritize speed", which already trades quality for frames): the stream's rate, the
    /// bitrate cut. A link that recovers raises the rate first, then the bitrate, by the same rule.
    static func plan(target: Int, cap: Int, fps: Int, prioritizeSpeed: Bool) -> Plan {
        let budget = min(target, cap)
        guard !prioritizeSpeed, fps > 0 else { return Plan(fps: fps, bitrate: budget) }
        let rungs = [fps] + fpsLadder.filter { $0 < fps }
        for f in rungs {
            let full = f == fps ? cap : Int(Double(cap) * Double(f) / Double(fps))
            if budget >= full { return Plan(fps: f, bitrate: full) }
        }
        return Plan(fps: rungs.last!, bitrate: budget)
    }

    /// Whether `plan` gives each frame less than the full share of the cap.
    static func perFrameShort(_ plan: Plan, cap: Int, fps: Int) -> Bool {
        Double(plan.bitrate) * Double(fps) < Double(cap) * Double(plan.fps) * 0.999
    }

    /// A still picture sharpened to the top quality on a narrow link. VideoToolbox's rate control
    /// is by time, so the same picture handed in again after half a second of nothing gets half a
    /// second's bits: each pass is a delta that refines what the device shows, never more than the
    /// link carries (DataRateLimits holds a second to the target). There was no such pass before
    /// H8: a still window was only encoded again for a keyframe a device asked for.
    struct StillRefine {
        /// The picture must have been still this long: past a typing pause, so a pass never races
        /// the next repaint.
        static let after: CFTimeInterval = 0.5
        static let every: CFTimeInterval = 0.5
        /// 20 passes, 10 s: at the 1 Mbps floor that is about 1.25 MB, a Retina keyframe at the top
        /// quality (1–1.6 MB).
        static let passes = 20
        private(set) var done = 0
        private var lastPassAt: CFTimeInterval = -.infinity

        /// A new picture: its own passes start again.
        mutating func repainted() { done = 0 }

        /// Whether a pass is due now: only while frames get less than their full share (`short`).
        mutating func due(now: CFTimeInterval, lastRepaint: CFTimeInterval, short: Bool) -> Bool {
            guard short, done < Self.passes, now - lastRepaint >= Self.after, now - lastPassAt >= Self.every else { return false }
            done += 1
            lastPassAt = now
            return true
        }
    }

    /// The encoder's target across devices: the highest any device's link carries (one device's
    /// bad link never lowers another's picture), at most the cap; the cap with no device.
    static func encoderTarget(_ targets: [Int], cap: Int) -> Int {
        min(targets.max() ?? cap, cap)
    }

    /// "Encoder 120 fps at 300 Mbps → 30 fps at 75 Mbps, of 300 (a link carries less); resolution kept."
    static func line(from old: Plan, to new: Plan, cap: Int) -> String {
        let why = new.bitrate < old.bitrate || new.fps < old.fps ? "a link carries less" : "the link keeps up"
        return "Encoder \(old.fps) fps at \(mbps(old.bitrate)) Mbps → \(new.fps) fps at \(mbps(new.bitrate)) Mbps, of \(mbps(cap)) (\(why)); resolution kept."
    }

    /// 42_000_000 → "42", 1_500_000 → "1.5".
    static func mbps(_ bps: Int) -> String {
        let tenths = Int((Double(bps) / 100_000).rounded())
        return tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
    }
}

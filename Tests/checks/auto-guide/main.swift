// What comes up by itself to teach (iOSClient/AutoGuide.swift, build 115; the owner, 2026-12-17: "안내문구 팝업들
// 뜨는거 안뜨게좀해라"): on an iPad, nothing, through each policy that decides one; on an iPhone, each as it was.
import Foundation

var failures = 0
var checks = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String) {
    checks += 1
    if !ok { failures += 1; print("FAIL " + what()) }
}

for guide in AutoGuide.allCases {
    check(!AutoGuide.shows(guide, onIPad: true), "\(guide): never by itself on an iPad")
    check(AutoGuide.shows(guide, onIPad: false), "\(guide): an iPhone's as it was")
}

// The tour: a fresh device, the picture long since, nothing touched. An iPhone gets it; an iPad never does, in
// either layout, a fresh install's or an upgrade's (What's New alone owed).
for layout in [TourLayout.landscape, .portrait] {
    for memory in [TourMemory(), TourMemory(seen: Set(TourPolicy.steps(layout, voiceOver: false)))] {
        func moment(_ onIPad: Bool) -> TourMoment {
            TourMoment(now: 100, pictureAt: 1, layoutAt: 1, decided: false, lastActivityAt: nil, touchesDown: 0,
                       busy: false, offered: false, voiceOver: false, enabled: true, onIPad: onIPad)
        }
        let tag = "\(layout), seen \(memory.seen.count)"
        if case .show(let steps) = TourPolicy.automatic(moment(false), layout, memory) {
            check(!steps.isEmpty, "\(tag): the iPhone's tour has steps")
        } else {
            check(false, "\(tag): an iPhone still gets the tour by itself")
        }
        check(TourPolicy.automatic(moment(true), layout, memory) == .pass(.nothingOwed), "\(tag): an iPad never gets it by itself")
    }
}
// Opened by a person, it is there on an iPad: Settings' Take the Tour and What's New.
check(TourPolicy.replay(.landscape, voiceOver: false) != nil, "Take the Tour still opens it")

// Full screen's hint as the controls hide.
check(FullScreenPolicy.showsHint(shownBefore: 0, forced: false, onIPad: false), "the iPhone's first hide: the hint")
check(!FullScreenPolicy.showsHint(shownBefore: 0, forced: false, onIPad: true), "an iPad's first hide: none")

// The link's line: an iPad's says the status alone.
let report = LinkReport(state: LinkReport.behind, withheldPerSecond: 52, bitrate: 40_000_000, carriedKbps: 6_400, suggestedBitrate: 4_000_000, suggestedCaptureScale: 1)
let phone = AwayCopy.streamLine(link: report, away: nil, mac: "Mac mini")
let pad = AwayCopy.streamLine(link: report, away: nil, mac: "Mac mini", onIPad: true)
check(phone?.contains("설정에서") == true, "the iPhone's line advises: \(phone ?? "nil")")
check(pad == "Mac mini 연결 속도가 스트리밍을 따라가지 못합니다.", "an iPad's line is the status alone: \(pad ?? "nil")")

print(failures == 0 ? "auto-guide: all \(checks) passed" : "auto-guide: \(failures) of \(checks) FAILED")
exit(failures == 0 ? 0 : 1)

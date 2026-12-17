// The first-run tour's bar card on an iPad (iOSClient/TourPolicy.swift): the iPad's bar has no strip of windows, so the
// card lights no strip, says nothing of long-pressing a window or of the window list, and says how to bring Sill's
// menu in (⌃⌥⌘S, two fingers down from the top); the iPhone's card is the one it was.
import Foundation

var failures = 0
var checks = 0
func check(_ ok: Bool, _ what: @autoclosure () -> String) {
    checks += 1
    if !ok { failures += 1; print("FAIL " + what()) }
}

func card(_ device: String, _ layout: TourLayout, voiceOver: Bool = false, menus: Bool = true) -> TourCopy {
    TourPolicy.copy(.bar, layout, mac: "Mac", device: device, voiceOver: voiceOver, firstOfRun: true,
                    features: TourFeatures(menus: menus))
}
func words(_ c: TourCopy) -> String { ([c.title, c.hint] + c.rows.map(\.text)).joined(separator: "\n") }

for layout in [TourLayout.landscape, .portrait] {
    for voiceOver in [false, true] {
        for menus in [false, true] {
            let c = card("iPad", layout, voiceOver: voiceOver, menus: menus)
            let w = words(c)
            let tag = "iPad \(layout) voiceOver \(voiceOver) menus \(menus)"
            check(!w.contains("창을 길게") && !w.contains("창 목록") && !w.contains("각 창"), "\(tag): nothing about the window list or a window's hold: \(w)")
            check(w.contains("⌃⌥⌘S") && w.contains(voiceOver ? "조작 버튼 표시" : "두 손가락으로 화면 위쪽 가장자리에서 아래로") && !w.contains("왼쪽 가장자리"), "\(tag): how to bring Sill's menu in: \(w)")
            check(c.rows.count <= 4, "\(tag): at most four rows")
            check(w.contains("메뉴 닫기") && w.contains("⌃⌥⌘S") && (voiceOver || (w.contains("두 손가락으로 위로 쓸어올리거나 ⌃⌥⌘S, 메뉴의 닫기 버튼") && w.contains("화면을 눌러도 메뉴는 닫히지 않고"))),
                  "\(tag): how to close the open menu: \(w)")
            check(c.hint.contains("앱과 데스크탑") && c.hint.contains("Mac의 메뉴 막대"), "\(tag): the hint names the Apps and Desktop buttons and the Mac's own menu bar: \(c.hint)")
            check(!c.rows.contains { $0.text.contains("메뉴에서") }, "\(tag): no Menus button row on an iPad (build 112)")
            check(w.contains("세 손가락은 편집, 네 손가락은 Mac 화면 전환") && w.contains("생산성 제스처") && w.contains("모서리에서 손가락으로 쓸어넘기기"),
                  "\(tag): the fingers by count, and iPadOS's gestures off (build 113): \(w)")
            check(w.contains("Stage Manager에서도 Mac에 연결된 동안에는 Sill이 화면 전체를 씁니다"),
                  "\(tag): the window held at the screen's size while connected (build 114): \(w)")
        }
    }
    check(TourPolicy.targets(.bar, layout, iPad: true) == [.desktop], "iPad \(layout): Desktop lit, no strip, no Menus button")
    check(TourPolicy.targets(.bar, layout) == [.strip, .menus, .desktop], "\(layout) as before off the iPad")
}
check(card("iPad", .landscape).hint.hasPrefix("상단") && card("iPad", .portrait).hint.hasPrefix("화면 아래"), "the hint says where the bar is")
for t in [TourTopic.touch, .settings, .laptop] {
    check(TourPolicy.targets(t, .portrait, iPad: true) == TourPolicy.targets(t, .portrait), "\(t): the iPad changes only the bar's targets")
}

// The iPhone's card is the old one.
for layout in [TourLayout.landscape, .portrait, .phone] {
    let w = words(card("iPhone", layout))
    check(w.contains("창을 길게 누르면") && w.contains("창 목록") && !w.contains("⌃⌥⌘S"), "iPhone \(layout): the window list's words as before: \(w)")
}

print("tour-ipad: \(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)

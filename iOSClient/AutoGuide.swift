/// The explanations that come up by themselves, to teach rather than to report (build 115; the owner, 2026-12-17:
/// "안내문구 팝업들 뜨는거 안뜨게좀해라"): on an iPad, none. Their words stay where a person opens them: Settings'
/// Take the Tour and What's New, and each switch's footnote. What reports a state is no guide and is not here: the
/// link lost or coming back, an error, the link's status line, a chip for the clipboard or a file, the system's own
/// asks (Local Network, the microphone, the photo library). Pure: the policies that decide each one ask it
/// (Tests/checks/auto-guide).
enum AutoGuide: CaseIterable {
    /// The first-run tour and What's New, a beat after a session's first picture (TourPolicy.automatic).
    case tour
    /// How to bring the controls back, the first few times they hide (FullScreenPolicy.showsHint, FullScreenHint).
    case fullScreenHint
    /// The link's line saying what to do about it (lower the quality in Settings, and how to open it): the status
    /// alone stays (AwayCopy.streamLine).
    case linkAdvice

    static func shows(_ guide: AutoGuide, onIPad: Bool) -> Bool { !onIPad }
}

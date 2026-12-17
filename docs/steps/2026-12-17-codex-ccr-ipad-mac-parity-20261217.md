**The iPad connects to a full-screen Mac picture: no Sill bar, Dock or window strip, the iPad's own extended desktop first, ⌃⌥⌘S for Sill's interface (2026-12-17, branch `codex/ccr-ipad-mac-parity-20261217` from 94315365, build 110).**

P1 of `docs/ccr-ipad-mac-parity-plan.md` ("꽉 찬 맥 화면"), with Noah's decisions of 2026-12-17 and the 2026-11-03 one (the extended desktop as the
first screen). Not on a device yet: the list at the end is for the real iPad.

- **Hidden by default, once.** An iPad's stream screen hides its interface (the existing full screen, `ChromeLevel.hidden`) as soon as nothing
  keeps it shown (`FullScreenPolicy.hideAllowed`: no tour, no pairing, no lock cover, a source streaming). `StreamScreen.autoHidePending` makes
  that one hide per connection; a person who brought the interface in keeps it until they put it away, and Settings or the drawer opened first
  end the wait. A new connection makes a new screen, so each connection starts hidden again. Phones and secondary scenes are untouched.
- **What brings it back by itself, and what no longer does.** `mustShow` keeps the tour, a pairing, the Mac's lock cover, the off-console view,
  nothing streaming and a window that does not fill the screen: each of those needs a control or makes the edge swipe a guess. The link's line
  ("The link can't keep up…") is gone from the list (`ShowReason.linkLine`, `Situation.linkLine`): it already draws over the hidden picture as a
  line (`LinkLineView`) and goes by itself. Recording's light and the Sentry/reconnect states were already overlays or their own screen.
- **Dock and strip.** `RemoteDock` is not shown on an iPad (`!isPadDevice` in the bottom inset) and `TopBar` has no `WindowStrip` there (a
  `Spacer` keeps the buttons on the right). Both stay for the iPhone: the same files build SillPhone, whose Dock and strip are its own way to
  switch windows. `client.dockApps`, `activateApplication` and the wire's `dockApps` stay: SillPhone and the activation check use them. The
  iPad's portrait bar (`PortraitStreamScreen.windowBar`) still has its strip when it is brought in.
- **Bringing Sill's interface in.** The swipe in from the left edge is as before. New: **⌃⌥⌘S** (`SillMenuChord`, `FullScreenPolicy.summon`)
  from a hardware keyboard brings it in while hidden and puts it away while shown (if a hide may start). Why this chord: three modifiers and the S
  of Sill, so no Mac shortcut a person types into the picture is taken (a Mac app's own ⌃⌥⌘ chords are letters it names itself, and ⌘S, ⌥⌘S, ⌃⌘S,
  ⌃⌥⇧⌘S stay the Mac's: the check pins that), and iPadOS keeps nothing on it. The input view takes it in `forward(...)` (pressesBegan) before
  the key goes to the Mac: the S goes nowhere, down or up (`summonKeyDown`); the three modifiers were sent already, as for any chord, and come
  up with the keys. One channel only: a second one (a UIKeyCommand, the menu bar) would fire the toggle twice. The B way (a Mac menu bar item)
  is the host's and not in this step. The hint and Settings' footnote say both ways.
- **The extended desktop, first.** `StreamScreen.askDefaultExtendedDesktop` calls `client.selectIPadExtendedDesktop()`, the call the monitor
  chooser's own button makes, once per connection, the moment `canSelectIPadExtendedDesktop` (the Mac supports it, the first viewport is out) is
  true: after the first viewport goes out and when the flag changes. A Mac without it is never asked (the flag stays false). Picking another
  monitor in the chooser sets `StreamClient.defaultExtendedDesktopOpen` false for the launch (static, nothing stored): later connections do not
  ask again, which is "the person's pick is kept", and only a new launch of the app asks again. The stream may show the Mac's main display
  for a moment first, if the automatic display pick answers before the viewport; not measured.
- **No letterbox.** `IPadViewportSizing.initialSurface` takes the room with the interface hidden (`hiddenRoomSize`, the whole iPad screen) as
  the extended desktop's size, so the Mac makes it as big as the screen; the 8 pt margin both sides is for a Mac the room is not known for.
  It is the session's first viewport's native size and does not change when the interface comes in (it is taken once, `lastViewport`).
- **Keys after another app.** `HardwareKeyboardPolicy` already took the keyboard back for the hardware keyboard when the last taker (the
  scene going inactive is one) closed; what it could not do is retry when UIKit refused the first responder (the window not key yet):
  the rule then held nothing until some other moment. New `foregrounded()`, a moment like the others, called by `InputOverlayProxy` on
  `UIApplication.didBecomeActive` and on its own window becoming key. The person's own software keyboard is still not brought back: with a
  hardware keyboard attached the keys go to the Mac either way, which is what Noah asked.
- **Build and notes.** 110 (iPad target only; SillPhone stays 4); `IPadReleaseNotes.json` has the 110 entry.

**Checks.** `full-screen` (101,616, the chord, the summon rule, six reasons), `hardware-keyboard` (186, the trip to another app, the refused take,
`foreground` in the 20,000 sessions, two new mutants), `menu-state` (215, the whole-screen extended desktop in both turns), `ipad-test-destinations`,
`ipad-app-update`, `monitor-selection`, `viewport-bounds`. `ipad-extended-display`, `ipad-extended-recovery`, `ipad-keyboard-viewport` and
`ipad-provisioning-viewport` have no `run.sh` and run on the Mini; their fixtures do not compile or assert on the base either (the first: 6
errors before and after; the recovery one: 78 before and after; `ipad-keyboard-viewport` stops at a `DuoLayout.of(geo.size).isPortrait`
assertion the base lacks). Their static preflights pass as before. `iPad-remote-audio` fails on the base too (RecordingTap).

**Left alone.** While the interface is hidden the tour waits (`tourBusy`), so a first-time iPad sees it only after bringing the interface in. Mac menu bar item (B), the Mac Dock auto-hide (H1),
pointer lock, drops, the connection's keep-alive: the plan's later steps.

**For Noah, on the real iPad** (12.9", Host 256): connect and see the Mac's extended desktop to all four edges, the Mac's menu bar and Dock
in the picture, no iPad status bar or home bar; ⌃⌥⌘S in and out with an external keyboard, and nothing typed into the Mac; the left-edge swipe;
Settings › Full Screen still works; a Mac without the extended desktop (the old Host) connects and streams its main display; pick another
monitor, disconnect, connect: that monitor, not the extended desktop; quit the app: the extended desktop again; go to another app and back
(Home, the app switcher, Slide Over): the external keyboard types into the Mac without a tap; a locked Mac: the interface comes in, and goes again when the Mac is unlocked (one a person summoned first stays).

## Review fixes (same day, same build 110, not uploaded)

An independent review of 02023e48 found three important points and three nits. Each is fixed here.

1. **An interface that came back by itself now goes away again** (`StreamScreen.shownByItself`, `FullScreenPolicy.putAwayAgain`). `showChrome(person: false)`
   on an iPad (a `mustShow` reason: the Mac's cover, off-console view, a window that does not fill the screen, nothing streaming, the tour) marks the
   interface as Sill's own; `autoHideInterface` (already on `hideAllowed`'s change) puts it away the moment `hideAllowed` is true again. A person's
   showing (swipe, ⌃⌥⌘S, Settings, shake) clears the mark, so theirs stays until they put it away; so does anything they open over it
   (`somethingOpen`, as for `autoHidePending`) and any hide. The "display changed" show is an event with no reason that lasts, so there would be no
   moment to put it away: on an iPad it no longer shows the interface (it only ends a window fit and resets the zoom); the iPhone is as before.
   Only an iPad's main scene is marked, so the iPhone never hides by itself. Pinned in `full-screen` (the rule's eight cases, four new mutants A1-A4).
2. **No window strip on the iPad's portrait bar** (`PortraitStreamScreen.windowBar`): a `Spacer` in the strip's place when `isPad`, as the landscape
   bar does; the iPhone's `phoneRow2` is untouched.
3. **The tour's bar card on an iPad** (`TourPolicy.copy(.bar)`, `targets(..., iPad:)`, `TourOverlay`): title "Sill 메뉴와 데스크탑", one row that
   says the Sill menu is hidden and comes with ⌃⌥⌘S or the left-edge swipe (VoiceOver: the "조작 버튼 표시" action or ⌃⌥⌘S), the Menus and Desktop
   rows as before, a hint without the window list, targets `[.menus, .desktop]`. The iPhone's card and targets are unchanged. The older `tour` check
   does not compile on the base (it predates the 0.7 tour: no `.sharing` topic, no `.keyboard` target, missing sources in its `run.sh`); it was
   failing before 02023e48 and is not repaired here. The new `tour-ipad` check pins the iPad's card and that the iPhone's is the old one.
4. **Connection memory cycle** (`StreamScreen`): `overlay.onSillMenu = nil` in the screen's `onDisappear`. The closure held the screen, whose `@State`
   holds the proxy, so the proxy and its two notification observers outlived the connection.
5. **Release notes and the link line**. The 110 entry said the link-speed line "shows only briefly"; it shows as long as the link is behind and goes 2 s
   after (`LinkLine`). The note now says that, and that the interface no longer comes in for it. `AwayCopy.streamLine(..., onIPad:)` adds "⌃⌥⌘S나 왼쪽
   가장자리 쓸어넘기기로 설정을 열 수 있습니다." on an iPad only (its text is shown by `StreamScreen.linkReportLine`, which the iPhone shares: it
   passes `onIPad: false` there), and the line may take three lines there. Two release-note lines now (the put-away rule, the link line); `away-copy` pins
   both forms.
6. **iPhone**: the policy functions are new and the iPad's alone (`shownByItself` is set only on an iPad's main scene, `autoHidePending` was already),
   the tour and link-line words take a device flag defaulting to the iPhone's old words, the portrait bar and display-change changes are `isPad` branches.
   `linkLine` removed from `mustShow` in 02023e48 stays as it is: for the iPhone it means the bar no longer comes in when the link slows, which is harmless
   (the line itself shows over the picture) and was left shared.

**Known behavior, not changed.** On a reconnect the Apps drawer selection is overlaid by the extended desktop ("connect starts with the extended desktop",
Noah's decision), as noted in the review.

## Closing the menu by hand (build 111, same branch, PR #150)

Noah's ask after trying 110: the open Sill menu had no touch way to close. Two are added, iPad main scene only (`StreamScreen.closesMenuByHand`);
the iPhone and secondary scenes are untouched. Both are `FullScreenPolicy` rules, so they hold only while `hideAllowed` (nothing open over the stream:
no Settings panel, drawer or pull-down, and nothing that would bring the menu straight back, as with `summon`).

- **Swipe away** (`MenuSwipeAway`, `FullScreenPolicy.swipeAwayCloses`, `View.sillMenuSwipeAway` in `FullScreen.swift`). A drag to the left over the
  menu's bar (landscape `TopBar`, portrait `windowBar`), judged at the lift: 40 pt or more, no steeper than 45 degrees, or a flick of 16 pt or more
  whose predicted coast is 120 pt. It is a SwiftUI `DragGesture` on the bar beside its buttons, not a window recognizer like the swipe in
  (`RevealEdgePan`): a one-finger drag over the picture is the Mac's scroll, sideways too, so a window-wide swipe-left would steal it. The pair is
  therefore "the bar goes back the way it came", not "anywhere on the screen".
- **Tap to close** (`FullScreenPolicy.tap`, `InputOverlayProxy.tapClosesMenu`). A finger's single tap on the picture closes the menu and goes no
  further: `InputOverlayView.handleTap` (and, in Trackpad mode, `TrackpadSurface.handleTap` over the picture) asks the stream screen first and sends
  the click only when it says no. A tap with the menu hidden is the Mac's click as before.
- **Why a pointer's click is left out.** A trackpad or mouse click never reaches `handleTap` (it comes by `touchesBegan` as `.indirectPointer`) and
  `FullScreenPolicy.tap(by: .pointer)` is `sendToMac`. Someone with a pointer has ⌃⌥⌘S, and a click the Mac never gets while the person is working
  is worse than one more key chord. The Pencil is the pointer's too. Pointer users close the menu with ⌃⌥⌘S.
- **Words.** Settings' Full Screen footnote on an iPad adds `Copy.closeLine` (`Copy.settingsFootnote(onIPad:)`; the iPhone's line is as it was);
  the tour's iPad bar card has a "메뉴 닫기" row (VoiceOver: ⌃⌥⌘S again, since a touch tap is VoiceOver's focus move); `hintLine` is the hidden state's
  line (how to bring the menu in) and is unchanged; `IPadReleaseNotes.json` has the 111 entry. iPad target `CURRENT_PROJECT_VERSION` 111, SillPhone stays 4.
- **Checks.** `full-screen` pins the tap (finger closes, pointer goes to the Mac, a panel or a reason to show means nothing, a hidden menu is a plain
  click, iPhone as before), the swipe's distance, direction, 45 degree limit and flick, and new mutants T1-T5, V1-V3, V5-V13, N1 (a swipe-right mutant is equivalent: the distance test already refuses it; `W1` of the shake's words was NOT APPLIED before this step). `tour-ipad` pins the
  new row.
- **Not measured.** On a device: that the bar's drag does not make a button's tap feel late, that a finger tap that closes the menu does not also
  reach the Mac (the code returns before the click), and the tap in Trackpad mode (the same hook as the direct mode's, not exercised).

## The Mac's own screen, filling the iPad (build 111, same branch, not uploaded)

Noah, 2026-12-17, after 110: "connect, show the MacBook's own screen, but fill the iPad with no letterbox." This **replaces** 2026-11-03's "the extended
desktop is the first screen" and 110's automatic request for it. The plan's "기본 화면" row says so.

- **Removed (110's code, no leftovers).** `StreamScreen.askDefaultExtendedDesktop`, `defaultExtendedPending` and its two callers (the
  `canSelectIPadExtendedDesktop` change and the first viewport), `StreamClient.defaultExtendedDesktopOpen` (static and instance), and the chooser's
  `defaultExtendedDesktopOpen = false` line. The automatic display pick (`requestAutomaticDisplay`) was never changed: it picks the Mac's main
  real monitor (`isMain && role == nil`) and only stands aside while an extended desktop is wanted (`wantsExtendedDesktop`, false until a person asks), so a
  plain connection now streams the main monitor. The iPad's extended desktop stays in the monitor chooser (`selectIPadExtendedDesktop`) and its
  whole-screen size (`IPadViewportSizing.initialSurface(room:)`) is kept: it is what that button asks for.
- **Fill.** `PictureFit.rect(..., pan:)`: with a `PicturePan` the picture is `fillRect` (the larger of the two scales, the overflowing side cropped,
  the origin moved by `pan` of the overflow); nil is the letterboxed picture as before. `rect` stays the one rule for the layer
  (`HEVCDisplayView.pictureFrame`: `nativeLayer` and the shield take the fill rect, the view clips to the pane only while filling), the sprite
  (`placeCursor`) and every touch (`InputOverlayView.videoRect` feeds `normalized`, scroll steps and the composition anchor), so a tap and the Mac's
  click are one point. Zoom composes as before: it scales the whole pane about its middle and `unzoomedPoint` runs before the rect.
- **Where it applies.** `StreamClient.pictureFillPan`: an iPad, not a secondary scene, `active == .desktop`, the active display a real monitor
  (`role == nil`), the view not on an external screen, and only where the screen asks (`StreamView.fills`, `InputOverlay.fillPan`: the landscape
  `liveContentArea` on an iPad). Not for the iPad's extended desktop (already the pane's shape), a window, the portrait/laptop layout, an external screen
  or an iPhone: all still letterboxed exactly as before.
- **Following the pointer: the edge band, not the offset-proportional rule.** The pan is the part of the overflow that shows, and `PictureFit.follow`
  moves it only when the Mac's pointer comes within a band (a tenth of the pane) of the edge of what shows, just far enough to put the pointer a band in;
  at the Mac's own edge (0 or 1) the shown part ends there. I tried the suggested `offset = cursor.x * overflow` on paper first. It has the nicer
  invariant (the pointer is always at cursor x of the pane) but it moves the picture under every tap that lands away from the last pointer (up to the
  whole overflow, 210 pt on the 12.9" with a MacBook), and a tap's move and click are computed one after the other, so the pan that follows the move
  must not change what the click maps to; with the band the picture does not move at all for a tap or drag in the middle nine tenths, which is where
  nearly all of them are. The cost: reaching the Apple menu by touch takes one tap near the left edge (it shows what is there, and that tap goes to what
  is there) before the menu bar's left end shows; a pointer or trackpad moves there without a click.
- **Where the pointer comes from.** `pointerFeed.current.anchor`: this device's last position (every direct touch, pointer and trackpad send) or the
  Mac's report, whichever is newer. `followPictureCursor` runs after each report (`renderPointer`) and after each pointer position sent
  (`pointerNote`, one main hop each, nothing when the picture does not fill). It is main-thread, the pan is a plain property (no SwiftUI redraw), and it
  lays the display view out again only when the pan changed. A new frame size or the session's end puts the pan back in the middle.
- **Checks.** New `picture-fill` (305,452: rects of six shapes on four panes, a touch's round trip, cursor 0 and 1 showing the Mac's ends from any
  pan, the MacBook on the iPad by the numbers and the Apple menu coming on screen, the band, same shape means pan 0, no pan means letterboxed, 20,000
  random pointer walks: the pointer is always on the pane and an inside pointer never moves the pan). `menu-state`'s geometry probe takes `fillPan`.
- **Not measured, for the real iPad.** That the layer's frame changing at touch rate is smooth; the fill's resampling (1.54:1 scaled to 1024 pt tall,
  a non-integer scale, as the fit was); Trackpad mode's pad still maps its own size to the whole frame (a swipe across the pad moves the pointer a
  seventh further than the picture shows); Follow the Pointer's zoom pan in the landscape screen is unchanged and independent.

## Build 112: pointer lock (P2)

- **Where the preference lives: (b), the window's own root, not (a) a new root.** The app is a SwiftUI `WindowGroup`, so UIKit asks SwiftUI's
  hosting controller for `prefersPointerLocked`. (a) would mean a UIKit scene delegate putting a `UIHostingController` subclass at the root of every
  scene, which replaces the lifecycle the second scene and the external display's scene ride on. (b) is one getter: `PointerLockRoot` gives the root's
  class (`class_replaceMethod`, once per class) a `prefersPointerLocked` that answers per instance from a set the stream screen writes through
  `FullScreenEdges.Anchor` (it already sits on the window), and calls `setNeedsUpdateOfPrefersPointerLocked()` at each change. Everything else about the
  hosting controller stays SwiftUI's. Not an `object_setClass` subclass: SwiftUI's hosting controller is a Swift generic class, which the runtime's
  dynamic subclassing does not support safely.
- **When it asks.** `PointerLockPolicy.wants`: an iPad, the main scene on its own screen, streaming, Sill's menu away (`chrome == .hidden`), nothing of
  Sill's open (Settings, a drawer, a pull-down, the tour, a pairing, the canvas). The system's answer is read back (`UIPointerLockState.isLocked`, its
  change notification); only a real lock switches input over, so a refusal in Split View or Stage Manager keeps the touch, hover and scroll paths.
- **Locked input.** `LockedMouse` reads every `GCMouse` while locked: motion through `PadCursor` (adopt the feed's anchor, catch up on re-seeds, move,
  clamp: the on-screen trackpad's cursor), at one drawn-picture point per point of travel (`PictureFit.rect` with the fill's pan), y flipped; buttons
  through `LockedButtons` (one down or up per change, a move while held is a drag, every held button comes up when the lock ends); scroll as plain
  deltas at the cursor. The sprite shows this device's own pointer (`.trackpad`, and the layout flag on while locked), since iPadOS draws none. The
  input view ignores `.indirectPointer` touches, the pointer's hover and the trackpad's and wheel's scroll events while locked, so nothing goes twice.
  The filling picture follows each position sent (`followPictureCursor` from `pointerNote`), as in 111.
- **Checks.** New `pointer-lock` (the five conditions, steps and scroll as fractions, accumulation, the clamp at the Mac's bottom edge, re-seeds,
  20,000 random moves stay in the frame, the buttons' edges and their release).
- **Not proven, for the real iPad.** That the system grants the lock in full screen and refuses it in Stage Manager; whether a trackpad's tap to click
  and two-finger click reach `GCMouse` as button presses; the scroll's sign and units from `GCMouse` (taken as points, natural direction).

## Build 112: the menu by two fingers, the bar, the bottom edge, the Dock, the kept shortcuts

- **B, two fingers from the top.** `TwoFingerMenuSwipe` (FullScreenPolicy) judges, `MenuSwipePan` on the window holds: with the menu away two fingers
  landing in the 48 pt band under the top inset and going down open it; any landing below the band is let go at once (so the Mac's scroll and Dock wait
  for nothing). With the menu shown two fingers up close it anywhere; down or sideways stay the Mac's scroll. One finger, three fingers, something open:
  not this rule's. Same judging distance and clock as the left edge's swipe (`EdgeSwipe.judgeAfter`, `decideWithin`). Removed: the menu bar's swipe
  away (`MenuSwipeAway`, `swipeAwayCloses`, `SillMenuSwipeAway`, its calls and checks); on an iPad the left edge's swipe in, its pointer dwell and its
  deferral. The iPhone keeps all three. Copy: the hint, Settings' line, the tour's iPad card, AwayCopy's iPad line.
- **C, the bar.** `IPadToolbarLayout.menusInline` is false on an iPad (the Apps button stays; its room goes to the Canvas button). The keyboard:
  attach and detach already act at once (`HardwareKeyboardMonitor`, GameController's notifications, `HardwareKeyboardPolicy.keyboard(attached:)`).
  `softwareKeyboardWanted(attached:macTextFocus:)` fixes when the software keyboard would come up by itself, but StreamProtocol has no message saying
  a Mac text field has the focus (only cursorShape 14 and cursorKind 50), so it is not wired and the Keyboard button stays. Host contract needed: a
  host→client message with text-input focus true or false (from the focused AX element's role and its editable attribute), sent on each change.
- **D, the bottom edge.** `FullScreenPolicy.deferredEdges`: an iPad with the menu away defers its bottom edge only (the top stays the system's:
  Control Center, the notifications); an iPhone its left edge. `persistentSystemOverlays(.hidden)` was already on. With RevealEdgePan off on an iPad and
  `MenuSwipePan` letting go of landings below its band, nothing in the window holds a finger at the bottom (pinned in the full-screen check).
- **E, the Dock.** `DockScrub`: same moments as the pointer lock's; one finger landing in the bottom 9% of the Mac's screen (`normalized`, the same
  picture rect as the fill and follow) moves the pointer there at once, follows the slide with moves, clicks once at the lift; slid more than 10% above
  the band it lifts without a click; a second finger gives it up. The overlay's recognizers refuse that touch (`shouldReceive`), so it is never a tap,
  hold or scroll. Check: `dock-scrub`.
- **F, the shortcuts iPadOS keeps.** `SystemShortcuts`: ⌘Space, ⌘Tab, ⌘⇧Tab, ⌘H, ⌘⌥D, ⌘⇧3/4/5 as key commands wanting priority over the system, on an
  iPad too (⌘H once when the Mac's ⌘ shortcuts are claimed); while the pointer is locked GameController's keyboard hears them too. `Gate` sends one
  press heard by both channels once; each goes as down and up at once through `ForwardedKeys.commanded`, so no key is left held. The log: Console.app or
  `log stream --predicate 'subsystem == "sill.shortcuts"'` ("마지막으로 받은 단축키: ⌘Space (UIKit) - 맥으로 보냄"); a shortcut that never shows
  there was not received. Check: `system-shortcuts`.
- **Not proven, for the real iPad.** Whether iPadOS 27 hands ⌘Space and ⌘Tab to either channel at all; whether setting GameController's key handler
  changes what UIKit gets; the two-finger band's feel next to Control Center; that the bottom deferral gives the Mac's Dock the first touch in Stage
  Manager; the Dock's magnification under a finger's moves.

## Build 114: the window held at the screen's size while connected

- **Why.** In Stage Manager a finger from a bottom corner grabbed the window's own resize handle and shrank Sill, so build 113's corner swipes
  (⌘⇧3, ⌘⇧5) and the Dock scrub lost the touch. The user chose "연결 중 고정": held only while a Mac is on the iPad's main scene, free otherwise.
- **The API, and why it.** `UIWindowScene.sizeRestrictions` (`UISceneSizeRestrictions.minimumSize`, `maximumSize`), both set to
  `scene.screen.bounds.size`. Sources: the iPhoneOS 27.0 SDK header `UISceneSizeRestrictions.h` ("Sizing preferences for the scene … returned
  … if the platform supports scene resizing"; "The system imposes limits on each preference that may result in it not being honored";
  `allowsFullScreen` "Currently only honored on Mac Catalyst"); TN3192 (rev. 2026-10-09): `UIRequiresFullScreen` no longer opts out of resizing
  on iPadOS 27, `UISceneSizeRestrictions` is the way to express a preferred size, and after a rotation "the system will re-evaluate the size
  restrictions against the scene's new bounds". Nothing else on iOS asks for a size: `UIWindowScene.GeometryPreferences.iOS` carries
  `interfaceOrientations` only (header), `systemFrame` is Mac Catalyst's, `resizingRestrictions` visionOS's. So step 2 ("grow the window if it is
  smaller") has no public call of its own; the raised minimum is the request, and whether iPadOS grows an already smaller window at once is not
  documented. Not used: `UIRequiresFullScreen` (deprecated, ignored on 27, and it would hold the window always, not only while connected).
- **The rule.** `SceneSizeLock` (FullScreenPolicy.swift): locks only on an iPad's main scene, on its own screen (not an external display), while
  connected; the limits are the screen's size both ways, or the system's own as first read. `SceneSizeLockApplier` (FullScreen.swift), a background
  of StreamScreen (shown only while connected): applies at every layout (a turn, a display move) and at every change of the situation, and puts the
  system's limits back when the situation stops locking or the stream screen goes. It writes only on a change and logs "scene size: …".
- **Words.** The tour's iPad card, the fingers row: `FullScreenPolicy.Copy.stageManagerLine`. Release notes 114.
- **Checks.** `full-screen` (the sixteen situations, turns, a new screen size, a zero size, the line) and mutants Z1–Z6; `tour-ipad`.
- **Not proven, for the real iPad.** That iPadOS 27 Stage Manager honours min = max = screen (the header says it may not); whether an already
  shrunken window grows back at once on connect; that the corner handle no longer shrinks Sill and the corner swipes and Dock scrub then reach the
  Mac; the turn (TN3192 and the forum report of a stale stretched frame after rotation with a large minimum, thread 819282); release on disconnect.

## Build 114: Sill's menu as a switch, and no Keyboard button on the iPad's bar

- **Why.** The user (2026-12-17): "화면 입력되면 상단메뉴바 바로 자동숨김 처리되는거 빼자. on/off처럼 동작해야할거같애." And the Keyboard button
  off the bar.
- **On and off.** Build 111's tap to close (`FullScreenPolicy.tap`, `CloseTouch`, `TapOutcome`, `closeMenuByTap`, the `tapClosesMenu` hooks in
  InputOverlay, TrackpadView, PortraitStreamScreen) is deleted: a tap on the picture is always the Mac's click. A person's showing now ends the
  connection's one hide (`FullScreenPolicy.connectionHidePending`): before, two fingers down while `autoHidePending` still waited (nothing
  streaming yet) left that hide armed, and the menu went away by itself the moment the picture came. The three ways to close: two fingers up,
  ⌃⌥⌘S, and the bar's new close button (`BarCloseMenu`, in the Keyboard button's place landscape, before Desktop upright; dimmed while a hide
  could not start).
- **Kept, and why.** `putAwayAgain` (`shownByItself`): a menu that came in only because something needed it (the Mac's cover, nothing streaming,
  the window not filling the screen) goes back when that need is gone. Nobody turned the switch on, so it returns to the off it was at; a person's
  showing, or anything they open over it, makes it theirs (`shownByItself` false) and it stays.
- **The keyboard.** Off the iPad's landscape bar (the upright bar never had it; the key row keeps its cap). More (`IPadWorkspaceMenu`) gains
  ‘키보드 표시 / 키보드 숨기기’ at its top, both bars. A hardware keyboard still types to the Mac at once (HardwareKeyboardPolicy, unchanged).
  The plan to raise the software keyboard by itself on the Mac's text focus (host contract, build 112 C) stands.
- **The iPhone.** Unchanged: its bar keeps the Keyboard button, no close button (`barCloseMenu` nil off an iPad's main scene).
- **Words.** `FullScreenPolicy.Copy.closeLine`, `closeButton`, `closeButtonLabel`; the tour's iPad close row. AwayCopy's iPad line says how to
  open, not close: unchanged. Release notes 114.
- **Checks.** `full-screen` (the switch, mutants T1–T2 replacing build 111's T1–T5), `tour-ipad`, `ipad-test-destinations` (the bars' close
  button, the keyboard in More, the upright bar's widths with four buttons).

## Build 114: the locked pointer's acceleration and Pointer Speed

- **Why.** The user: the cursor moved by a Bluetooth trackpad or mouse is too slow. While locked (build 112) `PointerLockPolicy.step` took
  GCMouse's raw deltas 1:1 (a point of travel a point of the drawn picture): no iPadOS acceleration, and the Mac's tracking speed never applies
  (the Mac takes absolute positions; this Mac has `com.apple.trackpad.scaling` 2, `com.apple.mouse.scaling` 2.5).
- **The curve.** `PointerLockPolicy.Acceleration.gain(velocity:speed:)`: 0.8× up to 100 pt/s, rising linearly to 4× at 1500 pt/s, flat beyond,
  times the slider's factor (2^((speed − 0.5)·2): 0.5×…2×). The speed of a move is its length over the gap since the last (`velocity`; a first
  move or one after a 0.1 s pause counts slow; a gap under 1 ms is floored). The shape follows libinput's linear profile and macOS's (slow
  moves below 1×, fast ones many times further; IOHIDFamily's segmented curves, open source, are not a published formula). The numbers are a
  tuned guess against the reference "a MacBook trackpad at tracking speed 2": not measured; the slider is there for that.
- **The edge.** The accelerated steps still go through `PadCursor.move`, which clamps to 0…1: a flick past an edge lands on it (the filling
  picture's follow pans there, `setPointer`), and the first move back comes off it at once.
- **Settings.** This iPad › 포인터 속도, one slider for the trackpad and the mouse (GCMouse does not tell them apart reliably, and one control is
  simpler), stored under `Sill.pointerSpeed`, read at each move.
- **Checks.** `pointer-lock` (the curve's points, monotone gain and travel, the slider, a move's speed, the clamp under acceleration, 20,000
  random accelerated moves in the frame) and its new mutants A1–A13, W1.
- **Not proven, for the real iPad.** The feel against a MacBook's trackpad at tracking speed 2; GCMouse's delta units on a Magic Trackpad vs a
  mouse (if a mouse feels much faster, a second slider is the next step).

## The iPad's side of the Mac's window frames, Globe key, text focus, zoom state and screenshot (H6, H7; not built into a release)

The host sends what `MacParity` names (`WindowList.macParity`); a host that names nothing (Host 256) gets what the iPad always sent, so this build can
ship before the host is installed. Protocol: `Sources/StreamProtocol/MacParity.swift` and the additions to `Input.swift`, `Switcher.swift`,
`StreamMessage.swift` (the host's worktree has the same files).

- **Title bar, then drag (row 38).** With `windowFrames`, a one-finger pan that lands on a window's title bar of the display shown (`TitleBarDrag`,
  `WindowFrame.titleBar`: the finger's frame fractions times the display's points) presses the left button where it landed and follows the finger;
  the button comes up where the finger lifts (`InputOverlayView.beganTitleDrag`). A tap is a tap; the traffic lights are not a title bar.
- **Control Center (row 30).** With `globeKey`, a downward swipe from the top band's right quarter sends `.globe(hidUsage: 0x06)` (🌐C).
  `MacEdgeSwipe.judge(…, controlCenter:)`; the rest of the top edge is the menu bar as before. `StreamClient.sendInput` drops `.globe` for a host
  that did not name `globeKey`.
- **Text focus (row 18).** Kind 51 `MacState.textFocus` → `TextFocusKeyboard` (edges only, nothing with a hardware keyboard, never fights a keyboard
  the person put away, hides only what it showed) → `InputOverlayProxy.setKeyboard`.
- **Zoom (H6d).** `MacState.zoomOn` sets `MacMagnifier` (`mac(zoomOn:)`); once reported the button only sends ⌥⌘8. `zoomHotkeys == false` is one
  small notice when 돋보기 is pressed; no popup, no guide (`auto-guide` unchanged).
- **Screenshot (H7).** `CornerSwipe.screenshot` → kind 52 for the display shown; kind 53 settles the matching request (`ScreenshotPending`, 20 s),
  the PNG goes to the share sheet (`ScreenshotShare`). Without `screenshot`: ⌘⇧3 and the old notice.
- **Checks.** New `mac-parity-client` (wire round trips, title bar hit test, text-focus edges, pending requests) with mutants; `touch-judge` gained the
  Control Center rows, the magnifier's reported state and the new notice (and its mutants); `key-strokes` main.swift got the missing
  `.magnify, .rotate, .globe` cases (it did not compile before this work: `.magnify`/`.rotate` were already missing).
- **Not proven, for the real iPad and the host.** A drag from a title bar on glass; 🌐C opening Control Center on the Mac; the keyboard coming
  up with the Mac's focus; the share sheet with a real 4K PNG (payload cap 48 MiB); a window frame up to about 2 s stale; 🌐Q (Quick Note) not wired.


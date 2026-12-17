**The Mac host gives the iPad what it needs to feel like the Mac itself: the Dock kept shown, window frames, the Globe key, text focus, Zoom state and one display's screenshot (H1, H6, H7; 2026-12-18, branch `codex/ccr-sill-host-adaptive-20261217` from f1b11813).**

Host half of `docs/ccr-ipad-mac-parity-plan.md` H1, H6 and H7. Built and checked only: nothing is installed, no Dock default is written, no stream ran.
The iPad half is PR #150 (`codex/ccr-ipad-mac-parity-20261217`); both carry the same `Sources/StreamProtocol` files byte for byte.

- **Advertised, one name each.** `WindowList.macParity` lists what this host does (`MacParity.all`: `windowFrames`, `globeKey`, `textFocus`, `zoomState`,
  `screenshot`; `textFocus` only while Accessibility is trusted). A device uses a part only when it is named, so Host 256 (which names none) and an
  iPad from before this are untouched either way. The new wire is optional fields (`WindowInfo.frame`, `WindowList.macParity`), one input case
  (`InputEvent.globe`, sent only to a host that names `globeKey`: an older host cannot decode it) and kinds 51 to 53.
- **H1 Dock.** `DockKeeper` turns `com.apple.dock autohide` off at the first device and puts it back at the last. The user's value goes to a
  record (`CCRHostDockAutohideOriginal.v1` in Sill's defaults) before the Dock is changed and the record is removed only after the Dock reads back as
  restored, so a crash or a restart with a device connected is put right at the next launch (`StreamCoordinator.init` calls `apply(clients: 0)`),
  and so is a quit (`shutdownForExit`, `releaseKeysForExit`). A Dock already shown is never touched or recorded. Only the branded
  production app turns it on (`AppModel.production`, as the audio privacy); the CLI and a synthetic host never touch the Dock. Written with
  CFPreferences and the `com.apple.dock.prefchanged` notification: no `killall Dock`. **Untested on a Mac:** whether the Dock reloads on that
  notification alone. If it does not, the preference still flips and restores, and the Dock follows at its next restart.
- **H6a frames.** `WindowInfo.frame` (`WindowFrame`): x, y, width, height from the top left of the display holding the window's centre, that display's
  id, and `z` (0 is the front window, from `CGWindowListCopyWindowInfo`). A window that moves changes the list at most once a poll (2 s), so a frame
  can be that old; its thumbnail does not refresh for a move (`WindowInfo.withoutFrame`).
- **H6b Globe.** `InputEvent.globe(hidUsage:)`: the Function key goes down (a flags-changed event, keycode 63), the key of `hidUsage` goes down and up
  with the fn flag, the Function key goes up with the flags the table held before (`KeyStrokes.globe`, `InputInjector.globe`), so nothing of fn is left
  set. 0 is the Globe alone. **Untested on a Mac:** that macOS takes a posted fn flag as the Globe's own shortcut (🌐C, 🌐Q); the reference marked it
  unconfirmed and it stays so until it is tried.
- **H6c text focus and H6d Zoom.** While a device is connected and the Mac is not locked, `MacProbes` samples four times a second off the main actor:
  the system-wide focused element's role (never a value or a title), and, every second, `closeViewZoomedIn` and `closeViewHotkeysEnabled` in
  `com.apple.universalaccess` (read only, nothing is written). `MacStateTracker` tells kind 51 to every device when something changed: text focus
  after two samples in a row (the first reading at once), Zoom as read, everything again to a device that joins. **Untested on a Mac:** that
  `closeViewZoomedIn` follows ⌥⌘8 as it happens.
- **H7 screenshot.** Kind 52 names a display; the host takes it at its own pixels with one `SCScreenshotManager` capture (no stream, no encoder, no
  cursor), saves it as the Mac's own are (`com.apple.screencapture location`, else the Desktop, "Screenshot 2026-12-18 at 4.06.40 PM.png"), and
  answers kind 53: a JSON header, then the PNG. One at a time and one in two seconds per device; refused with Korean words while the Mac is locked.
  A picture over 48 MiB (`ScreenshotWire.maxPayload`) is saved on the Mac and refused to the iPad. **Untested on a Mac:** the Desktop folder's
  one-time permission prompt (a failed save still sends the picture, `savedOnMac` false), and a 4K PNG over Wi-Fi sharing the stream's connection.
- **Locked Mac.** Kinds 51 and 53 are withheld by `LockPolicy.withheld`, no sampling runs, and a request is answered "locked".
- **Checks.** `dock-keeper` (idempotence, crash and restart, failing writes), `mac-parity-host` (frames, the title bar's hit test, text focus, names,
  kind 53, an older host's list), and the Globe's strokes in `key-strokes`. `key-strokes` could not compile before this (its model's switches lacked the
  pinch and turn events): fixed with the same lines as the iPad branch, so the two merge.

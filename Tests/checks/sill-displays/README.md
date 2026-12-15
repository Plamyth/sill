# `sill-displays`

**Checks:** that every display Sill makes goes through one manager, `SillDisplays` (docs/virtual-desktop-plan.md §9 as revised 2026-11-18, phase 2b's second and third commits): the roles' identities (`SillDisplayRole`: the stage's "Sill", vendor 0x5111, product 0x0001, serial 1, since milestone 3, and the Desktop's "Sill Desktop", product 0x0002, serial 2, since #200; macOS remembers a display by them, so they never change), what the Desktop's stops make of each (`DesktopDisplays.role`: the stage's display is the stage's, the Desktop's is Sill's Desktop display even at an ID the stage once had), and that the guard for #380's marker names each role so the next launch reads it; and the wiring, read as text: a display is made (`VirtualDisplay(name:`) only in `SillDisplays.make` and the self test, with its role's identity, the guard's marker taken back when a make throws and once the display is up, the stage's display given to the catalog there alone, removed at once (destroyed), an old display's termination ignored; the stage writes its marker before its old display goes (#380), and makes, waits for, lists, removes and hears its display lost through `SillDisplays`, with its lines as before; the coordinator makes the Desktop's display (a Mac with no working screen's, PR #200, and from phase 2b's eighth commit the Virtual Desktop, the same role's) through it too, with the modes and the backing it is asked for (the Virtual Desktop's: `VirtualDesktopSize.backing`, for its follow in place), the Virtual Desktop sized to the device's space, the viewport's panel (rule A, 2026-11-24: every size the coordinator asks of a device, never its room, which tells a turn from a tap by the device's viewport before and this one), its device's space followed only while it shows, its marker written just before, waited for there, listed there (the Virtual Desktop), removed there (a said one with it; the Virtual Desktop's windows moved off it first), its size changed in place only by the coordinator's follow (`applyModes` and `switchToListed`, each called once there and nowhere else in the host), hears it lost (either role), keeps no display of its own, and a test host's is only said to be made (`say`: SILL_TEST_HEADLESS's and SILL_TEST_VIRTUAL_DESKTOP's, each in its hook's branch), which counts as one that came up for a test host's guard; Quit sends the stage's window home and removes its display, moves the Virtual Desktop's windows to the main display without waiting for a full-screen one, then removes every display Sill made (`removeAll`); macOS's reconfiguration callback is registered in `SillDisplays` alone, once, a change's beginning left out, and the coordinator hears the changes through it, handing each to the darkening first (PR #400, rule 13 of docs/privacy-mode-plan.md, part 2: the black follows the screens before any look or wait of the coordinator's), which hands it to Sill.app's display watch (`PrivacyScreen.displaysReconfigured`, `DisplayChanges`: no callback of its own)

**Compiles:** `Sources/SillHost/SillDisplayRole.swift` (`import StreamProtocol` stripped) with `Sources/StreamProtocol/DesktopDisplays.swift` and `Sources/SillHost/DisplayMakeGuard.swift` (`build.sh`); it reads `Sources/SillHost/*.swift` as text (`SillDisplays.swift`, `VirtualStage.swift`, `StreamCoordinator.swift`, `PrivacyScreen.swift`). Nothing here makes a display or looks up a private class

## CCR 0.7 merge candidate

The upstream one-manager assertions are intentionally retained. In this candidate
the baseline currently passes 63 of 65 checks. The two remaining assertions
describe real differences, not compiler failures:

- The existing iPad extended desktop also creates a virtual display. Its serial
  differs from the upstream Desktop's, but the shared role helper groups them by
  vendor and product. The catalog filters its entries by current owned display
  ID; this does not establish coexistence across all display-selection paths.
- The WindowCatalog watcher also registers with CoreGraphics. It invalidates the
  inventory at the beginning of a change, whereas the SillDisplays watcher waits
  for subsequent notifications to update privacy and virtual desktop state.
  Removing either watcher without preserving both responsibilities is not a fix.

Release verification still needs both virtual displays to coexist and a source
change during monitor reconfiguration, without stale picks, a duplicate entry, or
a regression in privacy display handling. These are not covered by this static
wiring check.

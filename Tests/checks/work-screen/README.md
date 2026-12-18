# `work-screen`

**Checks:** the iPad's own-size virtual display becoming the Mac's work screen: the built-in panel (and what mirrored it) mirrors it, it takes the panel's place as the origin, the user's other monitors keep their places around it (right and below ones move by the difference in size, so they still touch and never overlap, whatever the old main display was), and no plan when there is no panel to mirror or the result would overlap; the arrangement recorded before any display moves and cleared only after it is put back, a crash or restart restored from the record, a record nothing changed for dropped, a failing record, arrangement or restore converging on the next call, a monitor unplugged meanwhile, and every repeated call changing nothing

**Compiles:** `Sources/SillHost/WorkScreen.swift` (`-package-name sill`); the CoreGraphics half (`WorkScreenLive.swift`) needs real displays and is not run here

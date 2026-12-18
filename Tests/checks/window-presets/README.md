# `window-presets`

**Checks:** the window presets a device asks its Mac for (kind 54): each of the five presets' cells laid on a display's visible frame in whole points (exact numbers for a round area, and for odd ones that the cells touch, never overlap, stay inside and together cover the area), fewer windows than cells filling the first cells, the windows a preset takes (the display's own, front to back, an older host's window with no frame left out, a window the host cannot move skipped and the next one taking its cell, never more than the cells), and the message: its number free of every other kind, its payload limits, an unknown action ignored, `undo` that is no preset, and the name `windowPresets` in a host's list (an older host names none)

**Compiles:** `Sources/StreamProtocol/*.swift` (`-package-name sill`); the Accessibility half (`Sources/SillHost/WindowArranger.swift`) needs real windows and is not run here

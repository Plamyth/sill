# `dock-keeper`

**Checks:** the Mac's Dock staying shown while a device is connected (H1): autohide turned off at the first device and put back at the last, the original recorded before the change and cleared only after the restore, a Dock already shown left alone, a crash or restart restored from the record, a failing write or record converging on the next call, and every repeated call changing nothing

**Compiles:** `Sources/SillHost/DockKeeper.swift` (`-package-name sill`)

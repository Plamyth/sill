# `dock-keeper`

**Checks:** the Mac's Dock staying shown while a device is connected (H1): autohide turned off at the first device and put back at the last, the original recorded before the change and cleared only after the restore, a Dock already shown left alone, a crash or restart restored from the record, a failing write or record converging on the next call, and every repeated call changing nothing; and the Dock's display (`needsMove`): restarted, as `killall Dock` does, only when it is read on a display that is not the main one (the field's GX320 and SAMSUNG left of the work screen, and the iPad's screen after the arrangement is put back), never when it cannot be read or a frame is not a frame, and at most once per `restartGap` (a minute of calls every second restarts seven times)

**Compiles:** `Sources/SillHost/DockKeeper.swift` (`-package-name sill`)

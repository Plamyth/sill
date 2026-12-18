# `work-screen-grace`

**Checks:** the standing work screen (WorkScreenGrace, used by ExtendedDesktop): with no device a display just made becomes the work screen, a device that did not ask gets an extra screen as before; the last iPad leaving a ready work screen keeps it with no timer, while an extra display or one still being made goes at once; an iPad asking the same size and the work screen takes it with no display change, another size, a turned iPad or one that does not want the work screen gets the displays back and a new display; a standing one the system took away is made again a few times in a row, one a device is on fails as before; the size kept across launches reads back and refuses sizes no iPad asks; and a model of the display's life counting display changes (the first iPad after launch: none; a reconnect much later: none; after an extra display the work screen stands again)

**Compiles:** `Sources/SillHost/WorkScreenGrace.swift` (`-package-name sill`)

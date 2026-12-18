# `work-screen-grace`

**Checks:** the work screen's grace (WorkScreenGrace, used by ExtendedDesktop): when the last iPad leaves a ready work screen the display and the arrangement are kept, while an extra display or one still being made goes at once as before; an iPad that comes back asking the same size and the work screen takes it with no display change, another size, a turned iPad or one that does not want the work screen gets the displays back and a new display; the grace's end puts the displays back only when nothing took the display back and it is still the display the grace began with; and a model of the display's life counting display changes (a reconnect within the grace: none; no reconnect: made, arranged, restored; an old grace's timer never ends a newer display)

**Compiles:** `Sources/SillHost/WorkScreenGrace.swift` (`-package-name sill`)

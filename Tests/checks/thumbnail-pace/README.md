# `thumbnail-pace`

**Checks:** which windows one catalog pass screenshots for thumbnails (2026-12-18, Host 481 with an iPad on the work screen: about 30 SCScreenshotManager captures in a second made tccd refuse Sill, "Nil requirement data", and macOS show its "CCR Sill.app would like to record this computer's screen and audio" alert): never more than `perPass`; the streamed window first, then windows never shot, then changed ones, then the longest unshot; a static window not again before `staticInterval`; the catalog's order among equals; then 20,000 random passes against the rule's properties

**Compiles:** `Sources/SillHost/ThumbnailPace.swift`

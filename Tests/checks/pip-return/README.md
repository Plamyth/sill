# `pip-return`

**Checks:** `ReturnLivenessPolicy` (docs/picture-in-picture-plan.md, "the return"): how much silence a connection may show right after Sill comes back. A stay iOS suspended Sill for (no Picture in Picture) lasting at least the Mac's own drop time (4 s) allows 2 s of silence, so the session is called lost and the reconnect dials about 2 s after the return instead of 6 s; a shorter stay, or one Picture in Picture covered, keeps the whole window. By cases (the edge at exactly 4 s, a slow link's long window, a window shorter than the grace) and over 20,000 random returns against R1–R6.

**Compiles:** `iOSClient/PictureInPicturePolicy.swift` (`swiftc`)

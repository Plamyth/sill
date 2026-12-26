# `mac-parity-client`

**Checks:** what the iPad does with the Mac's parity parts (`MacParity`, `docs/ccr-ipad-mac-parity-plan.md` H6 and H7): the wire's window frames and kinds 51 to 53 (round trips, a host that names no parts), the title bar hit test (`TitleBarDrag`: the 28 pt bar, the traffic lights, the front window, a host without frames), the keyboard following the Mac's text focus (`TextFocusKeyboard`: edges only, never with a hardware keyboard, hides only what it showed), and the screenshot requests and answers (`ScreenshotPending`: a stranger's, a repeat and a late answer settle nothing; 20 s)

**Compiles:** `Sources/StreamProtocol/*.swift`, `iOSClient/MacParityClient.swift`

**Mutants:** `run.sh --mutants`, one-line changes of `MacParityClient.swift` and `MacParity.swift`, each of which must fail the check

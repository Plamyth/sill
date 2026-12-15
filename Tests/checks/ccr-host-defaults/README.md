# CCR Host opt-in defaults
Run against the macOS Host Release products directory containing SillHostCore, StreamProtocol, SillAudio and AudioSilence objects:
```sh
python3 Tests/checks/ccr-host-defaults/run.py /absolute/path/to/out/Products/Release
```
Compiles the shipping HostSettings against the built Host core. Uses a new synthetic preferences domain per case and removes it afterwards. Does not launch Sill, connect devices or change the app’s settings. Checks a CCR installation with no saved preferences, saved choices, and the unchanged upstream defaults. The upstream defaults are unchanged; the CCR profile deliberately starts these features disabled unless there is a saved choice.

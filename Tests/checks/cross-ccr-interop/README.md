# CCR Host–iPad compatibility check

Run from the Host checkout with Xcode selected:

```sh
python3 Tests/checks/cross-ccr-interop/run.py /absolute/path/to/current/iPad/sill
```

Builds each checkout's actual `StreamProtocol` separately. Each side decodes the other side's synthetic Pencil, Hello and file-transfer messages, and checks the shared kind IDs. It also runs the current iPad's Korean home-model fixtures with the Host's real door policies and the current iPad's discovery logic. Discovery policy also uses the iPad's Korean Home and sleep/reconnect fixtures. It also checks 14 Korean iPad file control and consent states, without treating the upstream English-copy fixture as the localized UI contract. The settings check runs 5,000 model sessions mixing the real Host wire types and the real iPad ledger.

This is not a device pairing, actual screen or audio capture, or a network file-transfer test. Client-only kinds for optional capabilities not offered by this Host are outside the check. No app, credentials, or real files are used.

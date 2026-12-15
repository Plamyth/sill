# Extended desktop verification in the merge candidate

Run on the Mac with an Xcode macOS SDK, using a new output directory outside the checkout:

```sh
scratch="$(mktemp -d)"
python3 -B Tests/checks/extended-desktop/run.py --local-sdk --output-dir "$scratch/check"
```

The local runner compiles the current extended-desktop logic, display inventory,
and extracted host selection/listing methods with simulated displays and
connections. It writes `checks.log` and a JSON receipt into the output directory.
A passing run requires both the executable and the source-unchanged check to pass.
It does not launch CCR Sill or create, capture, or remove a real display.

The 2026-12-15 merge candidate passed 297 assertions, including distinct display
geometry, preservation of the physical panel during virtual display replacement,
rejection of old selections during reconfiguration, and invalidation when the
same monitor is relisted with rotated bounds.

## Remaining device verification

On a separate test host with no active user session, exercise the CCR iPad
extended desktop and the upstream Sill Desktop together. Select each intended
source, refresh the catalog, disconnect/reconnect the test client, then end only
one display session. Verify that the surviving display and its stream remain,
the retired entry is absent, and the pointer matches the refreshed geometry.
Test a topology change while a selection is in flight and verify the new
catalog, video, and input all agree. This is not covered by passing the mock
runner. The two manager/watcher differences in the separate `sill-displays`
check remain open. The KZN Android panel is not an iPad substitute: its
rendered frame bounds and local UI scale require direct observation on KZN.

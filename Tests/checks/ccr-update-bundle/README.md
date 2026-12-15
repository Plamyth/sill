# Updater channel eligibility
Run from the Mac Host checkout:
```sh
xcrun swiftc Sources/SillMenuBar/UpdateBundleEligibility.swift Tests/checks/ccr-update-bundle/main.swift -o /tmp/ccr-update-bundle-check
/tmp/ccr-update-bundle-check
```
The upstream bundle may evaluate the upstream updater, while CCR and bundles with a missing or different identifier cannot. This is a pure preflight check: no update fetch, keychain read, package installation, or process launch of Sill. The updater's separate release signature and team checks remain in force.

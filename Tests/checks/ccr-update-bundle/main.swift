import Foundation
import Darwin

let release = "me.saffer.sill.mac"
let ccr = "com.ambrion.sillcanvas.mac"
let app = URL(fileURLWithPath: "/fixture/Sill.app")
let renamed = URL(fileURLWithPath: "/fixture/New Name.app")
let bare = URL(fileURLWithPath: "/fixture/Sill")
let cases: [(String, Bool, URL, String?, Bool, Bool)] = [
    ("release app", true, app, release, true, true),
    ("release renamed app", true, renamed, release, true, true),
    ("CCR with upstream-looking filename", true, app, ccr, true, false),
    ("CCR app", true, renamed, ccr, true, false),
    ("unknown identifier", true, app, nil, true, false),
    ("missing version", true, app, release, false, false),
    ("unbundled code", false, app, release, true, false),
    ("bare executable", true, bare, release, true, false),
]
for (name, bundled, path, identifier, hasVersion, expected) in cases {
    guard UpdateBundleEligibility.permits(bundled: bundled, bundle: path, identifier: identifier,
        releaseIdentifier: release, hasVersion: hasVersion) == expected else {
        print("FAIL \(name)"); exit(1)
    }
}
print("PASS \(cases.count) updater bundle-eligibility cases; no Keychain, updater, application, or network")

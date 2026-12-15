import Foundation

/// The updater's release channel is tied to one product identifier. Installation additionally
/// checks the running signer and the downloaded bundle; this gate also keeps an unrelated
/// product from reading the update channel's local state or processing its launch notes.
enum UpdateBundleEligibility {
    static func permits(bundled: Bool, bundle: URL, identifier: String?,
                        releaseIdentifier: String, hasVersion: Bool) -> Bool {
        bundled && bundle.pathExtension == "app" && hasVersion && identifier == releaseIdentifier
    }
}

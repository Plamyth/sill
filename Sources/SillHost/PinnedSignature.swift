import Foundation
import Security

/// CCR Sill's pinned signature, as the audio relay checks the app it runs in (LocalAudioRelayLaunch).
enum PinnedSignature {
    static let designatedRequirement = "identifier \"com.ambrion.sillcanvas.mac\" and anchor apple generic and certificate leaf[subject.CN] = \"Apple Development: TAEWAN KANG (X6V8DN2VJ3)\" and certificate 1[field.1.2.840.113635.100.6.2.1]"

    /// The unique hash of `code` when its designated requirement is `pinned` and its identifier and team
    /// are CCR Sill's; nil when any of them differs or cannot be read.
    static func uniqueHash(of code: SecStaticCode, pinned: SecRequirement) -> Data? {
        var designated: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(code, [], &designated) == errSecSuccess, let designated else { return nil }
        var actual: CFData?, expected: CFData?
        guard SecRequirementCopyData(designated, [], &actual) == errSecSuccess,
              SecRequirementCopyData(pinned, [], &expected) == errSecSuccess else { return nil }
        var dictionary: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &dictionary) == errSecSuccess,
              let info = dictionary as? [String: Any], actual == expected,
              info[kSecCodeInfoIdentifier as String] as? String == "com.ambrion.sillcanvas.mac",
              info[kSecCodeInfoTeamIdentifier as String] as? String == "ZPTXHJ866D" else { return nil }
        return info[kSecCodeInfoUnique as String] as? Data
    }
}

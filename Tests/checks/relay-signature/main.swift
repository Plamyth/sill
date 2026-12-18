import Foundation
import Security

// Arguments: pairs of `accept|refuse APP`. Each APP's static code goes through the relay's own check
// (PinnedSignature.uniqueHash with the pinned requirement, as LocalAudioRelayLaunch compiles it).
var requirement: SecRequirement?
guard SecRequirementCreateWithString(PinnedSignature.designatedRequirement as CFString, [], &requirement) == errSecSuccess,
      let requirement else { print("FAIL: the pinned requirement does not compile"); exit(1) }
let arguments = Array(CommandLine.arguments.dropFirst())
guard !arguments.isEmpty, arguments.count % 2 == 0 else { print("usage: check (accept|refuse) APP ..."); exit(2) }
var failures = 0
for index in stride(from: 0, to: arguments.count, by: 2) {
    let expectation = arguments[index], path = arguments[index + 1]
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else {
        print("FAIL: \(path) has no readable code"); failures += 1; continue
    }
    // The relay first checks the pinned requirement itself; a refused case must still be refused by uniqueHash.
    let valid = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess
    let accepted = PinnedSignature.uniqueHash(of: code, pinned: requirement) != nil
    var designated: SecRequirement?, text: CFString?
    if SecCodeCopyDesignatedRequirement(code, [], &designated) == errSecSuccess, let designated {
        SecRequirementCopyString(designated, [], &text)
    }
    let ok = expectation == "accept" ? valid && accepted : !accepted
    if !ok { failures += 1 }
    print("\(ok ? "ok" : "FAIL"): \(expectation) \(path): satisfies pinned \(valid), relay accepts \(accepted); designated \(text.map { $0 as String } ?? "unreadable")")
}
print(failures == 0 ? "relay-signature: \(arguments.count / 2) of \(arguments.count / 2) cases pass" : "relay-signature: \(failures) of \(arguments.count / 2) cases FAIL")
exit(failures == 0 ? 0 : 1)

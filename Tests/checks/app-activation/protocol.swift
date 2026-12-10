import Foundation
import StreamProtocol

let request = ActivateApplication(requestID: UUID(), bundleID: "com.example.app", generation: UUID().uuidString, videoEpoch: UUID())
precondition(Wire.decode(ActivateApplication.self, from: Wire.encode(request)) == request)
precondition(StreamMessageKind.activateApplication.rawValue == 227)
precondition(StreamMessageKind.applicationActivationResult.rawValue == 228)
precondition(StreamMessage.clientPayloadLimit(for: .activateApplication) == 4096)
precondition(StreamMessage.hostPayloadLimit(for: .applicationActivationResult) == 4096)
print("PASS activation protocol")
precondition(StreamMessage.clientPayloadLimit(for: .applicationActivationResult) == -1)
precondition(StreamMessage.hostPayloadLimit(for: .activateApplication) == -1)
let catalog = WindowList(macName: "old", windows: [], active: .none)
precondition(Wire.decode(WindowList.self, from: Wire.encode(catalog))?.appActivation == nil)
var advertised = catalog; advertised.appActivation = 1
precondition(Wire.decode(WindowList.self, from: Wire.encode(advertised))?.appActivation == 1)
for status in [ApplicationActivationResult.Status.activated, .refused, .failed] {
    let result = ApplicationActivationResult(requestID: request.requestID, status: status)
    precondition(Wire.decode(ApplicationActivationResult.self, from: Wire.encode(result)) == result)
    precondition(String(data: Wire.encode(result), encoding: .utf8)!.contains(status.rawValue))
}
let idle = ActivateApplication(requestID: UUID(), bundleID: "com.example.app", generation: "idle", videoEpoch: nil, windowID: 12)
precondition(Wire.decode(ActivateApplication.self, from: Wire.encode(idle)) == idle)
for key in ["requestID", "videoEpoch"] {
    var json = try! JSONSerialization.jsonObject(with: Wire.encode(request)) as! [String: Any]
    json[key] = "invalid UUID"
    precondition(Wire.decode(ActivateApplication.self, from: try! JSONSerialization.data(withJSONObject: json)) == nil)
}
precondition(Wire.decode(ActivateApplication.self, from: Data("{".utf8)) == nil)
print("PASS old capability nil, additive advertisement, optional idle epoch/window, status raw values and UUID/JSON boundaries")

for value in [-1, 4_294_967_296] as [Int64] {
    var json = try! JSONSerialization.jsonObject(with: Wire.encode(request)) as! [String: Any]
    json["windowID"] = value
    precondition(Wire.decode(ActivateApplication.self, from: try! JSONSerialization.data(withJSONObject: json)) == nil)
}

var scoped = request
scoped.displayID = 7; scoped.displayInventoryID = UUID()
precondition(Wire.decode(ActivateApplication.self, from: Wire.encode(scoped)) == scoped)
for key in ["displayID", "displayInventoryID"] {
    var json = try! JSONSerialization.jsonObject(with: Wire.encode(scoped)) as! [String: Any]
    json.removeValue(forKey: key)
    precondition(Wire.decode(ActivateApplication.self, from: try! JSONSerialization.data(withJSONObject: json)) == nil)
}
advertised.displayScopedAppActivation = 1
precondition(Wire.decode(WindowList.self, from: Wire.encode(catalog))?.displayScopedAppActivation == nil)
precondition(Wire.decode(WindowList.self, from: Wire.encode(advertised))?.displayScopedAppActivation == 1)
print("PASS paired display fields and separate optional scoped capability")

for dropID in [false, true] {
    var partial = scoped
    if dropID { partial.displayID = nil } else { partial.displayInventoryID = nil }
    do {
        _ = try JSONEncoder().encode(partial)
        preconditionFailure("partial display scope must fail encoding")
    } catch is EncodingError {} catch { preconditionFailure("unexpected encode failure") }
}
let oldKeys = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(idle)) as! [String: Any]
precondition(oldKeys["displayID"] == nil && oldKeys["displayInventoryID"] == nil)
print("PASS encode refuses partial pair; old nil/nil wire omits scoped keys")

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

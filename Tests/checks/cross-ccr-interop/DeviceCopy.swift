import Foundation

typealias Copy = DeviceFilesCopy
precondition(Copy.rows(.hidden) == .init(shown: false, enabled: false))
precondition(Copy.rows(.yes) == .init(shown: true, enabled: true))
for state in [FilePolicy.Offering.older, .off, .notPaired, .busy] {
    precondition(Copy.rows(state) == .init(shown: true, enabled: false))
}
precondition(Copy.footnote(.notPaired, mac: "테스트 Mac", device: "iPad")?.contains("페어링") == true)
precondition(Copy.footnote(.off, mac: "테스트 Mac", device: "iPad")?.contains("기기와 파일 공유") == true)
precondition(Copy.footnote(.older, mac: "테스트 Mac", device: "iPad")?.contains("업데이트") == true)
precondition(Copy.sendFiles(mac: "테스트 Mac") == "테스트 Mac에 파일 보내기…")
precondition(Copy.percent(0.999) == "99%")
precondition(Copy.askBeforeTitle == "파일을 받기 전에 묻기")

let asking = IncomingFiles(serial: 1, phase: .asking, names: ["검사.txt"],
                           total: 3, written: 0, since: 0, asked: true)
let prompt = Copy.incomingTitle(asking, mac: "테스트 Mac", device: "iPad")
precondition(prompt.contains("검사.txt") && prompt.contains("받으시겠습니까?"))
let declined = IncomingFiles(serial: 1, phase: .stopped(reason: "declined", message: nil,
                             byPeer: false, name: nil), names: ["검사.txt"],
                             total: 3, written: 0, since: 0, asked: true)
precondition(!Copy.incomingEndShown(declined))
print("PASS: 14 localized device file-control checks")

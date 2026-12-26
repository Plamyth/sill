import Foundation
import Darwin

let id = UUID().uuidString
let header = Data(id.utf8)
func packet(_ size: Int) -> Data { header + Data(count: size) }
for n in [0, 7998, 7999, 8001, 384002] { precondition(TabletUtterance(packet(n)) == nil) }
for n in [8000, 384000] { precondition(TabletUtterance(packet(n))?.samples.count == n) }
precondition(TabletUtterance(Data(count: 8036)) == nil)
precondition(TabletUtterance.command(["오리카", " 열어줘."], firstChoices: ["오르카"]) == "오르카 열어줘.")
precondition(TabletUtterance.command(["빅박스", " 열어줘"], firstChoices: ["박스"]) == "빅박스 열어줘")
precondition(TabletUtterance.command(["빅박스", " 입력해줘"], firstChoices: ["임박스"]) == "빅박스 입력해줘")
precondition(TabletUtterance.command(["인박스", " 지워줘"], firstChoices: ["임박스"]) == "인박스 지워줘")
print("TabletVoice: packet and naming checks passed")
if CommandLine.arguments.contains("--speech") {
    let audio = FileHandle.standardInput.readDataToEndOfFile()
    guard let utterance = TabletUtterance(header + audio) else { exit(1) }
    Task { @MainActor in
        if #available(macOS 26, *) {
            do {
                let text = try await utterance.transcribe()
                guard text.contains("스크롤") else { print("sample mismatch"); exit(1) }
                print("TabletVoice: Korean sample recognized")
                exit(0)
            } catch { print(error); exit(1) }
        }
        exit(1)
    }
    dispatchMain()
}

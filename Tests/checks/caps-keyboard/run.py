#!/usr/bin/env python3
"""Caps 입력 추출 회귀와 기존 TextComposition 회귀. Python 표준 라이브러리/Xcode만 필요.

사용: python3 -B Tests/checks/caps-keyboard/run.py ROOT OUTPUT
ROOT는 검사할 소스 저장소, OUTPUT은 ROOT와 이 실행기 저장소 밖의 빈 출력 폴더다.
실행기 옆 text-composition/main.swift를 재사용하며 장비/Host/앱을 실행하지 않는다.

공개 UIKit 대역 범위: UIPress/UIKey/UIPressesEvent, responder의 super press 기록,
UITextInputMode 언어/알림을 수동 주입한다. KeyboardFrameMonitor/label/pointer는 무효 대역,
peer/epoch/permit sender와 비활성/전경복귀 경계도 합성 모델이다. 실제 InputOverlay 메서드,
KeyChords/TextComposition/HIDKey/StreamProtocol은 ROOT에서 읽어 검사한다.
실제 UIKit dispatch/IME callback 순서, Caps OS 설정, Bluetooth, Mac 입력 수용은 증명하지 않는다.
생성 Swift/바이너리/캐시/로그는 OUTPUT에만 쓴다. source-receipt.json은 입력 해시이며
result.json만 컴파일/실행 결과다. 추출 iOS 분기는 CLI에서 #if true로 바꾼다.
"""
import argparse
import concurrent.futures
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

def extract(source,marker):
 a=source.index(marker);b=source.index('{',a);depth=1;i=b+1
 while depth:
  if source[i]=='{': depth+=1
  elif source[i]=='}': depth-=1
  i+=1
 return source[a:i].replace('#if os(iOS)','#if true')
prefix=r'''
import Foundation
import CoreGraphics
final class UITextInputMode: NSObject {
    static var activeInputModes = [UITextInputMode("en-US"), UITextInputMode("ko-KR")]
    let primaryLanguage: String?
    init(_ language: String?) { primaryLanguage = language }
}
final class UIPressesEvent {}
final class UIKey {
    struct Code { let rawValue: UInt16 }
    let keyCode: Code
    let modifierFlags: KeyModifiers
    init(_ usage: UInt16, _ flags: KeyModifiers) { keyCode = Code(rawValue: usage); modifierFlags = flags }
}
final class UIPress: NSObject {
    let key: UIKey?
    let timestamp: Double
    init(_ usage: UInt16, flags: KeyModifiers = [], time: Double = 1) {
        key = UIKey(usage, flags); timestamp = time
    }
}
class UIKitResponder: NSObject {
    var isFirstResponder = true
    var osDowns: [UInt16] = [], osUps: [UInt16] = [], osCancels: [UInt16] = []
    func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) { osDowns += presses.compactMap { $0.key?.keyCode.rawValue } }
    func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) { osUps += presses.compactMap { $0.key?.keyCode.rawValue } }
    func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) { osCancels += presses.compactMap { $0.key?.keyCode.rawValue } }
}
enum PointerPresence { enum Origin { case none } }
final class KeyboardFrameMonitor {
    static let shared = KeyboardFrameMonitor()
    func modeChanged(to: String?) {}
}
final class Label { var text: String?; var isHidden = true }
final class Adapter: UIKitResponder {
    private var forwarded = ForwardedKeys()
    private var hardwareInputs: [ObjectIdentifier: (send: (InputEvent) -> Void, usage: UInt16)] = [:]
    private var hardwareOwners: [UInt16: ObjectIdentifier] = [:]
    var allowsRemoteInput = true
    var inputGeneration = 0
    var peer = 1, epoch = 1, permit = 1
    var delivered: [InputEvent] = []
    var attempted: [(Int, Int, Int, InputEvent)] = []
    var textInputMode: UITextInputMode? = UITextInputMode("en-US")
    var setOwnPointer: (CGPoint?, PointerPresence.Origin) -> Void = { _,_ in }
    var send: (InputEvent) -> Void = { _ in }
    var captureInputSender: (() -> (InputEvent) -> Void)?
    var macRepeatsKeys: () -> Bool = { true }
    var latchedModifiers: KeyModifiers = []
    var onModifiersConsumed: (() -> Void)?
    private var composition = TextComposition()
    private var textSender: ((InputEvent) -> Void)?
    private var trimQueued = false
    private let compositionLabel = Label()
    var composing: Bool { composition.isComposing }
    var held: [UInt16] { forwarded.down }
    override init() {
        super.init()
        captureInputSender = { [weak self] in
            guard let self else { return { _ in } }
            let p=self.peer,e=self.epoch,k=self.permit
            return { [weak self] event in
                guard let self else { return }
                self.attempted.append((p,e,k,event))
                guard self.peer==p,self.epoch==e,self.permit==k else { return }
                self.delivered.append(event)
            }
        }
    }
    static func textinput(_ text: @autoclosure () -> String) {}
    static func hwkey(_ usage: UInt16, down: Bool, via: String, modifiers: UInt64? = nil, to: String? = nil,
                      note: @autoclosure () -> String? = nil) {}
    private func typingNote(_ typing: KeyTyping) -> String { "" }
    func place(_ text: String) { compositionLabel.text=text }
    func showComposition() {}
    private func changeUnasked(_ change: (inout TextComposition) -> [TextComposition.Output]) { typed(change(&composition)) }
    func mode(_ value: String?) { textInputMode = UITextInputMode(value); inputModeChanged() }
    func begin(_ press: UIPress) { pressesBegan([press],with:nil) }
    func end(_ press: UIPress) { pressesEnded([press],with:nil) }
    func cancel(_ press: UIPress) { pressesCancelled([press],with:nil) }
    func boundary() {
        releaseForwardedKeys()
        inputGeneration += 1
        _ = composition.forget()
        textSender = nil
        permit += 1
    }
'''
markers=['private func capturedSender()', 'private func forward(', 'override func pressesBegan(',
         'override func pressesEnded(', 'override func pressesCancelled(', 'private var keyTyping:',
         'private func releaseForwardedKeys()', 'private func releaseForKeyboardSwitch()', '@objc func inputModeChanged()',
         'func insertText(', 'func deleteBackward()', 'private func sendLatched(', 'private func typed(',
         'func forgetTyped()', 'private func consumeLatch()', 'func setMarkedText(', 'func unmarkText()']
tests=r'''
}
var count=0, failed:[String]=[]
func check(_ name:String,_ value:Bool) { count += 1; if !value {failed.append(name)} }
let caps:UInt16=0x39, letter:UInt16=0x04, arrow:UInt16=0x50, ctrl:UInt16=0xE0
let pair=["en-US","ko-KR","emoji"]
check("한영 등록의 영문도 로컬 텍스트",KeyTyping.of(inputMode:"en-US",keyboards:pair,composing:false,latched:false,macRepeats:true) == .text)
check("한국어 첫 문자부터 로컬 IME",KeyTyping.of(inputMode:"ko-KR",keyboards:pair,composing:false,latched:false,macRepeats:true) == .text)
check("한영 미등록 Latin 단독 raw 반복 보존",KeyTyping.of(inputMode:"en-US",keyboards:["en-US"],composing:false,latched:false,macRepeats:true) == .keys)
for flags:KeyModifiers in [[],.capsLock,.control,.option,.command,[.capsLock,.command],[.capsLock,.shift]] {
 var forwarded=ForwardedKeys()
 check("Caps는 modifier와 무관하게 OS 소유",forwarded.pressed(caps,modifiers:flags.rawValue,at:1,typing:.keys) == .text)
 check("Caps release도 OS 소유",forwarded.released(caps) == .text && forwarded.releaseAll().isEmpty)
}
do {
 let a=Adapter(),c=UIPress(caps,flags:.capsLock)
 a.begin(c);for _ in 0..<30 {a.begin(c)};a.end(c)
 check("Caps 장기/반복 press는 OS로 전달",a.osDowns.count==31 && a.osUps==[caps])
 check("Caps는 Mac 전환/대문자 키를 만들지 않음",a.delivered.isEmpty && a.held.isEmpty)
 a.mode("ko-KR")
 let k=UIPress(letter);a.begin(k);a.end(k)
 a.setMarkedText("ㅎ",selectedRange:NSRange(location:1,length:0))
 a.setMarkedText("한",selectedRange:NSRange(location:1,length:0))
 check("한국어 조합 중 Mac 미전송",a.delivered.isEmpty && a.composing)
 a.insertText("한")
 a.mode("en-US");a.begin(k);a.end(k);a.insertText("a")
 check("OS가 확정한 한영 Unicode를 한 번씩 전송",a.delivered == [.text("한"),.text("a")])
 check("영문/한글 일반 키 press/up은 OS로 전달",a.osDowns.filter{$0==letter}.count==2 && a.osUps.filter{$0==letter}.count==2)
 // 일반 Caps Lock 대문자도 UIKit이 전달한 문자열 그대로 보낸다.
 a.insertText("ABC")
 check("Caps flag로 재대문자/추가 Shift를 합성하지 않음",a.delivered.last == .text("ABC"))
}
do {
 let a=Adapter(),control=UIPress(ctrl,flags:.control),left=UIPress(arrow,flags:.control),c=UIPress(caps)
 a.begin(control);a.begin(left)
 let before=a.delivered.count
 a.begin(c);a.mode("ko-KR");a.mode("ko-KR");a.end(c);a.cancel(left);a.end(control)
 let tail=Array(a.delivered.dropFirst(before))
 check("Caps와 언어 notification 중복에도 일반 키 release는 한 번",tail.filter {if case .key(arrow,false,_)=$0{return true};return false}.count==1)
 check("modifier release는 실제 물리 release까지 보존",tail.last == .key(hidUsage:ctrl,down:false,modifiers:0) && a.held.isEmpty)
 check("Mac Caps down/up 없음",!a.delivered.contains {if case .key(caps,_,_)=$0{return true};return false})
}
do {
 let a=Adapter(),left=UIPress(arrow)
 a.begin(left);a.mode("en-US")
 check("같은 언어 layout 알림도 물리 release 전에 반복 종료",a.delivered.count==2 && a.held.isEmpty)
 a.mode("ko-KR");a.mode("en-US");a.end(left)
 check("OS가 Caps를 먼저 소비해도 release 중복 없음",a.delivered.count==2 && a.held.isEmpty)
}
do {
 let a=Adapter(),c=UIPress(caps)
 a.begin(c);a.cancel(c);a.boundary();a.mode("ko-KR");a.mode("en-US")
 check("Caps 취소/전경복귀는 phantom Mac 입력 없음",a.osCancels==[caps] && a.delivered.isEmpty)
 a.setMarkedText("하",selectedRange:NSRange(location:1,length:0))
 a.begin(c);a.end(c)
 check("조합 중 Caps를 삼키지 않고 OS로 전달",a.composing && a.osDowns.last==caps && a.delivered.isEmpty)
}
do {
 let a=Adapter();a.allowsRemoteInput=false
 let c=UIPress(caps),left=UIPress(arrow),k=UIPress(letter)
 a.begin(c);a.end(c);a.begin(left);a.end(left);a.begin(k);a.end(k)
 a.mode("ko-KR");a.insertText("보호")
 check("그림판/오디오 모달에서는 Mac 키·텍스트 없음",a.delivered.isEmpty)
}
do {
 let a=Adapter(),left=UIPress(arrow)
 a.begin(left);a.peer=2;a.epoch=2;a.permit=2
 a.mode("ko-KR");a.end(left)
 check("언어 변경 release는 이전 sender에만 귀속",a.delivered.count==1 && a.attempted.last?.0==1 && a.attempted.last?.1==1 && a.attempted.last?.2==1)
}
do {
 let a=Adapter(),control=UIPress(ctrl,flags:.control),left=UIPress(arrow,flags:.control)
 a.begin(control);a.begin(left);a.allowsRemoteInput=false
 a.cancel(left);a.cancel(control)
 check("모달 진입 뒤 기존 일반 키와 modifier 해제는 보존",a.delivered.count==4 && a.held.isEmpty && a.delivered.last == .key(hidUsage:ctrl,down:false,modifiers:0))
}
do {
 let a=Adapter(),left=UIPress(arrow)
 a.begin(left);a.boundary();a.mode("ko-KR");a.mode("en-US");a.end(left)
 check("비활성 전환에서 기존 키가 풀리고 늦은 up 중복 없음",a.delivered.count==2 && a.held.isEmpty)
 let renewed=UIPress(arrow,time:2);a.begin(renewed);a.end(renewed)
 check("전경복귀 후 새 permit으로만 새 down/up",a.delivered.count==4 && a.attempted.last?.2==2)
 a.insertText("a");a.mode("ko-KR");a.setMarkedText("ㅎ",selectedRange:NSRange(location:1,length:0))
 a.setMarkedText("한",selectedRange:NSRange(location:1,length:0));a.unmarkText();a.unmarkText()
 check("언어 전환과 중복 unmark에도 완성 문자는 한 번",Array(a.delivered.suffix(2)) == [.text("a"),.text("한")])
}
check("Caps 후보는 한영 등록에만 해당",TextInputRules.isKeyboardSwitch(usage:caps,modifiers:0,keyboards:pair) && !TextInputRules.isKeyboardSwitch(usage:caps,modifiers:0,keyboards:["en-US"]))
check("Caps와 Ctrl 조합을 언어전환으로 추정하지 않음",!TextInputRules.isKeyboardSwitch(usage:caps,modifiers:KeyModifiers.control.rawValue,keyboards:pair))
check("Caps flag만 켜져도 언어전환 후보 유지",TextInputRules.isKeyboardSwitch(usage:caps,modifiers:KeyModifiers.capsLock.rawValue,keyboards:pair))
check("한영의 OS 미확인 입력 모드도 raw 문자 금지",KeyTyping.of(inputMode:nil,keyboards:pair,composing:false,latched:false,macRepeats:true) == .text)
check("한국어와 Emoji만 등록해도 한국어 텍스트 유지",KeyTyping.of(inputMode:"ko-KR",keyboards:["ko-KR","emoji","dictation"],composing:false,latched:false,macRepeats:true) == .text)
let result:[String:Any]=["checks":count,"failed":failed]
print(String(data:try JSONSerialization.data(withJSONObject:result,options:[.sortedKeys]),encoding:.utf8)!)
exit(failed.isEmpty ? 0:1)
'''

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    root, output = args.root.resolve(), args.output.resolve()
    driver_root = Path(__file__).resolve().parents[3]
    if any(output == source or source in output.parents for source in (root, driver_root)):
        parser.error("OUTPUT은 소스 저장소 밖이어야 합니다")
    if output.exists() and any(output.iterdir()):
        parser.error("이전 증거를 보존하도록 빈 OUTPUT을 지정하세요")
    overlay = root / "iOSClient/InputOverlay.swift"
    portrait = root / "iOSClient/PortraitStreamScreen.swift"
    model = [root / "iOSClient" / name for name in ("KeyChords.swift", "TextComposition.swift")]
    protocol = sorted((root / "Sources/StreamProtocol").glob("*.swift"))
    text_check = Path(__file__).resolve().parent.parent / "text-composition/main.swift"
    if not protocol:
        parser.error("ROOT의 StreamProtocol 소스를 찾을 수 없습니다")
    inputs = [overlay, portrait, *model, *protocol, text_check, Path(__file__).resolve()]
    for path in inputs:
        if not path.is_file():
            parser.error("필수 소스 없음: " + str(path))
    before = {str(path): sha(path) for path in inputs}
    source = overlay.read_text()
    # 필수 메서드를 조용히 생략하지 않는다. 누락/추출 오류는 실행 전에 실패한다.
    program = prefix + "\n" + extract(portrait.read_text(), "enum HIDKey {") + "\n"
    program += "\n".join(extract(source, marker) for marker in markers) + "\n" + tests
    output.mkdir(parents=True, exist_ok=True)
    receipt = {
        "root": str(root),
        "source_sha256": {str(p.relative_to(root)): before[str(p)] for p in [overlay, portrait, *model, *protocol]},
        "check_sha256": {str(p.relative_to(driver_root)): before[str(p)] for p in [text_check, Path(__file__).resolve()]},
        "scope": "실제 소스 추출 + 공개 UIKit/sender/전경 경계 합성 대역; 실기 수용 증거 아님",
    }
    receipt_path = output / "source-receipt.json"
    receipt_path.write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + "\n")
    env = dict(os.environ, DEVELOPER_DIR=os.environ.get("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer"),
               PYTHONDONTWRITEBYTECODE="1", TMPDIR=str(output / "tmp"),
               CLANG_MODULE_CACHE_PATH=str(output / "module-cache"), SWIFT_MODULECACHE_PATH=str(output / "module-cache"))
    Path(env["TMPDIR"]).mkdir()
    (output / "module-cache").mkdir()

    def build(name, main_source):
        folder = output / name
        folder.mkdir()
        generated = []
        for path in [*protocol, *model]:
            target = folder / path.name
            target.write_text(path.read_text().replace("import StreamProtocol", ""))
            generated.append(str(target))
        main_path = folder / "main.swift"
        main_path.write_text(main_source)
        binary = folder / "check"
        command = ["xcrun", "swiftc", "-Onone", "-package-name", "sill", "-module-cache-path", str(output / "module-cache"),
                   *generated, str(main_path), "-o", str(binary)]
        compiled = subprocess.run(command, capture_output=True, text=True, env=env)
        (folder / "compile.log").write_text(compiled.stdout + compiled.stderr)
        record = {"compile_exit": compiled.returncode, "command": command}
        if compiled.returncode:
            return record
        ran = subprocess.run([str(binary)], capture_output=True, text=True, env=env)
        (folder / "run.log").write_text(ran.stdout + ran.stderr)
        record.update(run_exit=ran.returncode, summary=ran.stdout.splitlines()[-1] if ran.stdout.splitlines() else "출력 없음")
        if name == "caps":
            record["assertions"] = json.loads(ran.stdout)
        return record

    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        jobs = {"caps": pool.submit(build, "caps", program),
                "text-composition": pool.submit(build, "text-composition", text_check.read_text())}
        results = {name: job.result() for name, job in jobs.items()}
    unchanged = all(sha(path) == before[str(path)] for path in inputs)
    result = {"source_receipt_sha256": sha(receipt_path), "source_unchanged": unchanged, "checks": results}
    (output / "result.json").write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    for name, record in results.items():
        print(name + ": " + record.get("summary", "컴파일 실패; compile.log 확인"))
    passed = unchanged and all(r.get("compile_exit") == 0 and r.get("run_exit") == 0 for r in results.values())
    passed = passed and results["caps"].get("assertions") == {"checks": 41, "failed": []}
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())

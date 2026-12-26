import AppKit
import CoreGraphics
import Darwin

private struct InertTap { var valid = true; var enabled = true }
private func CFMachPortIsValid(_ tap: InertTap) -> Bool { tap.valid }
private extension CGEvent {
    static func tapIsEnabled(tap: InertTap) -> Bool { tap.enabled }
}

@MainActor
private final class HostSentryPlatform: NSObject {
    static let remoteEventTag: Int64 = 0x435352
    enum State { case idle, engaging, protected, releasing, invalid(String) }
    var state = State.idle
    var tap: InertTap?
    var changed: (() -> Void)?
    var changingLifecycle = false
    var localReturnDown: CGWindowID?
    var requestLocalReturn: (() -> Void)?
    var currentLocalAuthenticationChallenge: () -> UUID? = { nil }
    private var localAuthenticationInputPolicy = LocalAuthenticationInputPolicy()
    var usable = true
    var buttonID: CGWindowID? = 90
    private var curtains: [Int: Curtain] = [:]
    var curtainMessage: (title: String, detail: String) { ("비표시 검사", "입력 전송 없음") }
    func environmentIsUsable() -> Bool {
        if !usable { invalidate("검사 환경 무효") }
        return usable
    }
    func visibleReturnButton(at point: CGPoint) -> CGWindowID? { buttonID }
    @objc func returnRequested() { requestLocalReturn?() }
    private var inputEnvironmentVerified: Bool { get { usable } set { usable = newValue } }
    private var inputTapsAreReady: Bool { true }
    private var observedReturnButtons: [CGWindowID: CGRect] = [:]
    private func authenticationInputAllowed(_ type: CGEventType, event: CGEvent, stage: LocalAuthenticationInputPolicy.Stage) -> Bool { false }
    private func stampAuthenticationEvent(_ event: CGEvent, stage: LocalAuthenticationInputPolicy.Stage) -> Bool { false }
    private func tapStopped(annotated: Bool) { invalidate("검사 필터 중단") }
    private func observedReturnButton(at point: CGPoint) -> CGWindowID? { visibleReturnButton(at: point) }
    __PRODUCTION_PLATFORM__

    func run() async {
        let curtain = makeCurtain(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        curtains[1] = curtain
        defer { curtain.panel.close() }
        print("SDK keyEligible=\(curtain.panel.canBecomeKey) mainEligible=\(curtain.panel.canBecomeMain) mouseIgnored=\(curtain.panel.ignoresMouseEvents)")
        Checks.check(!curtain.panel.isVisible && !curtain.panel.isKeyWindow && !curtain.panel.isMainWindow &&
                     curtain.panel.canBecomeKey && !curtain.panel.canBecomeMain &&
                     !curtain.panel.styleMask.contains(.nonactivatingPanel) &&
                     curtain.panel.identifier?.rawValue == "CCR.SentryCurtain",
                     "인증에 쓸 수 있는 보호 패널은 시작 시 숨김·비포커스를 유지한다")
        let opaqueProperties = curtain.panel.isOpaque && curtain.panel.alphaValue == 1 &&
            curtain.panel.level == Self.curtainLevel && curtain.panel.sharingType == .none
        Checks.check(opaqueProperties, "비표시 커튼의 불투명도·레벨·캡처 제외 유지")
        tap = InertTap()
        state = .protected
        updateCurtainText()
        Checks.check(!curtain.panel.ignoresMouseEvents,
                     "검증된 보호와 정상 tap에서도 물리 클릭 차단 유지")
        for state in [State.idle, .engaging, .releasing, .invalid("복구 중")] {
            self.state = state
            updateCurtainText()
            Checks.check(!curtain.panel.ignoresMouseEvents, "미보호·전환·복구에서 fallback 버튼 hit-test 유지")
        }
        state = .protected
        for tap in [nil, InertTap(valid: false), InertTap(enabled: false)] {
            self.tap = tap
            updateCurtainText()
            Checks.check(!curtain.panel.ignoresMouseEvents, "tap 부재·무효·비활성에서 fallback 버튼 hit-test 유지")
        }
        self.tap = InertTap()
        updateCurtainText()
        Checks.check(!curtain.panel.ignoresMouseEvents, "정상 tap과 보호 재확인 뒤에도 물리 클릭 차단 유지")
        self.tap = InertTap(valid: false, enabled: false)
        Checks.check(!curtain.panel.ignoresMouseEvents,
                     "tap 외부 무효화 직후 MainActor 갱신 전에도 물리 클릭 차단 유지")
        self.tap = InertTap(enabled: false)
        Checks.check(!curtain.panel.ignoresMouseEvents,
                     "tap 외부 비활성 직후 callback·timer 없이 물리 클릭 차단 유지")
        self.tap = InertTap()
        invalidate("복구 중")
        Checks.check(!curtain.panel.ignoresMouseEvents, "무효화와 동시에 pass-through 해제")

        let source = CGEventSource(stateID: .hidSystemState)!
        source.userData = Self.remoteEventTag
        let injector = InputFixture()
        injector.source = source
        for kind in [CGEventType.keyDown, .leftMouseDown, .scrollWheel] {
            for state in [CGEventSourceStateID.hidSystemState, .privateState] {
                let owned = CGEventSource(stateID: state)!
                owned.userData = Self.remoteEventTag
                injector.source = owned
                let e = CGEvent(source: owned)!
                e.type = kind; e.location = CGPoint(x: 31, y: 47); e.timestamp = 123456
                e.flags = [.maskShift]
                e.setIntegerValueField(.eventSourceUserData, value: 0)
                e.setIntegerValueField(.keyboardEventKeycode, value: 12)
                e.setIntegerValueField(.mouseEventDeltaX, value: 7)
                e.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: -9)
                let text: [UniChar] = [0x41, 0xD55C, 0xD83D, 0xDE00]
                e.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text)
                let integerFields: [CGEventField] = [.keyboardEventKeycode, .mouseEventDeltaX, .scrollWheelEventDeltaAxis1]
                let payload = integerFields.map { e.getIntegerValueField($0) }
                let point = e.location, timestamp = e.timestamp, flags = e.flags
                let sourceState = e.getIntegerValueField(.eventSourceStateID)
                let before = injector.posted.count
                Checks.check(injector.send(e) && injector.posted.count == before + 1 &&
                    injector.posted.last!.getIntegerValueField(.eventSourceUserData) == Self.remoteEventTag,
                    "SDK 명시적 userdata0 원격 이벤트의 생산 post 경계 마커 갱신·무게시 전송 1개 \(kind.rawValue)/\(state.rawValue)")
                var chars = [UniChar](repeating: 0, count: 16), length = 0
                e.keyboardGetUnicodeString(maxStringLength: chars.count, actualStringLength: &length, unicodeString: &chars)
                Checks.check(e.type == kind && e.flags == flags && e.location == point &&
                    e.timestamp == timestamp && integerFields.map { e.getIntegerValueField($0) } == payload &&
                    Array(chars.prefix(length)) == text && e.getIntegerValueField(.eventSourceStateID) == sourceState &&
                    e.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()),
                    "SDK 원격 키·포인터·scroll·Unicode 합성 payload와 원래 source 보존")
            }
        }
        injector.source = source
        for pid: Int64 in [0, Int64(getpid()) + 1] {
            let e = CGEvent(source: CGEventSource(stateID: .privateState))!
            e.type = .keyDown; e.setIntegerValueField(.eventSourceUnixProcessID, value: pid)
            let before = injector.posted.count
            Checks.check(!injector.send(e) && injector.posted.count == before,
                "SDK 원격 post는 자기 소유가 아닌 private source PID를 거절 \(pid == 0 ? "0" : "foreign")")
        }
        let unknown = CGEvent(source: source)!
        unknown.type = .keyDown; unknown.setIntegerValueField(.eventSourceStateID, value: 12345678)
        let unknownBefore = injector.posted.count
        Checks.check(!injector.send(unknown) && injector.posted.count == unknownBefore,
            "SDK 미확인 source state는 마커나 실제 post 없이 거절")
        for tablet in [false,true] {
            for protected in [false,true] {
                injector.postingTablet = tablet
                injector.isolatesPhysicalInput = protected
                let key = CGEvent(source: source)!
                key.type = .keyDown
                Checks.check(injector.send(key) && injector.sessionPosts.last == (tablet && !protected),
                             "승인된 일반 태블릿만 로그인 세션 입력")
            }
        }
        injector.postingTablet = false
        injector.isolatesPhysicalInput = false
        injector.dryRun = true
        let dry = CGEvent(source: source)!
        dry.type = .keyDown; dry.setIntegerValueField(.eventSourceUserData, value: 0)
        let dryBefore = injector.posted.count
        Checks.check(!injector.send(dry) && injector.posted.count == dryBefore &&
            dry.getIntegerValueField(.eventSourceUserData) == 0, "SDK dryRun은 native stamp와 외부 post 효과 0")
        injector.dryRun = false
        for type in [CGEventType.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                     .mouseMoved, .leftMouseDragged, .scrollWheel, .keyDown, .keyUp, .flagsChanged] {
            let event = CGEvent(source: source)!
            event.type = type
            Checks.check(event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()),
                         "SDK 생성 이벤트는 post 전 자체 PID를 가짐 \(type.rawValue)")
            Checks.check(injector.send(event), "실제 post 본문은 원격 이벤트 태그를 기록함 \(type.rawValue)")
            let posted = injector.posted.last!
            Checks.check(posted.getIntegerValueField(.eventSourceUserData) == Self.remoteEventTag,
                         "post 경계의 실제 이벤트에 원격 태그 존재 \(type.rawValue)")
            state = .protected
            usable = true
            Checks.check(filter(type, event: posted)?.takeUnretainedValue() === posted,
                         "자체 PID·태그·보호·환경이 맞는 원격 이벤트 허용 \(type.rawValue)")
            posted.setIntegerValueField(.eventSourceUnixProcessID, value: Int64(getpid()) + 1)
            Checks.check(filter(type, event: posted) == nil, "태그만 위조한 타 PID 거부 \(type.rawValue)")
            posted.setIntegerValueField(.eventSourceUnixProcessID, value: Int64(getpid()))
            let untagged = CGEvent(source: CGEventSource(stateID: .privateState))!
            untagged.type = type
            Checks.check(untagged.getIntegerValueField(.eventSourceUserData) == 0 &&
                         filter(type, event: untagged) == nil, "자체 PID라도 태그 없는 입력 거부 \(type.rawValue)")
            state = .invalid("복구 중")
            Checks.check(filter(type, event: posted) == nil, "복구 중 원격 이벤트 거부 \(type.rawValue)")
            state = .protected
            usable = false
            Checks.check(filter(type, event: posted) == nil, "환경 검증 실패 시 원격 이벤트 거부 \(type.rawValue)")
        }
        usable = true
        state = .protected
        updateCurtainText()
        var requests = 0
        requestLocalReturn = { requests += 1 }
        let local = CGEvent(source: CGEventSource(stateID: .hidSystemState))!
        local.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
        local.setIntegerValueField(.eventSourceStateID, value: Int64(CGEventSourceStateID.hidSystemState.rawValue))
        Checks.check(local.getIntegerValueField(.eventSourceUserData) == 0,
                     "물리 복귀 fixture는 원격 표식이 없는 독립 HID source 사용")
        let down = filter(.leftMouseDown, event: local), up = filter(.leftMouseUp, event: local)
        await Task.yield()
        Checks.check(down == nil && up == nil && requests == 1,
                     "물리 복귀 버튼 클릭은 소비하고 복귀 요청만 전달함")
        buttonID = nil
        _ = filter(.leftMouseDown, event: local)
        _ = filter(.leftMouseUp, event: local)
        Checks.check(requests == 1, "복귀 버튼 밖의 클릭은 요청도 전달도 하지 않음")
        buttonID = 90
        _ = filter(.leftMouseDown, event: local)
        buttonID = 91
        _ = filter(.leftMouseUp, event: local)
        Checks.check(requests == 1, "서로 다른 버튼에서 down·up하면 복귀 요청 거부")
        for disabled in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            state = .protected
            updateCurtainText()
            Checks.check(filter(disabled, event: local) == nil && !isProtected && !curtain.panel.ignoresMouseEvents,
                         "tap 중단 callback은 보호 무효화와 fallback 복원을 함께 수행함")
        }
        injector.dryRun = true
        let before = injector.posted.count
        _ = injector.send(local)
        Checks.check(injector.posted.count == before, "dryRun은 post 경계에 도달하지 않음")
        Checks.check(!curtain.panel.isVisible && !curtain.panel.isKeyWindow && !curtain.panel.isMainWindow &&
                     NSApp.activationPolicy() == .prohibited && NSApp.keyWindow == nil &&
                     NSApp.windows.allSatisfy { !$0.isVisible }, "전체 검사에서 창 표시·포커스·실제 입력 전송 없음")
    }
}

private enum KeyStrokes { static let capsLock: UInt64 = 0x01_0000 }
@MainActor private final class Stats {
    static let shared = Stats()
    func bump(_ name: String) {}
}
@MainActor private final class InputFixture {
    var source: CGEventSource?
    private var lastKeyFlags: UInt64 = 0
    private static let modifierBits: UInt64 = 0x1E_0000
    struct ProtectedPointerScope {}
    var protectedPointerEgress: ((CGEvent, ProtectedPointerScope?) -> Bool)?
    var postingScope: ProtectedPointerScope?
    var sessionPosts: [Bool] = []
    var postingTablet = false
    var isolatesPhysicalInput = false
    var dryRun = false, testLog = false
    var posted: [CGEvent] = []
    func logTest(_ event: CGEvent) { preconditionFailure("검사 입력은 출력하지 않습니다.") }
    func send(_ event: CGEvent) -> Bool { post(event) }
    __PRODUCTION_POST__
}

@main private struct Checks {
    static var total = 0, failed = 0
    static func check(_ value: Bool, _ label: String) {
        total += 1
        if !value { failed += 1 }
        print("\(value ? "PASS" : "FAIL") \(label)")
    }
    @MainActor static func main() async {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        guard NSApp.activationPolicy() == .prohibited else { exit(2) }
        await HostSentryPlatform().run()
        print("SENTRY_INPUT_DELIVERY \(total - failed)/\(total)")
        exit(failed == 0 ? 0 : 1)
    }
}

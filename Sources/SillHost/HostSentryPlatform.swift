import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Darwin
import Security
import StreamProtocol

@MainActor
final class HostSentryPlatform {
    static let remoteEventTag = Int64.random(in: 1...Int64(Int32.max))

    static func stampEventSource(_ event: CGEvent, source: CGEventSource?, tag: Int64) -> Bool {
        let pid = event.getIntegerValueField(.eventSourceUnixProcessID)
        let state = event.getIntegerValueField(.eventSourceStateID)
        guard pid == Int64(getpid()) ||
                (pid == 0 && state == CGEventSourceStateID.hidSystemState.rawValue),
              let source, source.userData == tag, source.sourceStateID.rawValue == state else { return false }
        event.setSource(source)
        let updatedPID = event.getIntegerValueField(.eventSourceUnixProcessID)
        return event.getIntegerValueField(.eventSourceUserData) == tag &&
            event.getIntegerValueField(.eventSourceStateID) == state &&
            (updatedPID == pid || updatedPID == Int64(getpid()))
    }

    var changed: (() -> Void)?
    var requestLocalReturn: (() -> Void)?
    var localReturnReason: () -> String? = { nil }
    var currentLocalAuthenticationChallenge: () -> UUID? = { nil }
    private var localAuthenticationInputPolicy = LocalAuthenticationInputPolicy()
    private var authenticationEventTag = Int64.random(in: 1...Int64(Int32.max))
    private struct AuthenticationEventSources {
        let requestID: UUID
        let tag: Int64
        let stamped: CGEventSource
        let cleared: CGEventSource
    }
    private var authenticationEventSources: AuthenticationEventSources?

    func localAuthenticationWillBegin(_ requestID: UUID) {
        localReturnDown = nil
        authenticationEventSources = nil
        localAuthenticationInputPolicy.willBegin(requestID)
    }

    var reason: String? {
        if currentLocalAuthenticationChallenge() != nil &&
            localAuthenticationInputPolicy.current(challengeID: currentLocalAuthenticationChallenge(), now: .now) == nil {
            return "현재 운영체제 인증창의 연결·대상과 입력 보호 상태를 확인하고 있습니다."
        }
        switch state {
        case .invalid(let message): return message
        case .engaging: return "원격 제어 보호 상태를 확인하고 있습니다."
        case .releasing: return "로컬 복귀를 위해 보호 해제 상태를 확인하고 있습니다."
        case .idle, .protected: return nil
        }
    }

    var curtainWindowIDs: [CGWindowID] {
        curtains.values.compactMap { $0.panel.windowNumber > 0 ? CGWindowID($0.panel.windowNumber) : nil }.sorted()
    }

    private enum State {
        case idle, engaging, protected, releasing, invalid(String)
    }

    private struct Curtain {
        final class Panel: NSPanel {
            override var canBecomeKey: Bool { true }
            override var canBecomeMain: Bool { false }
        }
        let panel: NSPanel
        let returnButton: NSButton
        let title: NSTextField
        let detail: NSTextField
    }

    // Retain the latch and curtains until an authenticated release succeeds.
    private static var tapOwner: HostSentryPlatform?
    private static let eventTypes: [CGEventType] = [
        .keyDown, .keyUp, .flagsChanged,
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
        .otherMouseDown, .otherMouseUp, .mouseMoved,
        .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        .scrollWheel, .tabletPointer, .tabletProximity, CGEventType(rawValue: 29)!
    ]
    // Media keys use NX_SYSDEFINED, whose value is shared with NSEvent's systemDefined.
    private static let eventMask = eventTypes.reduce(CGEventMask(1) << NSEvent.EventType.systemDefined.rawValue) {
        $0 | (CGEventMask(1) << $1.rawValue)
    }
    private static let curtainLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)

    private var state: State = .idle
    private var curtains: [CGDirectDisplayID: Curtain] = [:]
    private var layout: [CGDirectDisplayID: CGRect] = [:]
    private var tap: CFMachPort?
    private var tapID: UInt32?
    private var tapSource: CFRunLoopSource?
    private var annotatedTap: CFMachPort?
    private var annotatedTapID: UInt32?
    private var annotatedTapSource: CFRunLoopSource?
    private var sessionTapVerified = false
    private var annotatedTapVerified = false
    private var inputEnvironmentVerified = false
    private var observedReturnButtons: [CGWindowID: CGRect] = [:]
    private var observedRemoteTarget: LocalAuthenticationInputPolicy.ProcessIdentity?
    private var inputObservationExpires: ContinuousClock.Instant = .now
    private var timer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var lockObservers: [NSObjectProtocol] = []
    private var notifiedLocked = false
    private var sessionActive = true
    private var sleeping = false
    private var localReturnDown: CGWindowID?
    private var changingLifecycle = false

    func engage() -> Bool {
        guard !changingLifecycle else { return false }
        if refreshActiveAuthenticationInput() { return false }
        if case .protected = state { return verify() }
        guard Self.tapOwner == nil || Self.tapOwner === self else {
            invalidate("다른 원격 제어 보호 작업이 이벤트 필터를 사용 중입니다.")
            return false
        }
        changingLifecycle = true
        defer { changingLifecycle = false }
        Self.tapOwner = self
        if case .idle = state {
            state = .engaging
            changed?()
        }
        observeChanges()
        guard rebuildCurtains() else { return false }
        guard environmentIsUsable() else { return false }
        guard installAnnotatedTap(), installTap() else { return false }
        guard environmentIsUsable() else { return false }
        guard currentLayout() == layout else {
            invalidate("화면 구성이 바뀌어 보호 상태를 확인할 수 없습니다.")
            return false
        }
        guard curtainsAreEffective() else { return false }
        state = .protected
        inputEnvironmentVerified = true
        refreshInputObservation()
        updateCurtainText()
        changingLifecycle = false
        changed?()
        return isProtected && inputEnvironmentVerified && inputTapsAreReady
    }

    func restoreCurtains() -> Bool {
        guard !changingLifecycle else { return false }
        if refreshActiveAuthenticationInput() { return false }
        changingLifecycle = true
        defer { changingLifecycle = false }
        invalidate("가림 화면을 복구하고 있습니다. 입력 차단과 원격 동작은 아직 확인되지 않았습니다.")
        observeChanges()
        guard rebuildCurtains() else { return false }
        guard currentLayout() == layout else {
            invalidate("화면 구성이 바뀌어 가림 화면 복구를 확인하지 못했습니다. 기존 보호는 유지합니다.")
            return false
        }
        guard curtainsAreEffective() else { return false }
        invalidate("가림 화면만 복구했습니다. 입력 차단과 원격 동작은 아직 확인되지 않았습니다.")
        return true
    }

    private func installTap() -> Bool {
        if let tap, CFMachPortIsValid(tap), let tapID {
            if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            guard let rows = eventTapList(), let row = rows.first(where: { $0.eventTapID == tapID }) else {
                invalidate("운영체제에서 입력 필터를 확인할 수 없습니다.")
                return false
            }
            if row.eventsOfInterest & Self.eventMask == Self.eventMask {
                sessionTapVerified = tapIsEffective(row)
                return sessionTapVerified
            }
            invalidate("입력 필터의 실제 권한 또는 키보드·마우스 차단 범위가 부족합니다.")
        }
        destroyTap()
        tapID = nil
        guard let before = eventTapList() else { return false }
        let previousIDs = Set(before.map(\.eventTapID))
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                               options: .defaultTap, eventsOfInterest: Self.eventMask,
                               callback: { _, type, event, _ in
            MainActor.assumeIsolated {
                HostSentryPlatform.tapOwner?.filter(type, event: event)
            }
        }, userInfo: nil)
        guard let tap else {
            invalidate("현재 사용자 세션의 입력 필터를 만들 수 없습니다.")
            return false
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            invalidate("입력 필터의 실행 루프를 만들 수 없습니다.")
            return false
        }
        tapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        guard let after = eventTapList() else { return false }
        let added = after.filter { !previousIDs.contains($0.eventTapID) && $0.tappingProcess == getpid() }
        guard added.count == 1, let row = added.first else {
            invalidate("생성한 입력 필터의 운영체제 식별자를 확정할 수 없습니다.")
            return false
        }
        tapID = row.eventTapID
        sessionTapVerified = tapIsEffective(row)
        return sessionTapVerified
    }

    private func installAnnotatedTap() -> Bool {
        if let annotatedTap, CFMachPortIsValid(annotatedTap), let annotatedTapID,
           CGEvent.tapIsEnabled(tap: annotatedTap), let rows = eventTapList(),
           let row = rows.first(where: { $0.eventTapID == annotatedTapID }),
           tapIsEffective(row, at: .cgAnnotatedSessionEventTap) {
            annotatedTapVerified = true
            return true
        }
        destroyAnnotatedTap()
        annotatedTapID = nil
        guard let before = eventTapList() else { return false }
        let previous = Set(before.map(\.eventTapID))
        annotatedTap = CGEvent.tapCreate(tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap,
            options: .defaultTap, eventsOfInterest: Self.eventMask, callback: { _, type, event, _ in
                MainActor.assumeIsolated { HostSentryPlatform.tapOwner?.filterAnnotated(type, event: event) }
            }, userInfo: nil)
        guard let annotatedTap, let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, annotatedTap, 0) else {
            invalidate("인증 대상 입력 필터를 만들 수 없습니다.")
            return false
        }
        annotatedTapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        guard let after = eventTapList() else { return false }
        let added = after.filter { !previous.contains($0.eventTapID) && $0.tappingProcess == getpid() &&
            $0.tapPoint == .cgAnnotatedSessionEventTap }
        guard added.count == 1, let row = added.first else {
            invalidate("인증 대상 입력 필터의 운영체제 식별자를 확정할 수 없습니다.")
            return false
        }
        annotatedTapID = row.eventTapID
        annotatedTapVerified = tapIsEffective(row, at: .cgAnnotatedSessionEventTap)
        return annotatedTapVerified
    }

    private func destroyAnnotatedTap() {
        annotatedTapVerified = false
        localAuthenticationInputPolicy.revoke()
        if let annotatedTap { CFMachPortInvalidate(annotatedTap) }
        if let annotatedTapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), annotatedTapSource, .commonModes) }
        annotatedTapSource = nil
        annotatedTap = nil
    }

    func verify() -> Bool {
        guard !changingLifecycle else { return false }
        if refreshActiveAuthenticationInput() { return false }
        guard isProtected else { return false }
        changingLifecycle = true
        defer { changingLifecycle = false }
        guard environmentIsUsable() else { return false }
        guard currentLayout() == layout else {
            invalidate("디스플레이 구성이 바뀌어 보호 상태를 다시 확인해야 합니다.")
            _ = rebuildCurtains()
            return false
        }
        guard let tap, CFMachPortIsValid(tap), CGEvent.tapIsEnabled(tap: tap), let tapID else {
            invalidate("입력 필터가 중단되었습니다. 원격 입력을 중지해야 합니다.")
            return false
        }
        guard let rows = eventTapList() else { return false }
        guard let row = rows.first(where: { $0.eventTapID == tapID }) else {
            invalidate("운영체제에서 입력 필터를 확인할 수 없습니다.")
            return false
        }
        sessionTapVerified = tapIsEffective(row)
        guard let annotatedTap, CFMachPortIsValid(annotatedTap), CGEvent.tapIsEnabled(tap: annotatedTap),
              let annotatedTapID, let receiver = rows.first(where: { $0.eventTapID == annotatedTapID }),
              tapIsEffective(receiver, at: .cgAnnotatedSessionEventTap) else {
            annotatedTapVerified = false
            invalidate("인증 대상 입력 필터를 확인하지 못해 입력 차단을 유지합니다.")
            return false
        }
        annotatedTapVerified = true
        inputEnvironmentVerified = true
        refreshInputObservation()
        return inputEnvironmentVerified && inputTapsAreReady && curtainsAreEffective()
    }

    func prepareRelease(cleanup: () -> Bool) -> Bool {
        guard isProtected, currentLocalAuthenticationChallenge() == nil, verify(),
              isProtected, let tap, CFMachPortIsValid(tap), CGEvent.tapIsEnabled(tap: tap),
              cleanup(), verify(), isProtected, currentLocalAuthenticationChallenge() == nil,
              let finalTap = self.tap, CFMachPortIsValid(finalTap), CGEvent.tapIsEnabled(tap: finalTap),
              pointerTargets.isEmpty else { return false }
        scrollHandoff = nil
        return true
    }

    func prepareAuthenticatedLocalRelease(cleanup: () -> Bool) -> Bool {
        guard !changingLifecycle, currentLocalAuthenticationChallenge() == nil,
              Self.tapOwner == nil || Self.tapOwner === self,
              cleanup(), !changingLifecycle, currentLocalAuthenticationChallenge() == nil,
              Self.tapOwner == nil || Self.tapOwner === self,
              pointerTargets.isEmpty else { return false }
        scrollHandoff = nil
        return true
    }

    func prepareRemoteRelease(inputIdle: () -> Bool, cleanup: () -> Bool) -> Bool {
        guard !changingLifecycle, currentLocalAuthenticationChallenge() == nil else { return false }
        if inputIdle(), pointerTargets.isEmpty {
            scrollHandoff = nil
            return true
        }
        return prepareRelease(cleanup: cleanup) && inputIdle()
    }

    var releaseVerified: Bool {
        guard case .idle = state else { return false }
        return !changingLifecycle && tap == nil && tapID == nil && annotatedTap == nil && annotatedTapID == nil &&
            curtains.isEmpty && pointerTargets.isEmpty
    }

    func release(until deadline: ContinuousClock.Instant = .now.advanced(by: .seconds(2)),
                 current: @escaping @MainActor () -> Bool = { true }) async -> Bool {
        guard !changingLifecycle, currentLocalAuthenticationChallenge() == nil,
              !Task.isCancelled, ContinuousClock.now < deadline, current() else {
            print("[현장 보호 해제] 실패 subphase=진입 current=\(current()) cancelled=\(Task.isCancelled)")
            return false
        }
        changingLifecycle = true
        defer { changingLifecycle = false }
        state = .releasing
        localReturnDown = nil
        updateCurtainText()
        var tapReadback = false, enabledTapPresent = true
        var windowReadback = false, visibleCurtain = true, windowPresent = true
        func live() -> Bool {
            guard !Task.isCancelled, ContinuousClock.now < deadline, current(),
                  currentLocalAuthenticationChallenge() == nil else { return false }
            if case .releasing = state { return true }
            return false
        }
        func failed(_ phase: String) -> Bool {
            let releasing: Bool
            if case .releasing = state { releasing = true } else { releasing = false }
            print("[현장 보호 해제] 실패 subphase=\(phase) deadlineCurrent=\(ContinuousClock.now < deadline) releasing=\(releasing) challengeAbsent=\(currentLocalAuthenticationChallenge() == nil) current=\(current()) cancelled=\(Task.isCancelled) tapReadback=\(tapReadback) enabledTapPresent=\(enabledTapPresent) windowReadback=\(windowReadback) visibleCurtain=\(visibleCurtain) windowPresent=\(windowPresent)")
            return recoverFailedRelease("현장 보호 해제 \(phase) 확인에 실패했습니다.")
        }
        var retryMilliseconds = 1
        func nextObservation() async -> Bool {
            guard live() else { return false }
            let next = min(deadline, ContinuousClock.now.advanced(by: .milliseconds(retryMilliseconds)))
            retryMilliseconds = min(retryMilliseconds * 2, 32)
            do { try await Task.sleep(until: next, clock: .continuous) }
            catch { return false }
            return live()
        }
        destroyTap()
        destroyAnnotatedTap()
        while true {
            guard live() else { return failed("입력 필터 요청·기한") }
            guard let rows = eventTapList() else { return failed("입력 필터 읽기") }
            tapReadback = true
            enabledTapPresent = rows.contains(where: {
                $0.enabled && ($0.eventTapID == tapID || $0.eventTapID == annotatedTapID ||
                    ($0.tappingProcess == getpid() &&
                        ($0.tapPoint == .cgSessionEventTap || $0.tapPoint == .cgAnnotatedSessionEventTap)))
            })
            guard live() else { return failed("입력 필터 관측 중 변경") }
            if !enabledTapPresent { break }
            guard await nextObservation() else { return failed("입력 필터 종료 대기") }
        }
        let closingWindowIDs = Set(curtainWindowIDs)
        for curtain in curtains.values { curtain.panel.close() }
        retryMilliseconds = 1
        while true {
            guard live() else { return failed("가림 화면 요청·기한") }
            guard let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else {
                return failed("가림 화면 읽기")
            }
            windowReadback = true
            visibleCurtain = curtains.values.contains { $0.panel.isVisible }
            windowPresent = rows.contains { row in
                guard let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { return false }
                return closingWindowIDs.contains(id)
            }
            guard live() else { return failed("가림 화면 관측 중 변경") }
            if !visibleCurtain && !windowPresent { break }
            guard await nextObservation() else { return failed("가림 화면 종료 대기") }
        }
        guard live() else { return failed("완료 전 변경") }
        tapID = nil
        annotatedTapID = nil
        localAuthenticationInputPolicy.revoke()
        timer?.invalidate()
        timer = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        for token in lockObservers { DistributedNotificationCenter.default().removeObserver(token) }
        lockObservers.removeAll()
        curtains.removeAll()
        layout.removeAll()
        if Self.tapOwner === self { Self.tapOwner = nil }
        state = .idle
        changingLifecycle = false
        let accepted = !Task.isCancelled && ContinuousClock.now < deadline && current() && releaseVerified
        print("[현장 보호 해제] 완료 subphase=실제부재 accepted=\(accepted) tapReadback=\(tapReadback) enabledTapPresent=\(enabledTapPresent) windowReadback=\(windowReadback) visibleCurtain=\(visibleCurtain) windowPresent=\(windowPresent)")
        return accepted
    }

    private func recoverFailedRelease(_ message: String) -> Bool {
        state = .engaging
        changingLifecycle = false
        let restored = restoreCurtains()
        if tapID != nil || annotatedTapID != nil {
            _ = installAnnotatedTap()
            _ = installTap()
        }
        changingLifecycle = true
        invalidate(restored ? message + " 가림 화면만 복구했습니다. 입력 차단은 아직 확인되지 않았습니다." :
            message + " 현장 보호 복구를 확인하지 못해 원격 동작을 중지합니다.")
        return false
    }

    private var isProtected: Bool {
        if case .protected = state { return true }
        return false
    }

    private func invalidate(_ message: String) {
        inputEnvironmentVerified = false
        localAuthenticationInputPolicy.revoke()
        observedReturnButtons.removeAll()
        localReturnDown = nil
        if case .invalid(let previous) = state, previous == message { return }
        state = .invalid(message)
        updateCurtainText()
        let wasChanging = changingLifecycle
        changingLifecycle = true
        defer { changingLifecycle = wasChanging }
        changed?()
    }

    private func environmentIsUsable(allowSecureInput: Bool = false) -> Bool {
        guard AXIsProcessTrusted() else {
            invalidate("기존 손쉬운 사용 권한이 필요합니다. 권한 요청은 자동으로 표시하지 않습니다.")
            return false
        }
        guard CGPreflightListenEventAccess() else {
            invalidate("기존 입력 모니터링 권한을 확인할 수 없습니다. 권한 요청은 자동으로 표시하지 않습니다.")
            return false
        }
        guard !notifiedLocked, sessionActive, !sleeping else {
            invalidate("화면 잠금·절전 또는 사용자 전환 중에는 보호 상태를 보장할 수 없습니다.")
            return false
        }
        guard allowSecureInput || !IsSecureEventInputEnabled() else {
            invalidate("보안 입력이 활성화되어 일반 키보드 입력 차단을 보장할 수 없습니다.")
            return false
        }
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session[kCGSessionOnConsoleKey as String] as? Bool == true,
              session[kCGSessionLoginDoneKey as String] as? Bool == true,
              (session[kCGSessionUserIDKey as String] as? NSNumber)?.uint32Value == getuid() else {
            invalidate("현재 로그인된 콘솔 사용자 세션을 확인할 수 없습니다.")
            return false
        }
        // SessionLock uses this undocumented Quartz key alongside the lock notifications too.
        if let locked = session["CGSSessionScreenIsLocked"] {
            guard let value = locked as? NSNumber, !value.boolValue else {
                invalidate("사용자 세션이 잠겨 보호 상태를 보장할 수 없습니다.")
                return false
            }
        }
        return true
    }

    private func eventTapList() -> [CGEventTapInformation]? {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count <= 4096 else {
            invalidate("운영체제의 입력 필터 목록 크기를 읽지 못했습니다.")
            return nil
        }
        var rows = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count) + 16)
        var actual: UInt32 = 0
        let result = rows.withUnsafeMutableBufferPointer { CGGetEventTapList(UInt32($0.count), $0.baseAddress, &actual) }
        guard result == .success, actual <= rows.count else {
            invalidate("운영체제의 입력 필터 목록을 확정하지 못했습니다.")
            return nil
        }
        return Array(rows.prefix(Int(actual)))
    }

    private func tapIsEffective(_ row: CGEventTapInformation, at point: CGEventTapLocation = .cgSessionEventTap) -> Bool {
        guard row.tappingProcess == getpid(), row.processBeingTapped == 0,
              row.tapPoint == point, row.options == .defaultTap, row.enabled,
              row.eventsOfInterest & Self.eventMask == Self.eventMask else {
            invalidate("입력 필터의 실제 권한 또는 키보드·마우스 차단 범위가 부족합니다.")
            return false
        }
        return true
    }

    private func destroyTap() {
        sessionTapVerified = false
        inputEnvironmentVerified = false
        if let tap { CFMachPortInvalidate(tap) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tapSource = nil
        tap = nil
    }

    private struct PointerTarget {
        let scope: InputInjector.ProtectedPointerScope
        let window: CGWindowID
        let pid: pid_t
        let launched: Date
    }
    private var pointerTargets: [Int: PointerTarget] = [:]
    private var scrollHandoff: PointerTarget?

    func protectedPointerEgress(_ event: CGEvent, scope: InputInjector.ProtectedPointerScope?) -> Bool {
        postProtectedPointer(event, scope: scope)
    }

    private func postProtectedPointer(_ event: CGEvent, scope: InputInjector.ProtectedPointerScope?) -> Bool {
        let slot: Int
        let begins: Bool
        let ends: Bool
        var momentumBegins = false, gestureEnds = false
        let tablet = event.getIntegerValueField(.mouseEventSubtype) == Int64(CGEventMouseSubtype.tabletPoint.rawValue)
        switch event.type {
        case .leftMouseDown: slot = tablet ? 4 : 0; begins = true; ends = false
        case .rightMouseDown: slot = 1; begins = true; ends = false
        case .leftMouseDragged: slot = tablet ? 4 : 0; begins = false; ends = false
        case .rightMouseDragged: slot = 1; begins = false; ends = false
        case .leftMouseUp: slot = tablet ? 4 : 0; begins = false; ends = true
        case .rightMouseUp: slot = 1; begins = false; ends = true
        case .mouseMoved where tablet:
            slot = 3; begins = false; ends = false
        case .tabletProximity:
            guard event.getIntegerValueField(.tabletProximityEventDeviceID) == PenEvents.deviceID else { return false }
            slot = 3
            begins = event.getIntegerValueField(.tabletProximityEventEnterProximity) == 1
            ends = !begins
            if ends && pointerTargets[4] != nil { return false }
        case .scrollWheel:
            slot = 2
            let phase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
            let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
            momentumBegins = momentum == 1
            gestureEnds = phase == 4
            if phase == 1 { scrollHandoff = nil }
            begins = phase == 1 || momentum == 1 || (phase == 0 && momentum == 0)
            ends = phase == 4 || momentum == 3 || (phase == 0 && momentum == 0)
        default:
            guard event.type.rawValue == 29,
                  let subtype = CGEventField(rawValue: 110), let phaseField = CGEventField(rawValue: 132) else { return false }
            let kind = event.getIntegerValueField(subtype)
            let phase = event.getIntegerValueField(phaseField)
            guard kind == 8 || kind == 5, phase == 1 || phase == 2 || phase == 4 else { return false }
            slot = kind == 8 ? 5 : 6
            begins = phase == 1; ends = phase == 4
        }
        // An end that does not go out still ends its slot: a held target left behind refused every later begin, so
        // every click was refused while moves, which take no slot, still went.
        var posted = false
        defer { if ends && !begins && !posted { pointerTargets[slot] = nil } }
        guard let scope else { return false }
        let held = pointerTargets[slot]
        let handoff: PointerTarget?
        if momentumBegins { handoff = scrollHandoff }
        else if slot == 4 && begins { handoff = pointerTargets[3] }
        else if slot == 5 && begins { handoff = pointerTargets[6] }
        else if slot == 6 && begins { handoff = pointerTargets[5] }
        else { handoff = nil }
        if slot == 4 && begins && handoff == nil { return false }
        if let handoff {
            guard handoff.scope.matches(scope), handoff.scope.isCurrent() else { return false }
        }
        if momentumBegins {
            guard let handoff, handoff.scope.matches(scope), handoff.scope.isCurrent() else { return false }
        }
        let cleanup = ends && !begins && held?.scope.matches(scope) == true
        guard (cleanup || scope.isCurrent()), scope.epoch.isValid,
              event.getIntegerValueField(.eventSourceUserData) == Self.remoteEventTag,
              event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()),
              isProtected, currentLocalAuthenticationChallenge() == nil,
              let tap, CFMachPortIsValid(tap), CGEvent.tapIsEnabled(tap: tap), verify(),
              let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]],
              let target = pointerTarget(at: event.location, rows: rows, scope: scope, held: begins ? handoff : held) else { return false }
        if begins {
            guard pointerTargets[slot] == nil else { return false }
            if let handoff {
                guard handoff.pid == target.pid, handoff.window == target.window,
                      handoff.launched == target.launched else { return false }
            }
        } else {
            guard let held, held.scope.matches(scope), cleanup || held.scope.isCurrent(),
                  held.pid == target.pid, held.window == target.window,
                  held.launched == target.launched else { return false }
        }
        guard (cleanup || scope.isCurrent()), isProtected, currentLocalAuthenticationChallenge() == nil,
              CFMachPortIsValid(tap), CGEvent.tapIsEnabled(tap: tap) else { return false }
        if begins {
            pointerTargets[slot] = target
            if slot == 2 { scrollHandoff = nil }
        }
        event.postToPid(target.pid)
        posted = true
        if ends {
            pointerTargets[slot] = nil
            if slot == 2 { scrollHandoff = gestureEnds ? target : nil }
        }
        return true
    }

    private func pointerTarget(at point: CGPoint, rows: [[String: Any]],
                               scope: InputInjector.ProtectedPointerScope, held: PointerTarget?) -> PointerTarget? {
        let geometry = scope.epoch.geometry
        let sourceRect = CGRect(x: geometry.x, y: geometry.y, width: geometry.width, height: geometry.height)
        guard point.x.isFinite, point.y.isFinite, held != nil || sourceRect.contains(point) else { return nil }
        let candidates: [[String: Any]]
        if let held {
            candidates = rows.filter { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == held.window }
            guard candidates.count == 1 else { return nil }
        } else { candidates = rows }
        let own = Set(curtainWindowIDs)
        var verifiedCursorOwners: [pid_t: Bool] = [:]
        for row in candidates {
            guard let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue,
                  let layer = (row[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds), !rect.isNull, !rect.isEmpty else { return nil }
            if own.contains(id) { continue }
            if alpha == 0 || (held == nil && !rect.contains(point)) { continue }
            if Self.isSystemCursorWindow(row, verifiedOwners: &verifiedCursorOwners) { continue }
            guard alpha > 0, layer == 0, pid > 0, pid != getpid(),
                  let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
                  app.activationPolicy == .regular, let launched = app.launchDate,
                  let bundle = app.bundleIdentifier,
                  !["com.apple.loginwindow", "com.apple.SecurityAgent", "com.apple.LocalAuthentication.UIAgent",
                    "com.apple.CoreAuthUI", "com.apple.UserNotificationCenter", "com.apple.dock"].contains(bundle) else { return nil }
            if held == nil {
                guard let foreground = NSWorkspace.shared.frontmostApplication,
                      foreground.processIdentifier == pid, foreground.launchDate == launched else { return nil }
            }
            switch scope.epoch.source {
            case .window(let expected): guard id == expected else { return nil }
            case .desktop: break
            default: return nil
            }
            return PointerTarget(scope: scope, window: id, pid: pid, launched: launched)
        }
        return nil
    }

    private func filter(_ type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            tapStopped(annotated: false)
            return nil
        }
        if currentLocalAuthenticationChallenge() != nil {
            localReturnDown = nil
            guard authenticationInputAllowed(type, event: event, stage: .session),
                  stampAuthenticationEvent(event, stage: .session) else { return nil }
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.eventSourceUserData) == Self.remoteEventTag,
           event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) {
            guard isProtected, inputEnvironmentVerified, inputTapsAreReady else { return nil }
            return Unmanaged.passUnretained(event)
        }
        guard event.getIntegerValueField(.eventSourceUnixProcessID) == 0,
              event.getIntegerValueField(.eventSourceStateID) == CGEventSourceStateID.hidSystemState.rawValue,
              event.getIntegerValueField(.eventSourceUserData) == 0 else { return nil }
        if type == .leftMouseDown {
            localReturnDown = observedReturnButton(at: event.location)
        } else if type == .leftMouseUp {
            let down = localReturnDown
            localReturnDown = nil
            if let down, observedReturnButton(at: event.location) == down {
                // Invoke outside the tap callback; authentication and UI observation can perform IPC.
                Task { @MainActor [weak self] in self?.requestLocalReturn?() }
            }
        }
        return nil
    }

    private func filterAnnotated(_ type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            tapStopped(annotated: true)
            return nil
        }
        if currentLocalAuthenticationChallenge() != nil {
            guard authenticationInputAllowed(type, event: event, stage: .annotated),
                  stampAuthenticationEvent(event, stage: .annotated) else { return nil }
            return Unmanaged.passUnretained(event)
        }
        guard event.getIntegerValueField(.eventSourceUserData) == Self.remoteEventTag,
              event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()),
              isProtected, inputEnvironmentVerified, inputTapsAreReady,
              let target = observedRemoteTarget,
              event.getIntegerValueField(.eventTargetUnixProcessID) == Int64(target.pid),
              Self.processIdentity(target.pid) == target else { return nil }
        return Unmanaged.passUnretained(event)
    }

    private var inputTapsAreReady: Bool {
        guard sessionTapVerified, annotatedTapVerified, ContinuousClock.now < inputObservationExpires,
              let tap, let annotatedTap else { return false }
        return CFMachPortIsValid(tap) && CFMachPortIsValid(annotatedTap)
    }

    private func prepareAuthenticationEventSources(_ proof: LocalAuthenticationInputPolicy.Observation) -> Bool {
        if let sources = authenticationEventSources,
           sources.requestID == proof.requestID, sources.tag == proof.handoffTag { return true }
        guard let stamped = CGEventSource(stateID: .hidSystemState),
              let cleared = CGEventSource(stateID: .hidSystemState) else { return false }
        stamped.userData = proof.handoffTag
        cleared.userData = 0
        authenticationEventSources = .init(requestID: proof.requestID, tag: proof.handoffTag,
                                           stamped: stamped, cleared: cleared)
        return true
    }

    private func stampAuthenticationEvent(_ event: CGEvent, stage: LocalAuthenticationInputPolicy.Stage) -> Bool {
        guard let proof = localAuthenticationInputPolicy.current(
            challengeID: currentLocalAuthenticationChallenge(), now: .now),
              let sources = authenticationEventSources,
              sources.requestID == proof.requestID, sources.tag == proof.handoffTag else { return false }
        return Self.stampEventSource(event, source: stage == .session ? sources.stamped : sources.cleared,
                                    tag: stage == .session ? proof.handoffTag : 0)
    }

    private func authenticationInputAllowed(_ type: CGEventType, event: CGEvent,
                                            stage: LocalAuthenticationInputPolicy.Stage) -> Bool {
        let challenge = currentLocalAuthenticationChallenge()
        guard !changingLifecycle, inputEnvironmentVerified,
              let proof = localAuthenticationInputPolicy.current(challengeID: challenge, now: .now) else { return false }
        if proof.target.process.pid == getpid() {
            guard let key = NSApp.keyWindow,
                  key.isKeyWindow, key.windowNumber == Int(proof.target.window),
                  ownedAuthenticationWindows().contains(where: { $0 === key }) else { return false }
        }
        let input = LocalAuthenticationInputPolicy.Input(type: type, flags: event.flags,
            keyCode: event.getIntegerValueField(.keyboardEventKeycode), point: event.location,
            sourcePID: event.getIntegerValueField(.eventSourceUnixProcessID),
            sourceState: event.getIntegerValueField(.eventSourceStateID),
            tag: event.getIntegerValueField(.eventSourceUserData),
            targetPID: event.getIntegerValueField(.eventTargetUnixProcessID),
            windowUnderPointer: event.getIntegerValueField(.mouseEventWindowUnderMousePointer),
            windowHandlingPointer: event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent))
        return localAuthenticationInputPolicy.allows(input, stage: stage, challengeID: challenge, now: .now,
            liveIdentity: Self.processIdentity(proof.target.process.pid), receiverReady: inputTapsAreReady)
    }

    private func tapStopped(annotated: Bool) {
        if annotated { annotatedTapVerified = false } else { sessionTapVerified = false }
        inputEnvironmentVerified = false
        localAuthenticationInputPolicy.revoke()
        Task { @MainActor [weak self] in
            self?.invalidate("입력 필터가 운영체제에 의해 중단되었습니다. 보호 상태를 다시 확인해야 합니다.")
        }
    }

    private func observedReturnButton(at point: CGPoint) -> CGWindowID? {
        guard ContinuousClock.now < inputObservationExpires else { return nil }
        return observedReturnButtons.first(where: { $0.value.contains(point) })?.key
    }

    // These two installed executables were checked from filesystem metadata. No general Apple allowlist.
    private static let authenticationExecutables = [
        "com.apple.LocalAuthentication.UIAgent": "/System/Library/Frameworks/LocalAuthentication.framework/Support/coreautha.bundle/Contents/MacOS/coreautha",
        "com.apple.SecurityAgent": "/System/Library/Frameworks/Security.framework/Versions/A/MachServices/SecurityAgent.bundle/Contents/MacOS/SecurityAgent"
    ]

    private static func processIdentity(_ pid: pid_t) -> LocalAuthenticationInputPolicy.ProcessIdentity? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_uid == getuid(), info.pbi_status != 5,
              info.pbi_start_tvsec > 0 else { return nil }
        // proc_pidinfo is a kernel process-metadata syscall, not WindowServer/Security/AX IPC.
        return .init(pid: pid, startSeconds: info.pbi_start_tvsec, startMicroseconds: info.pbi_start_tvusec)
    }

    private static func processPath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let count = buffer.withUnsafeMutableBytes { proc_pidpath(pid, $0.baseAddress, UInt32($0.count)) }
        guard count > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path
    }

    private static func verifiedAuthenticationOwner(_ pid: pid_t) -> LocalAuthenticationInputPolicy.ProcessIdentity? {
        guard let identity = processIdentity(pid), let app = NSRunningApplication(processIdentifier: pid),
              !app.isTerminated, app.launchDate != nil, let identifier = app.bundleIdentifier,
              let installed = authenticationExecutables[identifier], let executable = app.executableURL else { return nil }
        let expected = URL(fileURLWithPath: installed).resolvingSymlinksInPath().path
        guard executable.resolvingSymlinksInPath().path == expected, processPath(pid) == expected else { return nil }
        var guest: SecCode?
        var requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary,
            [], &guest) == errSecSuccess, let guest,
            SecRequirementCreateWithString("anchor apple and identifier \"\(identifier)\"" as CFString,
                [], &requirement) == errSecSuccess, let requirement,
            SecCodeCheckValidity(guest, [], requirement) == errSecSuccess,
            processIdentity(pid) == identity, processPath(pid) == expected else { return nil }
        return identity
    }

    private func refreshActiveAuthenticationInput() -> Bool {
        guard let challenge = currentLocalAuthenticationChallenge(),
              challenge == localAuthenticationInputPolicy.preparedRequestID else { return false }
        refreshInputObservation()
        return true
    }

    private func refreshInputObservation() {
        observedReturnButtons.removeAll()
        observedRemoteTarget = nil
        let challenge = currentLocalAuthenticationChallenge()
        let authenticating = challenge != nil && challenge == localAuthenticationInputPolicy.preparedRequestID
        let environmentUsable = (isProtected || authenticating) &&
            environmentIsUsable(allowSecureInput: authenticating) && currentLayout() == layout
        guard let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else {
            inputEnvironmentVerified = false
            localAuthenticationInputPolicy.revoke()
            return
        }
        let now = ContinuousClock.now
        inputObservationExpires = now.advanced(by: .milliseconds(250))
        if challenge == nil { refreshReturnButtons(rows: rows) }
        guard environmentUsable,
              let tap, let annotatedTap,
              CFMachPortIsValid(tap), CFMachPortIsValid(annotatedTap),
              CGEvent.tapIsEnabled(tap: tap), CGEvent.tapIsEnabled(tap: annotatedTap),
              sessionTapVerified, annotatedTapVerified else {
            inputEnvironmentVerified = false
            localAuthenticationInputPolicy.revoke()
            return
        }
        inputEnvironmentVerified = true
        if let challenge {
            var candidates: [(Int, LocalAuthenticationInputPolicy.Target)] = []
            for (index, row) in rows.enumerated() {
                guard let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                      let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                      (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue == 1,
                      let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: bounds), !rect.isEmpty, !rect.isInfinite,
                      let identity = Self.verifiedAuthenticationOwner(pid) else { continue }
                candidates.append((index, .init(process: identity, window: id, bounds: rect)))
            }
            if candidates.isEmpty, let identity = Self.processIdentity(getpid()) {
                let owned = ownedAuthenticationWindows().filter(\.isKeyWindow)
                if owned.count == 1, let window = owned.first,
                   let index = rows.firstIndex(where: { ownedAuthenticationWindow($0) === window }),
                   let bounds = rows[index][kCGWindowBounds as String] as? NSDictionary,
                   let rect = CGRect(dictionaryRepresentation: bounds) {
                    candidates.append((index, .init(process: identity, window: CGWindowID(window.windowNumber), bounds: rect)))
                }
            }
            var target: LocalAuthenticationInputPolicy.Target?
            if candidates.count == 1, let (index, candidate) = candidates.first {
                var cursorOwners: [pid_t: Bool] = [:]
                let covered = rows.prefix(index).contains { row in
                    guard let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue,
                          let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                          let rect = CGRect(dictionaryRepresentation: bounds) else { return true }
                    return alpha > 0 && rect.intersects(candidate.bounds) &&
                        !Self.isSystemCursorWindow(row, verifiedOwners: &cursorOwners)
                }
                if !covered { target = candidate }
            }
            localAuthenticationInputPolicy.observe(target, challengeID: challenge, now: now,
                                                    tag: nextAuthenticationEventTag())
            guard let proof = localAuthenticationInputPolicy.current(challengeID: challenge, now: .now),
                  curtainsAreEffective(), prepareAuthenticationEventSources(proof) else {
                inputEnvironmentVerified = false
                localAuthenticationInputPolicy.revoke()
                return
            }
            state = .protected
        } else {
            localAuthenticationInputPolicy.revoke()
            authenticationEventSources = nil
            refreshRemoteTarget()
        }
    }

    private func nextAuthenticationEventTag() -> Int64 {
        repeat {
            authenticationEventTag = authenticationEventTag == Int64(Int32.max) ? 1 : authenticationEventTag + 1
        } while authenticationEventTag == Self.remoteEventTag
        return authenticationEventTag
    }

    private func refreshRemoteTarget() {
        guard let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated,
              app.activationPolicy == .regular, let identifier = app.bundleIdentifier,
              Self.authenticationExecutables[identifier] == nil,
              !["com.apple.UserNotificationCenter", "com.apple.loginwindow", "com.apple.CoreAuthUI", "com.apple.dock"].contains(identifier)
        else { return }
        observedRemoteTarget = Self.processIdentity(app.processIdentifier)
    }

    private func refreshReturnButtons(rows: [[String: Any]]) {
        guard let main = NSScreen.screens.first else { return }
        for curtain in curtains.values {
            let panel = curtain.panel, button = curtain.returnButton
            guard panel.isVisible, panel.isOnActiveSpace, panel.alphaValue == 1,
                  panel.windowNumber > 0, !button.isHiddenOrHasHiddenAncestor, button.isEnabled,
                  button.ancestorsHaveFullOpacity else { continue }
            let visible = button.visibleRect.intersection(button.bounds)
            let appRect = panel.convertToScreen(button.convert(visible, to: nil))
            let rect = CGRect(x: appRect.minX, y: main.frame.maxY - appRect.maxY,
                              width: appRect.width, height: appRect.height)
            let id = CGWindowID(panel.windowNumber)
            guard !visible.isEmpty, let index = rows.firstIndex(where: {
                ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value == id
            }), (rows[index][kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == getpid(),
                (rows[index][kCGWindowAlpha as String] as? NSNumber)?.doubleValue == 1,
                let bounds = rows[index][kCGWindowBounds as String] as? NSDictionary,
                let panelRect = CGRect(dictionaryRepresentation: bounds),
                !rect.isEmpty, !rect.isInfinite, panelRect.contains(rect) else { continue }
            var cursorOwners: [pid_t: Bool] = [:]
            let blocked = rows.prefix(index).contains { row in
                guard let number = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                      let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue,
                      let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                      let other = CGRect(dictionaryRepresentation: bounds) else { return true }
                return number != id && alpha > 0 && other.intersects(rect) &&
                    !Self.isSystemCursorWindow(row, verifiedOwners: &cursorOwners)
            }
            if !blocked { observedReturnButtons[id] = rect }
        }
    }

    private func ownedAuthenticationWindows() -> [NSWindow] {
        guard let requestID = localAuthenticationInputPolicy.preparedRequestID else { return [] }
        return LocalAuthenticationPresentation.validatedWindows(for: requestID)
    }

    private func ownedAuthenticationWindow(_ row: [String: Any]) -> NSWindow? {
        guard (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == getpid(),
              let number = (row[kCGWindowNumber as String] as? NSNumber)?.intValue,
              (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue == 1,
              let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds), let main = NSScreen.screens.first else { return nil }
        return ownedAuthenticationWindows().first { window in
            let frame = window.frame
            let expected = CGRect(x: frame.minX, y: main.frame.maxY - frame.maxY, width: frame.width, height: frame.height)
            return window.windowNumber == number && expected == rect &&
                (row[kCGWindowLayer as String] as? NSNumber)?.intValue == window.level.rawValue
        }
    }

    private func isObservedAuthenticationWindow(_ row: [String: Any]) -> Bool {
        if ownedAuthenticationWindow(row) != nil { return true }
        guard let proof = localAuthenticationInputPolicy.current(challengeID: currentLocalAuthenticationChallenge(), now: .now),
              Self.processIdentity(proof.target.process.pid) == proof.target.process,
              (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == proof.target.process.pid,
              (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value == proof.target.window,
              (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue == 1,
              let bounds = row[kCGWindowBounds as String] as? NSDictionary,
              CGRect(dictionaryRepresentation: bounds) == proof.target.bounds else { return false }
        return true
    }

    private func currentLayout() -> [CGDirectDisplayID: CGRect]? {
        var displays = [CGDirectDisplayID](repeating: 0, count: 64)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(UInt32(displays.count), &displays, &count) == .success, count < displays.count else { return nil }
        let expected = Set(displays.prefix(Int(count)).filter { !StreamCoordinator.isSillVirtualDisplay($0) })
        var result: [CGDirectDisplayID: CGRect] = [:]
        for screen in NSScreen.screens {
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return nil }
            if !StreamCoordinator.isSillVirtualDisplay(id) { result[id] = screen.frame }
        }
        guard !result.isEmpty, Set(result.keys) == expected else { return nil }
        return result
    }

    private func rebuildCurtains() -> Bool {
        guard let next = currentLayout() else {
            invalidate("현재 디스플레이 목록과 화면 영역을 확정할 수 없습니다. 기존 가림 화면을 유지합니다.")
            return false
        }
        for (id, frame) in next {
            let curtain = curtains[id] ?? makeCurtain(frame: frame)
            curtains[id] = curtain
            curtain.panel.setFrame(frame, display: true)
            curtain.panel.orderFrontRegardless()
        }
        layout = next
        // Keep old panels until every replacement has been checked.
        guard curtainsAreEffective() else { return false }
        for id in Array(curtains.keys) where next[id] == nil { curtains.removeValue(forKey: id)?.panel.close() }
        return true
    }

    private func makeCurtain(frame: CGRect) -> Curtain {
        let panel = Curtain.Panel(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.identifier = NSUserInterfaceItemIdentifier("CCR.SentryCurtain")
        panel.title = curtainMessage.title
        panel.isFloatingPanel = true
        panel.level = Self.curtainLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = true
        panel.backgroundColor = .black
        panel.alphaValue = 1
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.sharingType = .none
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
        panel.contentView = view
        let title = NSTextField(labelWithString: curtainMessage.title)
        title.font = .systemFont(ofSize: 30, weight: .semibold)
        title.textColor = .white
        title.alignment = .center
        let detail = NSTextField(wrappingLabelWithString: curtainMessage.detail)
        detail.textColor = .lightGray
        detail.alignment = .center
        let button = NSButton(title: "로컬 복귀 요청", target: self, action: #selector(returnRequested))
        button.bezelStyle = .rounded
        button.setAccessibilityLabel("로컬 복귀 요청. 새 운영체제 인증이 필요합니다.")
        let stack = NSStackView(views: [title, detail, button])
        stack.orientation = .vertical
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40)
        ])
        view.layoutSubtreeIfNeeded()
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // Animate content only. The black covering panel is opaque from its first frame.
            stack.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                stack.animator().alphaValue = 1
            }
        }
        return Curtain(panel: panel, returnButton: button, title: title, detail: detail)
    }

    private var curtainMessage: (title: String, detail: String) {
        if isProtected && currentLocalAuthenticationChallenge() == nil {
            return ("원격 제어 모드 활성화",
                    "현재 사용자 데스크톱의 일반 입력 차단을 확인했습니다.\n전원 버튼·시스템 보안 화면의 차단은 보장하지 않습니다.\n로컬 복귀에는 새 운영체제 인증이 필요하며 키보드 입력 차단은 유지됩니다.")
        }
        let explanation = localReturnReason() ?? reason ?? "입력 차단과 원격 동작을 다시 확인하고 있습니다."
        return ("원격 제어 보호 복구 중",
                "기존 화면 가림을 유지합니다.\n\(explanation)\n로컬 복귀 요청은 새 운영체제 인증으로 확인합니다.")
    }

    private func updateCurtainText() {
        let message = curtainMessage
        for curtain in curtains.values {
            curtain.panel.ignoresMouseEvents = false
            curtain.panel.title = message.title
            curtain.title.stringValue = message.title
            curtain.detail.stringValue = message.detail
        }
    }

    private func curtainsAreEffective() -> Bool {
        guard let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else {
            invalidate("운영체제에서 가림 화면 표시 상태를 읽지 못했습니다.")
            return false
        }
        var verifiedCursorOwners: [pid_t: Bool] = [:]
        for (id, frame) in layout {
            guard let panel = curtains[id]?.panel, panel.isVisible, panel.isOnActiveSpace,
                  panel.frame == frame, panel.isOpaque, panel.alphaValue == 1, !panel.ignoresMouseEvents,
                  panel.level == Self.curtainLevel, panel.sharingType == .none,
                  let row = rows.first(where: { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == panel.windowNumber }),
                  (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == getpid(),
                  (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue == 1,
                  (row[kCGWindowLayer as String] as? NSNumber)?.intValue == Self.curtainLevel.rawValue,
                  let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds), rect == CGDisplayBounds(id) else {
                invalidate("가림 화면의 실제 표시·불투명도·영역을 확인하지 못했습니다.")
                return false
            }
            let ownIDs = Set(curtainWindowIDs)
            for covering in rows.prefix(while: { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue != panel.windowNumber }) {
                guard let number = (covering[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                      !ownIDs.contains(number),
                      (covering[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0 > 0,
                      let bounds = covering[kCGWindowBounds as String] as? NSDictionary,
                      let coveringRect = CGRect(dictionaryRepresentation: bounds), coveringRect.intersects(rect) else { continue }
                if Self.isSystemCursorWindow(covering, verifiedOwners: &verifiedCursorOwners) { continue }
                if isObservedAuthenticationWindow(covering) { continue }
                invalidate("다른 화면이 가림 화면 위에 표시되어 보호 상태를 보장할 수 없습니다.")
                return false
            }
        }
        return true
    }

    private static func isSystemCursorWindow(_ row: [String: Any], verifiedOwners: inout [pid_t: Bool]) -> Bool {
        guard let level = row[kCGWindowLayer as String] as? Int32,
              level == CGWindowLevelForKey(.cursorWindow),
              let pid = row[kCGWindowOwnerPID as String] as? pid_t, pid > 0 else { return false }
        if let verified = verifiedOwners[pid] { return verified }
        var guest: SecCode?
        var requirement: SecRequirement?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary,
                                            [], &guest) == errSecSuccess, let guest,
              SecRequirementCreateWithString("anchor apple and identifier \"com.apple.WindowServer\"" as CFString,
                                             [], &requirement) == errSecSuccess, let requirement else {
            verifiedOwners[pid] = false
            return false
        }
        let verified = SecCodeCheckValidity(guest, [], requirement) == errSecSuccess
        verifiedOwners[pid] = verified
        return verified
    }

    private func visibleReturnButton(at point: CGPoint) -> CGWindowID? {
        guard let main = NSScreen.screens.first,
              let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return nil }
        var verifiedCursorOwners: [pid_t: Bool] = [:]
        let appPoint = CGPoint(x: point.x, y: main.frame.maxY - point.y)
        for curtain in curtains.values {
            let panel = curtain.panel
            let button = curtain.returnButton
            guard panel.isVisible, panel.isOnActiveSpace, panel.alphaValue == 1,
                  panel.windowNumber > 0,
                  !button.isHiddenOrHasHiddenAncestor, button.isEnabled,
                  button.ancestorsHaveFullOpacity else { continue }
            let visible = button.visibleRect.intersection(button.bounds)
            let rect = panel.convertToScreen(button.convert(visible, to: nil))
            guard !visible.isEmpty, rect.contains(appPoint) else { continue }
            // The first on-screen window under the point must be this curtain.
            let front = rows.first { row in
                guard (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 0 > 0,
                      let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
                return rect.contains(point) && !Self.isSystemCursorWindow(row, verifiedOwners: &verifiedCursorOwners)
            }
            let id = CGWindowID(panel.windowNumber)
            if (front?[kCGWindowNumber as String] as? NSNumber)?.uint32Value == id { return id }
        }
        return nil
    }

    @objc private func returnRequested() { requestLocalReturn?() }

    private func observeChanges() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let events: [(NotificationCenter, Notification.Name)] = [
            (.default, NSApplication.didChangeScreenParametersNotification),
            (workspace, NSWorkspace.activeSpaceDidChangeNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (workspace, NSWorkspace.sessionDidBecomeActiveNotification),
            (workspace, NSWorkspace.screensDidSleepNotification),
            (workspace, NSWorkspace.screensDidWakeNotification),
            (workspace, NSWorkspace.willSleepNotification),
            (workspace, NSWorkspace.didWakeNotification)
        ]
        for (center, name) in events {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    switch notification.name {
                    case NSWorkspace.sessionDidResignActiveNotification: self.sessionActive = false
                    case NSWorkspace.sessionDidBecomeActiveNotification: self.sessionActive = true
                    case NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification: self.sleeping = true
                    case NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification: self.sleeping = false
                    default: break
                    }
                    self.invalidate("화면 또는 사용자 세션이 바뀌어 보호 상태를 다시 확인해야 합니다.")
                    guard !self.changingLifecycle else { return }
                    self.changingLifecycle = true
                    defer { self.changingLifecycle = false }
                    if notification.name == NSApplication.didChangeScreenParametersNotification || notification.name == NSWorkspace.activeSpaceDidChangeNotification {
                        _ = self.rebuildCurtains()
                    }
                }
            }
            observers.append((center, token))
        }
        let distributed = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            lockObservers.append(distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.notifiedLocked = locked
                    self.invalidate("화면 잠금 상태가 바뀌어 보호 상태를 다시 확인해야 합니다.")
                }
            })
        }
        let exitToken = workspace.addObserver(forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil, queue: .main) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self, let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.processIdentifier == self.localAuthenticationInputPolicy.observation?.target.process.pid else { return }
                self.localAuthenticationInputPolicy.revoke()
            }
        }
        observers.append((workspace, exitToken))
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if case .releasing = self.state { return }
                self.refreshInputObservation()
                self.updateCurtainText()
                if self.currentLocalAuthenticationChallenge() == nil { self.changed?() }
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    deinit {
        if let annotatedTap { CFMachPortInvalidate(annotatedTap) }
        if let annotatedTapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), annotatedTapSource, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        timer?.invalidate()
        for (center, token) in observers { center.removeObserver(token) }
        for token in lockObservers { DistributedNotificationCenter.default().removeObserver(token) }
        let panels = curtains.values.map(\.panel)
        DispatchQueue.main.async { for panel in panels { panel.close() } }
    }
}

private extension NSView {
    var ancestorsHaveFullOpacity: Bool {
        alphaValue == 1 && (superview?.ancestorsHaveFullOpacity ?? true)
    }
}

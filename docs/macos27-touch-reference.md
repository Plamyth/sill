# macOS 27 순정 터치 동작 목록과 CCR Sill CGEvent 재현 명세

작성일: 2026-12-17. 대상: 터치 디스플레이 MacBook Pro(PROLED XDR)와 Sidecar 터치(iPadOS 27 + macOS 27).
용도: CCR Sill이 iPad 손가락 입력을 맥의 CGEvent(마우스·스크롤·키)로 바꿔 순정 터치를 재현할 때 쓰는 구현 명세.

## 0. 먼저 알아야 할 구조적 사실

1. **순정 터치와 CGEvent는 다른 입력 경로다.** 순정 터치는 AppKit에 `NSTouch`(direct)로 들어가고, 앱은 gesture recognizer로만 받는다. 응답자 체인, 이벤트 모니터, `sendEvent(_:)`를 거치지 않는다(S3, S5). Sill이 만드는 CGEvent는 맥 입장에서 **마우스·트랙패드 입력**이다. 따라서 아래 동작은 CGEvent로 원리상 만들 수 없다(확인: S3, S5, S6, S8).
   - 터치 전용 UI 변화: 메뉴 행 확대, 신호등 버튼 확대, 스테퍼·슬라이더·다이얼 확장, 숨은 컨트롤의 "표시만 하고 실행 안 함", 탭 닫기 버튼 유지
   - `allowedTouchTypes = .direct`, `buttonMask = 0`으로 만든 터치 전용 recognizer(예: Logic Pro 패드, Pixelmator 캔버스, Final Cut 범위 지정)
   - 동시 다중 터치(두 손가락으로 슬라이더 두 개 조작 등)
2. **터치를 받지 못하는 앱용 순정 에뮬레이션 규칙**은 TN3212에 정확히 적혀 있다(확인, S3). Sill 기본 매핑은 이 규칙을 그대로 따른다.
   - 탭 → mouse-down 직후 mouse-up
   - 터치 후 바로 이동 → 트랙패드 스크롤 이벤트
   - 움직임 없는 길게 누르기 → `rightMouseDown`(움직이면 `rightMouseDragged`) → 손 뗄 때 `rightMouseUp`
   - 두 손가락 핀치·회전 → 트랙패드 magnify와 rotate를 **동시에** 에뮬레이션
   - 게임 앱은 탭 전에 `mouseMoved`(이전 위치→탭 위치)를 먼저 보낸다(확인, S4)
3. **HIG의 표준 매핑표**(확인, S7): 선택=탭, 열기=더블 탭, 스크롤=**한 손가락** 밀기, 확대=핀치, 회전=두 손가락 돌리기, 문맥 메뉴=길게 누르기, 끌기=**길게 누른 뒤 끌기**.
4. CGEvent는 커서를 실제로 움직인다. 순정 터치에는 hover가 없지만(S3, S5, S8) Sill은 hover를 일으킨다. 툴팁, Dock 확대, hover 전용 컨트롤이 순정과 다르게 보일 수 있다.
5. Apple 지원 문서 중 "Use touch on your MacBook Pro"라는 제목의 개별 문서는 찾지 못했다. Apple Support 102482에는 "PROLED XDR 화면 표면에서 직접 제스처를 할 수 있다"는 한 문장과 링크만 있었다(S10). 그래서 가장자리 쓸기와 손가락 수는 2차 출처에 기대며, 출처끼리 어긋나는 부분이 있다(표에 표시).

## 1. 판정 기준

- **가능**: 공개 CGEvent(마우스, 스크롤 phase, 키, 수정키 flag)로 순정과 같은 결과를 낸다.
- **근사**: 결과는 비슷하지만 경로나 시각 효과가 다르다. 예: 키보드 단축키로 대신하거나 포인터용 UI로 보인다.
- **불가**: 공개 CGEvent로 만들 수 없다. 또는 터치 전용 경로라서 원리상 재현되지 않는다.
- 근거 표기: **확인**은 Apple 1차 문서에 적힌 내용, **2차**는 언론·블로그 보도(Apple 문서로 아직 확인 못 함), **추정**은 작성자 판단(실기 검증 필요).

## 2. 동작 목록

| # | 손동작(손가락·위치·움직임·시간) | macOS가 하는 일 | 범위 | CGEvent 재현 방법 | 판정 | 재현 불가·근사 이유 | 근거 | Sill 구현 |
|---|---|---|---|---|---|---|---|---|
| 1 | 한 손가락 탭, 컨트롤·항목 위 | 컨트롤 실행 또는 항목 선택. 표준 컨트롤은 바로 반응한다 | 앱 | `mouseMoved`(탭 위치) → `leftMouseDown` → `leftMouseUp`, clickState=1 | 가능 | 터치 타깃은 최소 36pt로 넓지만 CGEvent는 정확한 좌표만 친다. Sill이 AX로 가까운 컨트롤에 좌표를 맞추면 보완된다 | 확인 S3·S4·S7, 36pt는 S2 코드 주석 | `handleTap`: 포인터를 옮긴 뒤 누르고 뗀다 |
| 2 | 한 손가락 탭, Finder·앱 아이콘 | 선택만 하고 열지 않는다 | 앱 | #1과 같다 | 가능 | 없음 | 확인 S7(선택=탭), 2차 S16 | `handleTap` |
| 3 | 한 손가락 더블 탭, 항목·아이콘 | 항목 열기(앱 실행, 파일 열기) | 앱 | down/up을 두 번 보낸다. 두 번째는 `kCGMouseEventClickState`=2, 간격은 `NSEvent.doubleClickInterval` 이하 | 가능 | 손가락 위치 오차로 두 탭 좌표가 다르면 더블 클릭으로 인식되지 않는다. 두 번째 탭 좌표를 첫 탭 좌표로 고정한다 | 확인 S7 | `TapSnap`: 0.35초·16pt 안의 두 번째 탭을 첫 탭 좌표로 보내 호스트가 clickState=2로 센다 |
| 4 | 한 손가락 더블 탭, 창 제목 막대 | 창이 화면을 채운다(확대/채우기) | 시스템(창 관리) | 제목 막대에서 clickState=2 클릭. 결과는 시스템 설정 "제목 막대를 이중 클릭하면"을 따른다 | 가능 | 설정이 "최소화"면 결과가 달라진다(순정 터치도 같은 설정을 따를 것으로 추정) | 2차 S18, 추정 | `TapSnap`(행 3과 같은 경로) |
| 5 | 세 번 탭, 텍스트 | 문단(줄) 선택 | 앱 | clickState=3 | 가능(추정) | 터치 삼중 탭 동작은 문서에 없다. 포인터 동작을 그대로 쓴다 | 추정 | `TapSnap`: 연달아 붙여 clickState=3 |
| 6 | 한 손가락 길게 누르기(움직임 없음), 일반 뷰·웹 내용 | 문맥 메뉴를 연다(트랙패드 보조 클릭과 같음) | 앱 | 대기 시간이 지나면 `rightMouseDown` → 손 뗄 때 `rightMouseUp`. 누른 채 움직이면 `rightMouseDragged` | 가능 | 대기 시간 값은 문서에 없다. 0.5초로 시작하고 실기에서 맞춘다(추정) | 확인 S3·S7, 2차 S17·S19(YouTube 메뉴) | `TouchHold`(`handleLongPress`): 0.5초 멈추면 잡힘 원, 떼면 우클릭. 설정을 끄면 잡는 즉시 우클릭 |
| 7 | 길게 누르기, 끌 수 있는 항목(표·아웃라인·컬렉션·사진) | 들어 올린 미리보기와 문맥 메뉴가 함께 뜬다. 그대로 끌면 메뉴가 닫히고 끌기가 된다 | 앱 | 대기 시간 후 `rightMouseDown/Up`으로 메뉴를 연다. 이후 움직임이 생기면 `Esc` 키로 메뉴를 닫고, 원 위치에서 `leftMouseDown` → `leftMouseDragged` 반복 → `leftMouseUp` | 근사 | 들어 올림 미리보기는 터치 전용이라 나오지 않는다. 메뉴가 잠깐 떴다가 사라진다 | 확인 S2(요약), 2차 S13 | `TouchHold`: 메뉴는 뗄 때 열고, 움직이면 바로 왼쪽 끌기. 잡는 순간 메뉴를 연 뒤 Esc로 닫는 방식은 메뉴가 없을 때 Esc가 앱으로 가서 쓰지 않는다 |
| 8 | 한 손가락 터치 후 바로 이동(스크롤 영역) | 한 손가락 스크롤(트랙패드는 두 손가락) | 앱 | 연속 스크롤 이벤트: `CGEventCreateScrollWheelEvent2(kCGScrollEventUnitPixel)`, `kCGScrollWheelEventIsContinuous`=1, `kCGScrollWheelEventScrollPhase`를 Began(1) → Changed(2) 반복 → Ended(4)로 넣는다. 델타는 손가락 이동량(px)을 그대로 쓴다 | 가능 | 앱이 `minimumNumberOfTouchesForScrolling=2`로 바꾼 뷰(한 손가락=그리기)는 터치일 때만 그리기를 한다. CGEvent 스크롤은 항상 스크롤이 된다 | 확인 S3·S7 | `handlePan`, `ScrollMomentum`: 10pt 넘게 움직이면 phase(Began/Changed/Ended) 스크롤 |
| 9 | 스크롤 중 손을 튕기듯 뗌 | 관성 스크롤 | 앱 | 손 뗄 때 속도로 감속 곡선을 만들고 `kCGScrollWheelEventMomentumPhase`를 Begin(1) → Continue(2) 반복 → End(3)로 보낸다. 이때 ScrollPhase는 0이다. 다시 터치하면 즉시 Momentum End를 보낸다 | 가능 | 감속 곡선 값은 문서에 없다. iOS 감속률(약 0.998/ms)을 출발점으로 쓴다(추정) | 확인 S2(요약: 관성 한 손가락 스크롤), 곡선은 추정 | `ScrollMomentum`, `momentumDecayPerMillisecond`: iPad는 0.998/ms 감속, momentum Begin/Continue/End |
| 10 | 두 손가락 끌기(Sidecar 종전 방식) | 스크롤 | 앱 | #8·#9와 같다 | 가능 | 없음 | 확인 S11, 2차 S14 | `handlePan`(손가락 2개까지) |
| 11 | 맨 위에서 한 손가락으로 아래로 끌기(Safari·Mail·News·Podcasts·Calendar 등) | 당겨서 새로고침(`NSRefreshController`) | 앱 | #8과 같은 phase 스크롤로 위쪽 경계를 넘게 밀었다가 Ended를 보낸다 | 가능(추정) | 트랙패드에서도 동작하도록 macOS 27 전체에 추가되었다고 보도됐다. 정확한 발동 거리는 미확인이다 | 확인 S3, 2차 S15·S18 | `handlePan`: phase 스크롤이 위 경계를 넘었다가 Ended |
| 12 | 길게 누른 뒤 끌기, 일반 객체 | 끌기(객체 이동) | 앱 | `leftMouseDown`(시작점) → 대기 → `leftMouseDragged` 반복(최소 3px마다) → `leftMouseUp` | 가능 | 길게 누르기 대기 중에는 #6의 우클릭과 충돌한다. 대기 시간 안에 움직이기 시작하면 끌기로 판정한다. 근거가 없는 Sill 정책이다(추정) | 확인 S7 | `TouchHold`: 잡힌 뒤 8pt 움직이면 누른 자리에서 `leftDown` → 끌기 → `leftUp` |
| 13 | 길게 누른 뒤 끌기, 파일·슬라이드(Finder→다른 창, Keynote 간) | 끌어 놓기, 파일 이동·복사 | 앱·시스템 | #12와 같다. 놓기 전 대상 위에서 `leftMouseDragged`를 몇 번 더 보내야 수신 측이 반응한다 | 가능 | 끌기 중 ⌥·⇧는 #37처럼 flag로 붙인다 | 확인 S7, 2차 S16·S18 | `TouchHold`: 뗄 때 놓는 자리로 한 번 더 끈 뒤 `leftUp` |
| 14 | 한 손가락 끌기, 텍스트 | 텍스트 선택 | 앱 | `leftMouseDown` → `leftMouseDragged` → `leftMouseUp` | 근사 | Apple 문서는 "한 손가락으로 텍스트 선택이 된다"고만 쓴다(S6). 바로 끌면 스크롤인지 선택인지 규칙이 없다. Sill은 텍스트 위에서는 길게 누른 뒤 끌기를 선택으로 쓴다(추정) | 확인 S6, 세부는 미확인 | `TouchHold`: 텍스트 위에서도 길게 누른 뒤 끌기가 선택 |
| 15 | 탭, 텍스트 필드 | 삽입 커서 놓기 | 앱 | #1과 같다 | 가능 | 없음 | 확인 S4 | `handleTap` |
| 16 | 더블 탭, 단어 | 단어 선택 | 앱 | clickState=2 | 가능(추정) | 터치 동작은 문서에 없다. 포인터 동작을 쓴다 | 추정 | `TapSnap` |
| 17 | 텍스트 선택 핸들 끌기, 돋보기 | 문서 확인 못 함. `NSTextSelectionManager`가 "표준 텍스트 제스처"를 맡는다는 말만 있다 | 앱 | 핸들이 있다면 핸들 위치에서 ⇧+클릭이나 끌기로 범위를 바꾼다 | 불가/미확인 | 맥 쪽 핸들 UI가 있는지 확인하지 못했다. Sill이 iPad 쪽에 핸들을 직접 그리고 ⇧+클릭으로 바꿔 보내는 방식만 가능하다 | 확인 S3(API 이름만) | 해당 없음(불가) |
| 18 | 텍스트 입력란 탭 → 화면 키보드 | 문서 확인 못 함. Sidecar 사이드바에는 화면 키보드 표시 버튼이 있다 | 시스템(Sidecar) | 키보드 표시는 iPad(Sill) 쪽 UI다. 입력은 `CGEventKeyboardSetUnicodeString` 또는 키코드로 보낸다 | 근사 | 맥 본체의 자동 키보드 표시 여부는 미확인이다. Sill은 AX 포커스가 텍스트 역할로 바뀌면 iPad 키보드를 띄운다 | 확인 S11, 나머지 추정 | `TextFocusKeyboard`: 호스트가 `MacState`(종류 51)로 텍스트 포커스 들어옴·나감을 보내면 하드웨어 키보드가 없을 때 iPad 키보드가 자동으로 올라오고 내려간다. 사용자가 직접 내린 키보드는 같은 필드에 포커스가 있는 동안 다시 올리지 않는다. 호스트가 신호를 보내지 않으면(Host 256) Sill 키보드 버튼만 쓴다(`InputOverlayProxy`) |
| 19 | 두 손가락 핀치(벌리기·모으기) | 확대·축소(사진, 지도, Final Cut 타임라인, 웹) | 앱 | 공개 CGEvent로 magnify 제스처를 만들 수 없다. 비공개 방법은 `CGEventCreate` 후 type 29(gesture)와 비공개 필드(subtype, magnification)를 넣는 것이다. 공개 대체는 ⌘=/⌘- 키 또는 앱별 ⌘+스크롤이다 | 근사 | 순정 에뮬레이션은 트랙패드 magnify를 보낸다(S3). 이를 그대로 만드는 공개 API가 없다. 비공개 필드는 OS 업데이트 때 깨질 수 있다 | 확인 S3·S7, 비공개 방법은 추정 | `PadPinch`, `PinchKeys`, `MacMagnifier`: iPad 핀치는 늘 Mac으로 간다. 평소에는 앱 확대(magnify, 받지 못하는 Mac은 ⌘=/⌘-), Sill 메뉴의 돋보기를 켜면 Mac 손쉬운 사용 확대(⌥⌘8, 핀치는 ⌥⌘=/⌥⌘-) |
| 20 | 두 손가락 돌리기 | 선택 항목 회전 | 앱 | #19와 같다(rotate 비공개 필드). 공개 대체는 앱별 회전 단축키(예: 미리보기 ⌘R/⌘L) | 근사 | 공개 대체가 없는 앱이 많다 | 확인 S3·S7 | `PinchRouting`(`rotateStored`): 설정 ‘Mac에서 회전’을 켜면 rotate 제스처. 기본은 꺼짐(돌리기가 먼저 판정되면 두 손가락 스크롤이 되지 않음) |
| 21 | 두 손가락 더블 탭(트랙패드 스마트 확대) | 스마트 확대 | 앱 | `smartMagnify`도 gesture 이벤트라 공개 경로가 없다. 대체는 ⌘= | 근사 | HIG는 터치 더블 탭을 "확대/열기"로 적는다. 두 손가락 더블 탭의 터치 동작은 미확인이다 | 확인 S5(smartMagnify를 시스템 제스처로 언급), 세부 추정 | `SmartZoom`, `handleTwoFingerDoubleTap`: 핀치를 받는 Mac은 magnify 두 배·되돌리기, 아니면 ⌘=/⌘- |
| 22 | 세 손가락 위로 쓸기(일부 보도는 네 손가락) | Mission Control | 시스템 | ⌃↑(키코드 126 + control flag). 사용자가 단축키를 바꾸지 않았는지 확인한다 | 근사 | 결과는 같다. 손가락을 따라가는 중간 애니메이션은 없다 | 2차 S13(세 손가락)·S15(세 손가락)·S16(네 손가락) — 출처 충돌, 트랙패드 설정을 따를 것으로 추정 | `FingerMap`, `GestureChords`: 네 손가락 위로 쓸기 → Mission Control (iPad에서는 네 손가락: 세 손가락은 iPadOS 생산성 제스처를 따라 편집에 쓴다. macOS 트랙패드 설정의 ‘네 손가락’ 배치와 같다) |
| 23 | 세 손가락 아래로 쓸기(일부는 네 손가락) | 앱 Exposé | 시스템 | ⌃↓ | 근사 | #22와 같다 | 2차 S13·S16 | `FingerMap`, `GestureChords`: 네 손가락 아래로 쓸기 (iPad에서는 네 손가락: 세 손가락은 iPadOS 생산성 제스처를 따라 편집에 쓴다. macOS 트랙패드 설정의 ‘네 손가락’ 배치와 같다) |
| 24 | 세 손가락 좌우 쓸기 | Spaces·전체 화면 앱 전환 | 시스템 | ⌃← / ⌃→ | 근사 | 손가락을 따라 화면이 미끄러지는 효과가 없다 | 2차 S13·S15·S16 | `FingerMap`, `GestureChords`: 네 손가락 좌우 쓸기 (iPad에서는 네 손가락: 세 손가락은 iPadOS 생산성 제스처를 따라 편집에 쓴다. macOS 트랙패드 설정의 ‘네 손가락’ 배치와 같다) |
| 25 | 엄지+세 손가락 모으기 | 앱(Apps, 예전 Launchpad) 표시 | 시스템 | 기본 키 단축키가 없다. 호스트 쪽에서 앱 실행 명령으로 대신한다(CGEvent 아님). F4 계열 시스템 키는 `NX_SYSDEFINED` 이벤트라 CGEvent 키로 보장되지 않는다 | 근사 | 공개 CGEvent 단축키가 없다 | 2차 S13, 트랙패드 기준 확인 S10 | `FingerMap`, `GestureChords`: 엄지+세 손가락(네 손가락)으로 오므리면 앱 |
| 26 | 엄지+세 손가락 벌리기 | 데스크탑 보기 | 시스템 | F11(설정된 데스크탑 보기 단축키). 키코드 103 | 근사 | 사용자 단축키 설정에 따라 다르다 | 2차 S13, 트랙패드 기준 확인 S10 | `FingerMap`, `GestureChords`: 엄지+세 손가락(네 손가락) 벌리기는 데스크탑 보기 |
| 27 | 화면 아래 가장자리에서 위로 쓸기 | 숨겨진 Dock 표시 | 시스템 | 커서를 화면 맨 아래로 옮기는 `mouseMoved` 연속 이벤트 | 가능 | Dock을 숨기지 않았으면 해당 없다 | 2차 S13·S17 | `DockScrub`: 아래 띠에 손가락을 대면 포인터가 그 자리로 가서 Dock이 뜬다 |
| 28 | 화면 위 가장자리에서 아래로 쓸기 | 숨겨진 메뉴 막대 표시(S13). 다른 보도는 Spotlight 또는 Siri라고 한다(S17) | 시스템 | 메뉴 막대: 커서를 맨 위로 옮기는 `mouseMoved`. Spotlight: ⌘Space | 근사 | 출처 충돌로 정확한 순정 동작이 미확인이다 | 2차 S13·S17 충돌 | `MacEdgeSwipe`, `swipedInFromEdge`: 위 32pt 띠에서 아래로 쓸면 포인터를 맨 위로 옮긴다 |
| 29 | 오른쪽 가장자리에서 안쪽으로 쓸기 | 알림 센터(어느 가장자리인지는 문서 미확인) | 시스템 | 기본 키 단축키가 없다. 🌐N은 fn flag 주입 신뢰성이 미확인이다. 대체: 메뉴 막대 시계를 클릭한다 | 근사 | 가장자리 위치와 키 경로 모두 미확인이다 | 2차 S13(가장자리 이름 없음), 트랙패드 두 손가락 오른쪽 가장자리는 확인 S10 | `MacEdgeSwipe`(`clock`): 오른쪽 32pt 띠에서 안쪽으로 쓸면 메뉴 막대 시계를 클릭 |
| 30 | 가장자리 쓸기(위치 미확인) | 제어 센터 | 시스템 | 메뉴 막대의 제어 센터 아이콘을 클릭한다. 🌐C는 #29와 같은 제약이 있다 | 근사 | 위치 미확인 | 2차 S13 | `MacEdgeSwipe`(`controlCenter`): 호스트가 Globe 키를 받는다고 알리면(`MacParity`의 `globeKey`) 위쪽 가장자리 오른쪽 4분의 1에서 아래로 쓸 때 🌐C(`InputEvent`의 `globe`)를 보낸다. 그렇지 않으면 위쪽 가장자리 전체가 메뉴 막대다(Host 256) |
| 31 | Dynamic Island 위 쓸기·탭 | Siri 호출, Spotlight, 라이브 활동 조작(AirDrop 수락, 음악 일시정지) | 시스템 | Sidecar 화면에는 Dynamic Island가 없다. Spotlight는 ⌘Space, Siri는 해당 없음 | 불가(해당 없음) | MacBook Pro 하드웨어 전용 | 2차 S13·S15·S17·S18 | 해당 없음 |
| 32 | 메뉴 막대 탭 | 메뉴 열기. 터치일 때 메뉴 행이 커지고 간격이 넓어진다 | 시스템 | 클릭으로 메뉴를 연다. 이후 항목 탭도 클릭으로 보낸다 | 근사 | 터치용 큰 메뉴는 터치 경로에서만 나온다. CGEvent는 포인터 크기 메뉴를 연다 | 2차 S13·S15·S16, 확인 S2(요약) | `handleTap` |
| 33 | 문맥 메뉴 항목 탭 | 터치일 때 큰 문맥 메뉴 | 시스템 | 클릭 | 근사 | #32와 같다 | 2차 S16 | `handleTap` |
| 34 | Dock 아이콘 탭 | 앱 실행·전환 | 시스템 | 클릭 | 가능 | 커서가 Dock을 지나가면 확대(magnification)가 켜진다. 순정 터치는 hover가 없어 확대되지 않을 것으로 추정한다 | 추정 | `handleTap`, `DockScrub` |
| 35 | Dock 아이콘 길게 누르기 | 아이콘 메뉴(27.2 베타의 길게 누르기 애니메이션) | 시스템 | `leftMouseDown`을 유지한 채 대기 → 메뉴가 뜨면 `leftMouseUp` | 가능 | 마우스로 길게 누르기도 같은 메뉴를 연다 | 2차 S20 | `DockScrub`(`holdPress`): Dock에서 0.5초 머물다 떼면 아이콘 메뉴(우클릭) |
| 36 | 창 신호등 버튼 탭 | 터치일 때 버튼이 커져 누르기 쉬워진 뒤 닫기·최소화·전체 화면 | 시스템 | 클릭 | 근사 | 확대는 터치 전용이다. 버튼이 작아 오탭이 날 수 있다. Sill이 AX 좌표로 버튼 중심에 맞춘다 | 2차 S15·S16·S17·S18 | `handleTap` |
| 37 | 녹색(전체 화면) 버튼 길게 누르기 | 타일 배치 메뉴. Sidecar 창이면 "Move Window Back to Mac" | 시스템 | `leftMouseDown` 유지 → 메뉴 표시 → 항목 위에서 `leftMouseUp` 또는 메뉴 클릭 | 가능 | 없음 | 확인 S11 | `handleLongPress`: 길게 누르면 포인터가 버튼 위에 머물러 macOS가 타일 메뉴를 띄운다(실기 확인 필요) |
| 38 | 제목 막대·툴바 빈 곳을 끌기 | 창 이동 | 시스템 | `leftMouseDown`(제목 막대) → `leftMouseDragged` → `leftMouseUp` | 가능 | 제목 막대에서 바로 끌 때 이동하는지, 길게 눌러야 하는지 미확인이다. Sill은 AX로 제목 막대를 판별해 바로 끌기로 보낸다(추정) | 추정 | `TitleBarDrag`: 호스트가 창 프레임을 알리면(`WindowFrame`) 제목 막대 위에 닿은 손가락이 10pt 넘게 움직일 때 기다림 없이 바로 끌기를 시작한다. 프레임이 없으면(Host 256) 길게 누른 뒤 끌기(`TouchHold`)로 옮긴다 |
| 39 | 창을 옆으로 빠르게 튕기기 | 창 타일 배치·화면 분할 | 시스템 | #38 끌기로 화면 가장자리까지 옮겨 놓는다(macOS 타일 기능). 대체: 메뉴 막대 "윈도우 > 이동 및 크기 조절" | 근사 | 튕기는 속도 기반 판정이 아니라 가장자리 머무름 기반이다 | 2차 S16·S17·S18 | `TouchHold`: 길게 누른 뒤 화면 가장자리로 끌어 놓는다 |
| 40 | 창 가장자리·모서리 끌기 | 창 크기 조절 | 시스템 | 가장자리 좌표에서 `leftMouseDown` → 끌기 → `leftMouseUp` | 가능 | 크기 조절 경계는 몇 px뿐이다. 순정은 터치 타깃을 넓힐 수 있다. Sill이 손가락 위치를 창 경계에 맞춰야 한다 | 추정(S6의 리사이즈 그립 예시 참고) | `TouchHold`: 길게 누른 뒤 가장자리 끌기 |
| 41 | 스테퍼·슬라이더·다이얼 탭 | 처음 탭에는 값이 안 바뀌고 터치용 크기로 펼쳐진다. 잠시 뒤 접힌다 | 앱 | 클릭·끌기로 바로 값을 바꾼다 | 근사 | 펼침은 터치 전용이다. CGEvent 탭은 즉시 값을 바꾼다 | 확인 S7·S2(요약)·S21(목차) | `handleTap`, `TouchHold` |
| 42 | hover로만 보이는 컨트롤 자리 탭(사이드바 머리글, 탭 닫기 버튼 등) | 컨트롤을 보여 주기만 하고 실행하지 않는다. 다시 탭해야 실행한다 | 앱 | 커서 이동(`mouseMoved`)으로 보이게 한 뒤 클릭 | 근사 | CGEvent는 hover와 클릭이 한 번에 일어나 첫 탭에 바로 실행될 수 있다 | 확인 S8 | `handleTap`: 포인터를 먼저 옮긴 뒤 클릭 |
| 43 | 체크박스 라벨 탭 | 체크 토글 | 앱 | 클릭 | 가능 | 없음 | 2차 S16 | `handleTap` |
| 44 | 두 손가락 좌우 쓸기(뒤로·앞으로) | 페이지 뒤로·앞으로. 터치에서 AppKit은 swipe를 자동 번역하지 않는다. 앱이 `isTouchSwipeNavigationEnabled` 설정을 보고 직접 처리한다 | 앱 | 가로 phase 스크롤(#8 방식, deltaX)로 `trackSwipeEvent`를 쓰는 앱(Safari 등)을 움직인다. 대체: ⌘[ / ⌘] | 근사 | 앱이 터치 swipe를 어떻게 정의했는지(손가락 수, 가장자리 시작 여부) 문서에 없다. 키 대체는 애니메이션이 없다 | 확인 S5 | `handlePan`: 두 손가락 가로 phase 스크롤 |
| 45 | 세 손가락 왼쪽 쓸기 / 오른쪽 쓸기(Sidecar) | 실행 취소 / 다시 실행 | 앱 | ⌘Z / ⇧⌘Z | 가능 | 없음 | 확인 S11(취소), 확인 S7(iPadOS 표), 2차 S14 | `FingerMap`, `handleThreeFingerDoubleTap`: 세 손가락 왼쪽 ⌘Z, 오른쪽 ⌘⇧Z, 두 번 탭 ⌘Z(iPadOS 생산성 제스처와 같다. 데스크탑 전환은 네 손가락) |
| 46 | 세 손가락 모으기 / 벌리기(Sidecar) | 복사 / 붙여넣기. 두 번 모으면 오려두기 | 앱 | ⌘C / ⌘V / ⌘X | 가능 | 없음 | 확인 S7·S11, 2차 S14 | `FingerMap`: 세 손가락 오므리기 ⌘C, 0.6초 안에 한 번 더 ⌘X, 벌리기 ⌘V. 세 손가락 한 번 탭의 편집 메뉴는 화면을 가리고 항목마다 손동작이 있어 두지 않는다 |
| 47 | Sidecar 사이드바 수정키 길게 누르기·더블 탭 | ⌘⌥⌃⇧를 누른 상태 유지·잠금 | 시스템(Sidecar) | 이후 모든 마우스·키 CGEvent에 해당 `CGEventFlags`를 붙인다 | 가능 | 없음 | 확인 S11 | `ModifierLock`: 세로 키 행의 수정키 눌러 고정·잠금 |
| 48 | 터치 끌기 중 ⇧·⌥(물리 키보드) | 끌기 동작에 수정키 적용(예: ⌥로 복제) | 앱 | `leftMouseDragged`·`leftMouseUp`에 flag를 붙인다 | 가능 | 없음 | 확인 S8, 2차 S13 | `pressesBegan`: 물리 키보드 수정키가 맥에서 눌린 채로 끌기에 붙는다 |
| 49 | Sidecar 사이드바: 메뉴 막대·Dock 보이기, 실행 취소, 키보드, 홈, 연결 해제 | 각 기능 | 시스템(Sidecar) | 메뉴 막대·Dock은 #27·#28 방식, 실행 취소는 ⌘Z, 키보드·홈·연결 해제는 Sill 자체 UI | 근사 | Sidecar 전용 UI다. Sill이 iPad 쪽에 같은 버튼을 만들어야 한다 | 확인 S11 | `TwoFingerMenuSwipe`: 두 손가락으로 위에서 내려 여는 Sill 메뉴 |
| 50 | Touch Bar(Sidecar 화면 위·아래) | Touch Bar 컨트롤 | 시스템(Sidecar) | 공개 API로 Touch Bar 내용을 읽거나 누를 수 없다 | 불가 | 비공개 경로만 있다 | 확인 S11 | 해당 없음(불가) |
| 51 | Apple Pencil 탭·끌기(Sidecar) | 클릭·끌기(스크롤 아님). 지원 앱은 Pencil 더블 탭 동작 | 앱 | 클릭·`leftMouseDragged`. 압력은 tablet 하위 이벤트 필드(`kCGTabletEventPointPressure`)로 근사 | 근사 | Pencil 더블 탭 사용자 동작은 공개 CGEvent가 없다 | 확인 S11 | `PenStrokes` |
| 52 | 세 손가락 이상 동시 터치(앱 안) | macOS 27.3부터 시스템이 시스템 제스처로 먼저 가져갈 수 있다. 앱은 `disablesDirectTouchSystemGestures`로 막는다 | 시스템 | 해당 없음. Sill은 3+손가락을 #22~#26 시스템 동작으로만 매핑한다 | 불가 | 단일 포인터 CGEvent로는 다중 접점을 앱에 전달할 수 없다 | 확인 S2·S6 | 해당 없음(불가) |
| 53 | 두 손가락으로 서로 다른 컨트롤 동시 조작(예: Logic 슬라이더 두 개) | 동시 조작(앱이 비배타로 설정한 경우) | 앱 | 없음 | 불가 | CGEvent 포인터는 하나다 | 확인 S2·S3·S5 | 해당 없음(불가) |
| 54 | 터치 전용 앱 기능(Logic 패드·건반, Pixelmator 그리기, Final Cut 범위 지정) | 터치 전용 recognizer로 처리 | 앱 | 앱이 마우스도 받으면 클릭·끌기로 비슷하게 된다 | 불가/근사 | `buttonMask=0`, `.direct` recognizer는 마우스 이벤트에 반응하지 않는다 | 확인 S2·S6, 2차 S18 | 해당 없음(불가) |
| 55 | 버튼을 눌렀다가 스크롤·핀치로 바뀜(스크롤 뷰 안) | 버튼 recognizer가 취소되고 스크롤로 바뀐다 | 앱 | Sill이 판정을 미룬다. 이동이 문턱(약 10pt, 추정)을 넘기 전에는 아무것도 보내지 않고, 넘으면 스크롤만 보낸다 | 가능 | 판정 지연 때문에 탭 반응이 약간 늦다 | 확인 S3·S6 | `TouchHold`(`verdict`, `moveSlop`): 10pt 전에는 보내지 않고, 넘으면 스크롤만 |
| 56 | 화면 탭으로 깨우기 | 동작하지 않는다(탭으로 깨우지 않음) | 시스템 | 보내지 않는다(Sill은 잠든 맥에 연결 자체가 어렵다) | 해당 없음 | — | 2차 S17 | 해당 없음 |
| 57 | 덮개 닫을 때 실수 터치 | 무시(손바닥 거부) | 시스템 | 해당 없음. Sill은 iPadOS 손바닥 거부에 맡긴다 | 해당 없음 | — | 2차 S17 | 해당 없음 |
| 58 | 터치 후 마우스·트랙패드 사용 | 터치용 요소(숨은 컨트롤, 탭 닫기 버튼 등)가 사라지고 표준 배치로 돌아간다 | 시스템·앱 | Sill 입력 자체가 마우스라 항상 포인터 상태다 | 해당 없음(구조적 차이) | 순정 "터치 모드"로 전환할 공개 방법이 없다 | 확인 S8, 2차 S16 | 해당 없음 |
| 59 | 터치 시 툴팁 | 터치는 툴팁을 띄우지 않는다 | 앱 | Sill이 손가락을 오래 대고 있으면 커서 hover 때문에 툴팁이 뜬다. 탭이 끝나면 커서를 원래 자리나 화면 구석으로 옮겨 줄인다 | 근사 | 커서를 숨기거나 hover를 끄는 공개 방법이 없다 | 확인 S2(요약)·S8 | 미구현(탭마다 커서를 옮기면 hover로 열린 하위 메뉴가 닫히고, 화면 구석이면 핫 코너가 켜진다) |
| 60 | (Sill 확장) iPad 아래 왼쪽·오른쪽 모서리에서 대각선 위로 쓸기 | 순정 macOS 터치에는 없다. iPadOS의 ‘모서리에서 손가락으로 쓸어넘기기’를 Mac 스크린샷으로 옮긴다 | 시스템 | 왼쪽 ⌘⇧3(모든 디스플레이를 각각 파일로), 오른쪽 ⌘⇧5(스크린샷 도구) | 근사 | 호스트가 `screenshot`을 알리면(`MacParity`) 왼쪽 모서리는 보고 있는 디스플레이 하나를 원본 해상도로 찍어 Mac 데스크탑에 저장하고 iPad로도 받는다(종류 52·53, `ScreenshotPending`). 알리지 않으면 ⌘⇧3을 그대로 보낸다. iPadOS 빠른 메모의 Mac 짝인 🌐Q는 오른쪽 모서리를 ⌘⇧5로 둔 채 아직 연결하지 않았다 | 2026-12-17 사용자 요청 | `CornerSwipe`(`requestScreenshot`): 60pt 모서리 정사각형에서 대각선(축 비율 0.5~2)으로 24pt 움직이면 스크린샷, 수평이면 Dock 쓸기(`DockScrub`) |

## 3. Sill 구현 공통 규칙(근거와 추정 구분)

- **판정 상태기**(추정, 순정 규칙 S3·S7 기반): 터치 시작 → (a) 손 뗄 때까지 이동 < 문턱이면 탭, (b) 대기 시간 전에 문턱 이상 이동하면 스크롤(스크롤 불가 영역이 AX로 확인되면 끌기), (c) 대기 시간이 지나도 이동이 없으면 길게 누르기. 이후 이동하면 끌기(#7·#12), 끝까지 이동이 없으면 우클릭(#6).
- **영역 판별**: `AXUIElementCopyElementAtPosition`으로 손가락 아래 역할(제목 막대, 스크롤 영역, 텍스트, Dock, 메뉴 막대)을 확인해 #8/#14/#38을 고른다(추정).
- **좌표**: 모든 down 앞에 `mouseMoved`(또는 `kCGEventMouseMoved`)로 커서를 옮긴다(S4가 게임에 쓰는 순서와 같다).
- **스크롤**: 반드시 continuous + phase(Began/Changed/Ended) + momentum(Begin/Continue/End)을 쓴다. phase가 없는 줄 단위 휠 이벤트는 관성, 고무줄 효과, 당겨서 새로고침, swipe 내비게이션을 일으키지 않는다(추정, 실기 확인 필요).
- **iPad 쪽 충돌**: Sill은 iPad 앱이라 iPadOS 시스템 제스처(아래 가장자리 홈, 오른쪽 위 제어 센터)가 먼저 가져간다. `preferredScreenEdgesDeferringSystemGestures`로 미루지 않으면 #27~#30의 가장자리 쓸기는 맥에 전달되지 않는다(추정). 그래서 Sill 메뉴가 숨어 있는 동안 iPad는 아래 가장자리(빌드 112)와 위 가장자리(빌드 117 이후)를 미룬다(`FullScreenPolicy.deferredEdges`). iPadOS의 홈·Dock·알림 센터·제어 센터는 두 번째 쓸기에 나온다.

## 4. 집계

- 전체 60행(#60은 Sill 확장). 가능 26("가능(추정)" 3행 포함), 근사 24, 불가 6(#31 해당 없음, #17 미확인, #54 일부 근사 포함), 해당 없음 3(#56·#57·#58).
- 가장 중요한 공백
  1. CGEvent는 마우스 경로다. 터치 전용 UI(큰 메뉴, 버튼·슬라이더 확장, 숨은 컨트롤 처리, 들어 올림 미리보기)와 `.direct` 전용 recognizer, 다중 동시 터치는 원리상 재현할 수 없다.
  2. 핀치·회전·스마트 확대는 공개 CGEvent가 없어 비공개 gesture 필드나 키 대체가 필요하다.
  3. 가장자리 쓸기(알림 센터, 제어 센터, 위 가장자리)와 3·4손가락 수는 Apple 1차 문서가 없고 2차 출처끼리 어긋난다. 실기 확인이 필요하다.
  4. 텍스트 선택 핸들, 키보드 자동 표시, 길게 누르기·관성 수치는 문서에 없다.

## 5. 출처

| 번호 | 출처 | 종류 |
|---|---|---|
| S1 | https://developer.apple.com/touch-on-mac/ (안내 페이지. 영상·문서 링크만 있음) | Apple 1차 |
| S2 | https://developer.apple.com/videos/play/tech-talks/111468/ "Bring Touch to your Mac app" (장 요약과 코드. 대본은 읽지 못함) | Apple 1차 |
| S3 | TN3212 "Adopting gesture recognizers for Sidecar touch support", https://developer.apple.com/documentation/technotes/tn3212-adopting-gesture-recognizers-for-sidecar-touch-support (2026-06-08) | Apple 1차 |
| S4 | TN3216 "Supporting touch input for games on macOS", https://developer.apple.com/documentation/technotes/tn3216-supporting-touch-input-for-games-on-macos (2026-10-28) | Apple 1차 |
| S5 | https://developer.apple.com/documentation/appkit/handling-appkit-gestures | Apple 1차 |
| S6 | https://developer.apple.com/documentation/appkit/adopting-gesture-recognizers-in-your-app | Apple 1차 |
| S7 | https://developer.apple.com/design/human-interface-guidelines/gestures (macOS 트랙패드·터치 디스플레이 표) | Apple 1차 |
| S8 | https://developer.apple.com/design/human-interface-guidelines/pointing-devices (숨은 컨트롤의 터치 지원) | Apple 1차 |
| S9 | https://developer.apple.com/documentation/bundleresources/information-property-list/nsistouchnative | Apple 1차 |
| S10 | https://support.apple.com/102482 "Use Multi-Touch gestures on Mac" | Apple 지원 |
| S11 | https://support.apple.com/en-us/102597 "Use an iPad as a second display for a Mac" (Sidecar) | Apple 지원 |
| S12 | https://www.apple.com/newsroom/2026/10/apple-unveils-groundbreaking-macbook-pro-with-proled-xdr-display/ (2026-10-28, 검색 결과로 내용 확인) | Apple 뉴스룸 |
| S13 | https://blakecrosley.com/blog/touch-on-mac-for-developers | 2차 |
| S14 | https://www.macrumors.com/2026/06/09/macos-27-brings-direct-touch-control-to-sidecar/ | 2차 |
| S15 | https://9to5mac.com/2026/10/31/macbook-pro-touch-optimizations-macos-27-golden-gate/ | 2차 |
| S16 | https://www.macworld.com/article/3276314/proled-xdr-macbook-pro-touch-lag-interface-gestures-fingerprints.html | 2차 |
| S17 | https://appleosophy.com/2026/10/31/top-10-tidbits-you-should-know-about-touch-on-macbook-pro-with-proled-xdr-display/ | 2차 |
| S18 | https://www.ithinkdiff.com/touch-on-macos-touchscreen-macbook-pro/ | 2차 |
| S19 | https://www.idownloadblog.com/2026/07/03/touch-controls-sidecar/ | 2차 |
| S20 | https://9to5mac.com/2026/10/05/macos-27-2-reveals-new-clues-about-apples-touchscreen-macbook-pro/ 와 https://iphoner.com/videos/macbook-pro-touchscreen-macos-27-gestures/ (검색 요약만 읽음) | 2차 |
| S21 | https://developer.apple.com/videos/play/tech-talks/111456/ "Design for touch on Mac" (장 목록만 읽음) | Apple 1차 |

읽지 못한 것: tech talk 두 편의 대본, AppleInsider 2026-10-28 기사(403), MacObserver(403). 대본을 확보하면 #14·#17·#18·#28~#30의 미확인 항목을 다시 확인한다.

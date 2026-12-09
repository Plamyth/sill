# Mac Dock 활성화 경로

기준 c6505c8fb280f820b6b17d79ac8cf41fe9eaa00b. 단일 writer는 이 워크트리만 편집한다. 부모가 계약·독립 검수·통합을 맡으며 progress.json은 편집하지 않는다.

데이터는 ActivateApplication(requestID UUID, bundleID String, generation String, videoEpoch UUID?, windowID UInt32?), ApplicationActivationResult(requestID UUID, status activated/refused/failed, note String?)이다. kind 227/228과 WindowList.appActivation=1, 양방향 4096 바이트 방향 제한을 사용한다. 광고가 없는 구형 Host에 launchApp 대체 요청을 보내지 않는다. kind 7은 보존한다.

선택 A는 coordinator 안에 요청 사전과 비동기 클로저를 모두 두는 것이다. 선택 B는 작은 MainActor 전용 ApplicationActivationController가 peer별 요청과 결과를 소유하고 coordinator가 현재 권한과 NSWorkspace 경계를 소유하는 것이다. B를 선택한다. 기존 Wire, SessionLock, SentryAdmission, PeerStreamSession을 재사용하고 새 라이브러리와 generic 실행 프레임워크는 추가하지 않는다.

연결별 최대 4096개 requestID tombstone과 동시 open 최대 4개를 보존한다. eviction/TTL은 없으며 용량 초과는 refused이다. disconnect 때만 제거하고 record identity로 이전 콜백을 폐기한다. 같은 ID·같은 payload는 재실행하지 않고 완료 결과를 재전송한다. 같은 ID·다른 payload는 refused이다.

공통 handle은 peer/legacy 분기 전에 새 요청을 처리한다. 처음과 비동기 완료 뒤 focus 직전에 current connection, ready, paired TLS, participation/incarnation, generation, UUID epoch, SessionLock.shared.unlocked(testHost:false), Sentry admission을 재검사한다. openApplication activates=false 뒤 NSRunningApplication.activate(options:[])의 Bool을 그대로 판정한다. activated는 해당 API가 true를 반환했다는 뜻이며 frontmost 관측·사람 수용을 뜻하지 않는다. open은 이미 시작된 OS 효과이므로 이후 거부가 앱 실행 자체의 취소를 뜻하지 않는다.

수용은 실패시험 → 전용 helper·실제품 coordinator 함수의 inert 검사 → 실제 loopback 거부 검사 → full Host SDK build → 이 작업만 커밋이다. OS focus/open, Host246 교체, 설치, UI·오디오·입력·공유 prefs 효과는 모두 0이어야 한다. 실제 설치·UI 수용은 false이다.

- [x] Blocking first steps: 기준·소유권·합의된 타입을 확인했다.
- [x] Independent workstreams: 부모가 계약/원장/독립 검수, 이 writer가 구현/격리 검사를 맡는다.
- [x] Shared mutable state: 전용 WT 이외 쓰기와 공유 Host/기기 조작을 금지한다.
- [x] Smallest safe decomposition: 하나의 요청 계약을 단일 writer가 구현한다.
- [x] 실패시험 및 구현
- [x] 필수 격리 검사 및 SDK
- [x] deslop/no-comments 자체 점검. 불필요 주석·새 의존성·실제 OS 시험 플래그·범위 밖 수정이 없다. 이 기록과 작업 파일만 커밋한다.
- [ ] 부모 독립 검수: 부모 담당, 여기서 대리 판정하지 않음

최신 범위는 상단 앱/창 선택도 같은 활성화 계약으로 처리한다. .desktop/.window는 현재 epoch, .none은 현재 generation과 stable idle만 허용한다. optional windowID는 현재 catalog의 exact bundle과 유일한 살아 있는 PID를 검증하고 기존 AX element/raise/makeKey를 호출한다. 이때 각 효과 사이 current와 창 식별을 재검사한다. .none의 별도 앱 열기 권한을 입력 이벤트 권한으로 재사용하지 않는다. activated는 activate Bool 및 지정한 경우 AX raise Bool 성공, makeKey 호출을 뜻하며 실제 frontmost/keyboard focus/시각 수용은 미검증이다.

Dock 실행점도 같은 후보의 1차 범위다. AppInfo.isRunning은 nil=unknown, false=관측 비실행, true=관측 실행이다. 생산 getter는 NSWorkspace의 nonterminated snapshot에서 실행 여부를 읽고 regular 앱만 미고정 목록에 추가한다. pure DockAppSnapshot은 Finder와 persistent-apps의 순서, bundle 중복 제거와 own/private 제외를 적용한다. launch/terminate observer는 창 유무와 관계없이 broadcastList를 직접 호출한다. 이 검사는 실제 Dock 전체·최근 앱·폴더·휴지통의 동일성이나 실제 prefs 읽기 수용을 주장하지 않는다.

기본 요청 기록 한도는 사용자 정정으로 연결당 4096개다. 검사는 같은 capacity 인자를 8로 줄여 포화/중복 회신을 확인한다. 기존 requestID는 한도와 무관하게 결과를 회신한다. 자동 재연결은 하지 않으며 한도 이후 새 ID만 명확히 거절한다. AppInfo 목록은 전체 Dock 동일성 수용 범위가 아니다.

## 소스 및 격리 검사 결과

일반 SillHostCore SDK 빌드와 -DPEER_STREAM_CONTRACT SDK 빌드는 각 scratch에서 exit 0이다. 실제 coordinator+loopback의 활성화 거부 및 두 peer의 source/epoch/selectionRevision 보존 검사가 통과했다. positive 경로는 제품 함수 원문과 실제 controller/SentryAdmission/SourceInputFence를 사용하되 workspace/권한/캡처를 가짜로 분리했다. stable idle, 정확한 창, foreign/사라진 창/중복 PID, callback 이후 연결·세대·epoch·잠금·Sentry 철회, AX 단계 사이 철회, open/activate/raise 실패와 중복·포화 검사가 통과했다. legacy 분기는 현재 nonsynthetic Host에서 independentStreamsEnabled가 항상 true이므로 순수 분기 검사이며 실제 legacy runtime 수용이 아니다.

Dock getter 및 launch/terminate observer는 생산 함수 원문을 fake workspace/preferences에 연결해 창 없는 앱 변경도 즉시 broadcast하는지 확인했다. 기존 프로토콜 회귀 검사와 OpenSSL 교차 검증도 exit 0이다. 새로운 생산 소스는 검사 뒤 동일 SHA-256임을 재확인했다.

초기 missing DTO 실패는 red.log에 보존했다. 검사 도구의 비교식 오인 regex와 fake Bundle enum의 생성 불가 오류를 수정했고 최종 전체 전용 검사는 통과했다. 해당 오류는 생산 코드 결함이나 SDK 실패가 아니다. 중간 도구 출력에서 전사한 실패 이력은 failure-history.json이며 최종 통과 로그와 구분한다.

근거 디렉터리는 /Volumes/BT-Workspace/Development-Outputs/CCR-Vision/dock-activate-preserve-20261209이다. verification.json은 정확한 소스·검사 SHA와 일반/계약 SDK, loopback, 순수 검사, 실제 효과 0과 남은 미수용을 연결한다. 실행·focus·AX·설치·Host 재시작·공유 prefs 읽기/쓰기 효과는 0이다. 실제 paired TLS 활성화·frontmost·입력 초점·시각/기기 수용은 false이며 부모의 독립 검수·PR·통합은 별도다.

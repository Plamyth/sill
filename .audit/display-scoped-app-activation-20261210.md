# 선택한 모니터 안에서 앱·창 활성화

기준 Host d9917976c1ea5d8688f84024ed04308675ba0a0f. 통합 책임자01a13005-ff61-7780-b0e8-6dc171de1c9d, iPad 원담당01a13ace-e372-7ed1-9946-149df37ee1c3. 현재 Host246·사용자 원격·화면·음성·키·권한은 변경하지 않는다.

## 형태와 선택

A. kind227/228 기존 DTO에 optional displayID/인벤토리 쌍과 별도 capability를 추가하고 기존 request controller의 dedupe/deadline/current guard를 재사용한다.
B. 새 kind와 별도 request controller를 만든다.
A를 선택한다. 상태·취소·요청 ID의 권위를 중복하지 않는다. 새 capability 없는 Host에 scoped 필드를 보내면 기존 Host가 이를 무시하므로 소비자는 반드시 새 광고를 요구한다.

ActivateApplication.displayID:UInt32? / displayInventoryID:UUID? 쌍, 둘nil은 일반 활성화. partial은 decode에서 거절한다. WindowList.displayScopedAppActivation:Int?==1. 기존 rawValue/4096payload/방향 제한 유지. scoped는 현재 desktop peer·generation·epoch·activeDisplayID·inventory와 잠금/신뢰/Sentry/current connection 대조가 필수다. .none/window scoped를 일반 요청으로 강등하지 않는다.

기존 target-display 창은 이동 없이 활성화, 정확 windowID가 다른 화면이면 실패. 실행중인 앱에 다른 화면 창만 있으면 범용 reopen으로 기존창을 불러오지 않는다. 미실행 앱의 새 창만 현재 PID/창 집합으로 식별해 대상 모니터 내 AX 배치와 frame·초점 readback을 확인한다. 일반 앱의 새 창 생성 성공을 보장하지 않으며 창 없음/응답없음/위치불가/범위변경은 정확한 실패다. 기존 창 이동·복제·소스전환·권한요청/우회 없음. bounds 좌표/ID는 현재 inventory에만 결합한다. 전체 peer capture/input/audio 상태 보존.

## 실행 목록

- [x] Trace the affected subsystem.
- [x] architect for the shape.
- [x] Blocking first steps: exact remote Host ref, 기존227/228/deadline/peer scope/AX helper 확인.
- [x] Independent workstreams: 단일 Host 구현 writer; 부모는 계약·공개 API·통합/원장/독립검수 담당. iPad client는 별도 원담당 WT.
- [x] Shared mutable state: 소스 WT를 분리, 현재 Host/GUI/기기/미디어 쓰기0. 통합만 단일 부모.
- [x] Smallest safe decomposition: wire/peer gate/native AX/controller tests가 한 기능이므로 한 writer가 소유.
- [x] Delegate code-writing with exact scope and named data shapes.
- [x] Verify on the matching surface: production DTO/peer gate/native adapter extraction/meaningful isolated states and normal macOS SDK build. 실제 AX 동작은 미검증.
- [ ] Small ordered commits, preserved source/evidence hashes.
- [ ] Independent no-comments/deslop review, real P1/P2 fix if any.
- [ ] Opening a PR and exact official source integration after review. Existing Host replacement deferred by current request.

## 종료 기준

같은 정확한 후보의 scoped DTO·peer 권한 gate·기존 대상창/새창 판별·AX frame readback·실패/late callback·다른 monitor/peer/source/audio 보존 검사가 통과하고 정상 SDK와 독립 검수 및 commit/ref/hash가 연결되면 source 단위를 닫는다. 이전 Host CI/fixture 실패는 기존 근거로 분리하며 전체 green 또는 실제 설치·실기 수용으로 표시하지 않는다.

## 단일 writer 구현과 검사 인계

- 기존 227/228·4096·방향·status 값과 일반 nil/nil 요청을 유지했다. displayID/displayInventoryID가 부분으로 주어지면 decode와 encode에서 모두 거부한다. 별도 displayScopedAppActivation=1은 물리 모니터 scoped 경로의 지원 광고이며 범용 새 창 생성 보장이 아니다. 광고 없는 Host에 scoped 필드를 보내지 않는 것은 소비자의 필수 계약이다.
- 현재 paired TLS/ready/incarnation·generation/epoch·desktop peer의 display와 inventory·pending selection/launch·Sentry/잠금·기하를 효과 직전과 비동기 뒤 대조한다. WindowCatalog가 판별한 물리 목록의 role=nil만 허용하고 UUID/이름/순서로 물리 여부를 추정하지 않는다. legacy·none·window·가상 role·다른 inventory/기하는 일반 경로로 강등하지 않는다.
- 같은 모니터 안의 기존 창만 이동 없이 우선한다. exact windowID는 대체하지 않는다. 기존 앱에 다른 모니터 창만 있거나 창이 없으면 reopen 없이 실패한다. 미실행 앱만 activates=false/createsNewApplicationInstance=false로 한 번 열고 새 PID·기존 창 집합을 대조한다. 새 창만 크기를 바꾸지 않고 배치하며 input:true의 unique AX match·live CG 소유와 AX frame·키보드 초점을 재조회한다. 위치·크기·초점을 증명하지 못하면 failed다. 실행 자체를 되돌리려고 앱을 종료하지 않는다.
- 실행 객체 포인터의 동일성은 쓰지 않는다. PID와 nonnil launchDate를 대조하고, 시작 식별이 불명확하면 미실행으로 취급하지 않는다. 기존 권한 preflight만 사용하고 permission request·AppleScript·private API를 추가하지 않았다.
- 컨트롤러의 latest Record identity는 모든 일반/scoped peer가 공유한다. admission을 통과한 새 요청만 교체하고 replay/conflict/capacity/inflight/권한 거절은 교체하지 않는다. 최신 실패·disconnect·만료 뒤 이전 요청은 되살아나지 않는다. 이는 공통 Mac 포커스의 단일 소유 정책이며 동시 키보드 포커스 지원이 아니다.
- 새 helper와 native adapter의 실제 생산 코드를 격리 검사한다. native fixture는 Workspace/SC/CG/AX와 권한 preflight를 가짜 구현으로 치환한다. 실제 WindowSizer AX 호출이나 앱 배치 성공을 주장하지 않는다. 실제 PeerStreamSession 및 synthetic coordinator loopback도 구분한다. 정상 SillHost SDK product 빌드는 실행하지 않고 컴파일/링크만 한다.
- 기존 Host CI 10개 suite·topology/workspace/audio fixture의 알려진 실패는 12/9 SOURCE_RESULT.md와 원래 근거를 연결하며 전체 검사를 반복하지 않는다. 본 변경의 source/SDK 통과를 전체 CI 또는 실기 수용으로 확대하지 않는다.
- 현재 Host246·iPad 두 peer·화면·포커스·오디오·설정·키·권한·설치 상태는 건드리지 않았다. 독립 검수·공식 게시·통합과 운영 교체는 부모 범위다. writer는 push/PR/merge/루트 원장 쓰기를 하지 않는다.

검사 명령과 종료 코드·로그 SHA·최종 commit/tree·소스 SHA는 `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/display-scoped-activation-20261210/worker/handoff.json`에 연결한다. 독립 검수와 실제 설치/AX·UI 수용은 인계 당시 미검증이다.

최종 영향 검사: 생산 helper83, 추출 native adapter11, 기존 일반 controller/coordinator·프로토콜 회귀, 실제 PeerStreamSession, synthetic loopback 및 정상/계약 SDK가 통과했다. DTO encode 대조 뒤에는 DTO/영향 빌드와 해당 후속 검사를 수행했고 변경 없는 전체 CI·workspace·audio suite는 반복하지 않았다. no-comments/deslop는 추가 설명 주석·불필요 conformances·객체포인터 동일성을 제거하는 자체 확인으로 수행했으며 부모의 독립 검수는 대기다.

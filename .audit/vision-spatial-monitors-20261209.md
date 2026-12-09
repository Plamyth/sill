# Vision 공간 다중 모니터 · 2026-12-09

목표: 서로 다른 Mac 물리 모니터를 각자의 연결·epoch·입력 범위를 가진 표준 공간 창으로 동시 표시한다. 실제 기기·Host·앱 실행/설치·키·설정·권한·입력·음성 조작은 하지 않는다.

기준: e977958ec04827351fb6eae2ae2122d27703f9a9, codex/vision-spatial-monitors-20261209. 단일 writer는 이 워크트리만 수정한다. 부모가 Host 계약·독립 검수·통합·단일 공간 패널 후보 분석을 소유한다.

Pstack Feature + architect, Ponytail full. 기존 WindowTarget, OpeningIntents, VisionAppSession, WindowLease, DisplaySelection, RemoteAudioAuthority를 재사용한다. ARENA/순정 Goal/추가 transport는 사용하지 않는다.

설계 비교: (A) typed target을 placement closure에서 읽거나 FIFO로 연결하는 방식은 공개 API에서 target이 없고 복원/동시 실행에 모호하므로 제외. (B) 기존 mac와 명시 방향 mac-left/right/above/below scene이 content factory를 공유하고, registry가 같은 Host의 유일한 primary anchor를 확인할 때만 상대 배치를 요청한다. B를 선택한다. 첫 창·복원·사용자 이동은 시스템이 결정한다. 정확한 미터 간격/3D 좌표 일치는 보장하지 않는다.

상태 소유: layout snapshot은 같은 catalog.inventory의 bounds와 target만 보유한다. registry는 target별 pending/open lease를 관리한다. 각 session은 자기 client만 정리한다. audio authority는 기존 단일 소유를 유지한다.

- [x] Blocking first steps: 기준/clean/기존 코드 및 출력 UUID 확인, 공개 SDK 계약 확인.
- [x] Independent workstreams: 부모 Host/검수/통합과 병렬. 이 writer는 Vision 코드 및 검사만 수행.
- [x] Shared mutable state: 실제 Host·기기·화면·음성에는 접근하지 않음. registry는 MainActor session에서만 갱신.
- [x] Smallest safe decomposition: Vision 단일 writer가 layout/registry/opener/session을 한 후보로 묶음. 새 에이전트/중복 transport 없음.
- [x] 구현: bounds 공통 DTO, 검증 layout, typed registry, 명시 방향 scene, 모두 열기, 개별 종료.
- [x] 검사: 생산 함수 격리 검사, 영향 display/workspace/audio/startup 회귀, XROS27 unsigned Release 및 generator membership.
- [ ] 인계: commit/clean/hash/로그, 부모 독립 검수와 통합 대기.

현재 미검증: 실물 Vision 공간 배치·시선·입력/키보드·음성·동시 Host 세션. 이번 범위는 소스/격리 검사/SDK/커밋이다.

## 구현·검증 결과

- Host 정본 86b4b9005f6c69c7db14e12f20b55928eea28061의 `Sources/StreamProtocol/DisplayBounds.swift`를 git show 정확 바이트로 수용했다. SHA-256 `bb837fda1bacab378bac71a0abaf0431a11c3f1ad8880cf4becb514df8c64fc0`. Switcher의 DisplayInfo hunk만 포팅했으며 파일 전체는 복사하지 않았다.
- layout은 같은 inventory의 CG bounds와 unique stable identity만 사용한다. normalizedRect는 영상 픽셀이 아닌 CG 배치 좌표를 전체 배치 영역에 정규화한 값이다. nil/invalid/겹침/미러/duplicate/대각 모호성은 자동 방향을 만들지 않는다. 이름·ID·목록 정렬은 위치 근거로 쓰지 않는다.
- mac/mac-left/mac-right/mac-above/mac-below는 동일 factory와 기존 workspace를 공유한다. 각 창은 기존 독립 client/epoch/입력/WindowLease를 재사용한다. 창 비율은 기존 VisionWindowAspect와 각 windowScene geometry 경로를 유지한다.
- registry는 stable target 중복·scene group 변경 중복·복원 중복을 막는다. OpeningIntents의 현재 launch/inventory/display scope도 검사한다. 닫기는 UUID만 받던 경로를 실제 VisionWindowLease로 변경하여 늦은 닫기와 입력 콜백을 거절한다. 일반 release도 자기 client.disconnect를 실행하여 lane이 deinit까지 남지 않도록 했다. 최초 아직 고정되지 않은 기본 창에서는 모두 열기를 실행하지 않는다.
- 배치 콜백은 MainActor registry를 읽지 않는다. `VisionMonitorPlacementDirectory`가 기존 NSLock 방식으로 값 스냅샷만 전달한다. WindowProxy는 콜백의 context에서만 사용한다. 유일한 mac proxy와 같은 Host 기준 창을 확인하지 못하면 기본 WindowPlacement를 반환한다. assumeIsolated/새 framework/transport/계정/키/전역 오디오 재구현은 없다.
- geometry 변경으로 기존 창을 다시 배치하지 않는다. 첫 창, 사용자 이동 및 복원은 시스템 우선이다. 네 방향은 초기 상대 위치 요청이며, 실제 간격·물리 모니터 크기의 미터 단위 일치·임의 world 좌표 재현은 지원/검증했다고 주장하지 않는다.
- 기존 전체 remote 세션 8개 한도는 유지된다. 창을 무제한으로 열 수 있다고 주장하지 않는다.

검증 출력의 UUID 확인된 기반 경로는 `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision`이며 아래 실제 producer 경로를 사용했다.
`/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/spatial-monitors-20261209/vision`

- 신규 실제 layout/registry/WindowTarget/selection/Pointer 및 추출된 session/opener 검사 73 통과. `spatial-acceptance/result.json`, `spatial-acceptance.log`. 입력은 각 모니터의 normalized .25/.5와 독립 epoch를 사용한다. 보조 종료/재열기, foreign Mac, stale opening, late close, off-main snapshot 및 단일 audio owner/ticket 유지 포함. I/O는 inert이며 실제 네트워크·오디오·기기 수용과 구분한다.
- 기존 display selection 생산 adapter/SessionLink 검사 250 통과. `display-final/result.json`. 이후 display selection/opener 계약 변경 없음.
- 기존 startup/reconnect 검사 184 통과. `startup-lease-final/result.json`. 기존 fixture의 ConfiguredCraftAction refresh/cancel 누락을 inert fixture에 보완했고 실제 release signature 변경을 소비했다. 이후 변경은 openingTargets의 unbound guard와 placement snapshot 전달이며 신규 검사에서 검증했다. startup가 추출하는 claim/release/start/reconnect 함수의 의미 변경 없음.
- 기존 audio intent/authority 모델 72 통과. `audio-regression-1/policy.log`. 전체 audio adapter fixture는 기준부터 ConfiguredCraftAction 및 관련 fixture 필드 누락으로 컴파일 실패한다. workspace fixture는 기준에서 제거된 audio-offer 상태 두 개에 대해 5개 기대값이 실패한다. 실패 생산 함수와 audio fixture가 base와 정확히 동일함을 `baseline-failure-equivalence.json`에 기록했다. 전체 base suite를 별도로 실행한 것은 아니므로 이를 base runtime 재현으로 확대하지 않는다. 이 두 suite는 전체 통과로 표시하지 않는다.
- 일반 SillVision, Release, XROS27, generic visionOS, unsigned 빌드 exit 0. `sdk-acceptance.log`. CODE_SIGNING_ALLOWED/REQUIRED=NO, per-command DEVELOPER_DIR만 사용했다. 전역 xcode-select·설치·앱 실행은 변경하지 않았다.
- generator 재실행 결정성 및 신규 layout/registry와 기존 ConfiguredCraftAction의 일반/격리 타깃 membership 각각 2개 확인. 기준 pbxproj에 빠져 있던 기존 Craft 파일도 generator 결과와 함께 반영했다.
- git diff --check 통과. 실제 Host/앱/기기/입력/음성/권한/키/preferences 조작 0. 사용자 착용 요청 0. 외부 업무 효과 0.

## 인계·남은 수용

작업/원담당/통합 책임자: Vision 단일 writer, 부모가 Host 계약·독립 검수·공식 통합 책임자.
원장/재사용한 자료·결정/재조사 차이: 본 파일, 기존 display-selection/startup/audio fixtures, 사용자 제공 공개 SDK 한계, Host canonical DTO. GUI·Host 실기 자료는 재수집하지 않았다.
소유 파일·브랜치·기기: codex/vision-spatial-monitors-20261209, 전용 WT만 수정, 기기 소유/조작 없음.
현재 단계: 구현/격리 검사/일반 unsigned SDK 빌드 통과. 독립 검수·공식 integration·서명·설치·실기 수용은 부모 단계이며 완료로 표시하지 않는다.
차단·필요 승인: 코드/격리 단계 차단 없음. 이번 범위는 실기/운영 Host 변경을 금지하므로 실물 시험을 수행하지 않았다.
다음 행동: 부모가 정확 커밋을 독립 검수하고 Host 86b4b900 DTO와 통합한다. 실제 첫 창/좌우상하/비율, 각 창 입력·동시 연결·개별 reconnect·오디오/통화 단일 소유의 사용자 폼팩터 수용은 별도 승인된 단계에서 이어간다.
공유 자원 반납: 공유 Host·기기·화면·음성 자원을 점유하지 않았다. 새 서비스/상주 감시/Goal 없음.

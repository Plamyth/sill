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

## 단일 fix writer 인계 · 검수 delta 1

기준 구현은 `8540ed2734f9aff2f0bd861136e44921dc85831a` / tree `244ff871bd569b9a816982e8cfabb0448c245337`, 원래 base e977은 보존한다. 이전 writer 종료와 단독 쓰기 권한은 사용자 인계에 따른다. 독립 보고서와 handoff는 읽기 전용으로 재사용하며 hash를 fix-review-1/preserved-evidence.json에 남긴다. root progress.json은 쓰지 않는다.

Pstack Feature fix + architect, Ponytail reuse. 구조 선택은 (A) 뒤늦은 observer에서 lease 종료/복구를 추가하는 대신 (B) 기존 순수 selection의 후보 값을 계산하고 typed registry가 승인한 후보만 생산 adapter에 적용한다. B는 source 전송 전에 중복을 거절하며 기존 창·선택·복구 상태와 registry 배타성을 함께 보존한다. nil identity 첫 화면은 현재 launch/inventory/display와 presented epoch를 확인한 pin만 수동 근거로 인정하고 재연결 identity는 만들지 않는다. registry contains/update는 명시 now의 TTL 경계를 공유한다. 닫힘 callback은 각 render의 let lease를 캡처한다.

- [x] Blocking first steps. 지정 worker, clean/head/tree, 기존 audit/handoff/Volta 보고서와 생산자→소비자→observer/opener/source/lifecycle 추적.
- [x] Independent workstreams. n/a: 단일 fix writer. 부모가 동일 reviewer의 최종 delta 검수를 소유하며 새 에이전트는 생성하지 않음.
- [x] Shared mutable state. 기존 registry만 단일 소유. 실제 Host/앱/기기/포커스/오디오/설정/키/권한 조작 없음.
- [x] Smallest safe decomposition. 세 결함과 render lease 전달이 같은 창 수명주기에 연결되어 한 후보로 수정. 새 feature/transport/RealityKit 없음.
- [x] 수정 전 생산 경로 실패 → 최소 fix → 영향 spatial/opener/display/실제 SessionLink/startup/lifecycle 검사.
- [x] normal XROS27 unsigned Release 증분 검사 및 변경 code/tests/generator membership hash 확인.
- [x] 소유 변경만 추가 fix commit, clean/full SHA·영수증·상속 실패·실기 미검증 인계. 최종 commit/tree/clean readback은 fix-review-1/handoff.json에 연결한다. PR/통합/설치와 최종 독립 검수는 부모 범위.

기존 Audio72 및 DisplayBounds SHA, workspace fixture5/audio adapter fixture의 baseline-equivalence 근거는 변화 없는 범위에 재사용하며 새 전체 통과로 표시하지 않는다.


### fix delta 실행 근거

- VISION-P2-001: `selectVisionDisplay`가 기존 순수 모델에서 후보를 만들고, `VisionAppSession`이 설치한 typed registry admission이 승인한 경우에만 후보를 적용한다. live 중복은 `.displayInUse`로 명시 거부하며 기존 target/token/복구·입력 차단 상태, 초안과 연결을 보존한다. 거부 전후 input-release callback·SessionLink 송신 수가 변하지 않음을 실제 adapter 검사로 확인했다. 성공한 retarget은 같은 registry를 전송 전에 갱신한다. revision observer의 실패를 lease 종료로 처리하지 않는다.
- VISION-P2-002: 첫 `.presented` epoch와 현 catalog의 source/generation/launch/inventory/display를 확인한 `pinPresentedWindowTarget`을 기존 pin에 연결했다. nil stable identity도 같은 범위의 manualWindowTarget과 일치해야 표시를 허용한다. geometry/role/stable identity가 모두 nil인 구형 Host 계약에서도 실제 pin→openingTargets→opener가 보조 표준 창을 연다. peer 교체 뒤 자동 복구 권한은 되살아나지 않는다. 인증된 Mac ID는 기존 client.session에서 공급하며 이름·번호 순서로 identity/geometry를 만들지 않는다.
- VISION-P2-003: registry `contains/update`에 typed `now`를 전달한다. t=2 예약의 t=16.999 배타성, t=17 정확 만료, 다른 live lease 보호, invalid clock 및 stale admission/late close 거부를 검사했다.
- 조건부 닫힘 위험: root의 동적 @State claimedLease를 제거했다. `if let lease` render가 만든 실제 `.onDisappear { session.release(lease) }` closure를 추출해 L1 종료→L2 claim→오래된 closure 실행 순서에서도 L2와 다른 session이 유지됨을 확인했다. 새 전역 오디오 cleanup은 없다. 실제 SwiftUI callback 역전이나 실기 동작을 관측했다는 뜻은 아니다.
- 수정 전 `pre-fix-repro`는 생산 observer/pin/registry 경로에서 `RESULT_ASSERTIONS 77 FAILURES 4`를 출력했다. 첫 baseline 시도는 테스트끼리 registry 예약을 공유해 nil 강제 해제 실패를 만들었으므로 확정 근거로 사용하지 않는다. 이후 테스트를 분리했다.
- 수정 후 `spatial-2`: `RESULT_ASSERTIONS 93 FAILURES 0`. 초기 추가 검사 중 순수 모델에 없는 외부 Mac 신뢰 판별 기대를 제거하고, 실제로 제공하는 nil Mac/epoch 경계와 기존 adapter의 인증 Mac 계약을 사용했다. 제품 출력에 맞춘 compile fixture 가짜 성공은 추가하지 않았다.
- `display-2`: 실제 adapter·SessionLink·실제 registry/geometry를 함께 컴파일하고 256개 통과. 첫 추가 runner 시도는 생성 파일을 compile input 목록에 빠뜨려 실패했으며 명시 source membership을 보완했다. 제품 source를 fixture에 맞추지 않았다.
- `startup-1`: 기존 실제 추출 start/claim/release/reconnect/lifecycle 184개 통과. 이 runner는 기존 inert fixture를 사용하므로 전체 native UI 수용으로 확대하지 않는다.
- `sdk-release-incremental.log`: 일반 SillVision / Release / generic visionOS / XROS 27.0 / unsigned 증분 빌드 exit 0. 기존 검증 DerivedData를 재사용했으며 새 로그·영수증은 fix-review-1에 둔다. 서명·설치·실행은 하지 않았다.
- 기존 Audio72와 DisplayBounds SHA, 상속 workspace fixture5/audio adapter fixture baseline-equivalence를 재사용한다. 정책 파일·generator·project exact bytes와 변경 제품 7개 파일의 일반/격리 두 Sources membership을 확인했다. source-validation.json에 해시를 남긴다.
- `git diff --check` 통과. 기존 독립 보고서/handoff/baseline 문서 SHA 보존. root progress.json 쓰기0, 새 agent0, ARENA0, Goal0, Host246/iPad 운영 연결/Vision앱·기기·포커스·입력·오디오·설정·키·권한·착용 요청0.

미검증은 기존과 동일하게 실제 Vision 창 배치/비율·시선/키보드·기기 입력·다중 Host 연결·가청 오디오와 callback 역전이다. source/격리/SDK 성공을 설치·기기 수용으로 표시하지 않는다. 최종 독립 delta 검수는 부모가 동일 reviewer에 전달하며 이 writer가 반복하거나 별도 장벽을 만들지 않는다.

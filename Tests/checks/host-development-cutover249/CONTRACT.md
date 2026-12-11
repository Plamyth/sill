# Host249 개발 후보 전환 계약

이 도구는 exact249 개발 후보를 현재 exact247에서 한 번 시험 전환하고 실패 시247으로 복구한다. 운영 승격이 아니다. 실행은 Root만 한다. `support5bf5d3918fd6dffbaa50443888700f7f1baa0025`의 도구·검사를 읽어 복제하고 전환 세대/정적 증거를 의미 단위로 결합했다. 이전247 slot·journal·구간·성공/원복 결과는 읽어 실행 권한으로 삼거나 재사용하지 않는다. 자식 worker/ARENA/Goal/새 서비스/의존성은 없다.

## 제품과 support의 분리

- 제품: clean packaging WT `/Users/ambrion/.codex/worktrees/host247-activation-failure-20261211/sill`, 공식 `2cd65bda1a58ff2c8243481ffb7806a8cea8e037` / tree `729d604c29fdd09967b95329113b1527f1fd534d` 고정. signed249 후보의 commit/tree를 support 커밋으로 바꾸지 않는다.
- Support: `/Users/ambrion/.codex/worktrees/host249-development-cutover-20261211/sill`, `codex/host249-development-cutover-20261211`의 별도 clean/published HEAD/tree/scriptSHA와 sourceguard receipt. 제품 branch로 먼저 합치지 않으며 게시/PR/통합은 Root 소유다.
- 실행 중 두 source의 HEAD/tree/clean과 sourceguard live verify를 별도로 대조한다. worker의 모의검사는 sourceguard나 loaded Core 실수용을 대신하지 않는다.

## 고정 정적 아티팩트

E=`/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host247-activation-failure-20261211/final249`.

- candidate249.json SHA `5896970e70753632c00528eeccae4a95694bc372ab5b60b1fe5d33b6db65b900`; 실제 nested `signature.CDHash`/`helperSignature.CDHash`와 top-level executable SHA를 소비한다. schema=`ccr.owner-host-candidate.v1`, build249, 원래 product source/path를 대조한다.
- main SHA `b7c7c5435bd3524fc5fe1aee1a171458625f4488b444bdeff409988ab7327e03`, CDHash `a9d69f5271648b3a65bc28c8b479da52277bf904`.
- helper SHA `1438149a8959b375ee28b3599e88f5ec619a3bbf2131588b2d75835d8fdc7e38`, CDHash `267031d70be5079a06fd2aa59d7a805f6530e909`. 두 세대에서 실제 같은 helper임을 각 immutable inventory로 대조한다.
- candidate249-inventory.json SHA `eef0242328925011d77530910f29dbf84d438e57152b618643d1be84c73e168c`, canonical inventory digest `387b6790cd7d5ac1d456e14145d887a86b12eb7a4281497c2d0e2bf2f9151438`.
- 원복은 `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host247-pr119-signed-20261210/candidate247.app`만. main CDHash `55723468c8cdd6ecdccdd28da528f8817a8f7da6`, 원복 제품 source18a/treecd715…이며 새 제품2cd와 다르다.
- 새 rollback247-readback.json SHA `40ea77b4739675e0e3f0eb8333a34b6a8cb74297706c62e78ae020e79658a6fa`, schema=`ccr.host247-rollback-readback.v1`; build/source/path/두 서명/전체 inventory 동일/readonly 검증과 `runtimeRollbackVerified=false`를 대조한다.
- rollback247-inventory.json SHA `34e34495cdf366bfdd6ad3862133a075f9928770d73df5ee8dafda949b914b84`, digest `8d32b0c6efed85d1247c998dd4a37dbfd5102a4586c5d022e07d66dac35631fb`.

옛 rollback-and-cutover-conditions.json은246→247의 다른 계약이므로 새 증거로 rename하지 않았다. 이번 정적 증거는 위 네 원문 파일이다. 실행 조건은 아래 fresh249 proof로 별도 요구한다. candidate receipt의 currentCorePinCompatible=false는 패키징 당시 관측이며 향후 fresh loaded proof를 대체하지 않는다. 정적 원복 파일은 런타임 원복 성공 증거가 아니다.

## Root가 제공할 새 구간과 실제 증거

`--slot FILE --slot-sha256 SHA`는 새 `ccr.host249-development-slot.v1` / host249- slot만 받는다. granted + development-inplace-test, timezone 포함 시작/만료, 최대600초·90초 초과 잔여, 같은 Root/Core/iPad 세 owner와 current userDecisionRef/비어 있지 않은 문자열 confirmationRef를 요구한다. owner ID와 메시지 참조의 실제 사전 대조는 Root의 코드 밖 신뢰 입력 경계다. 도구가 승인을 발행하거나 참조를 인증하지 않는다.

`productSource`, `supportSource`는 각각 repo/commit/tree/receipt(path+SHA)를 갖고 support에는 branch/scriptSHA가 있다. `candidate`는 위 정확 path/네 핀/inventory digest, `current247`은 현재 실제 PID/PPID/executable/started+old mainCDHash/inventory, `rollback247`은 고정 원복 path/mainCDHash/inventory다. 옛PID를 현재로 가정하지 않는다.

`CoreReadbackReceipt`는 새 `ccr.core-loaded249-slot-readback.v1`: slot/time/observedAtKST/ownerThread/recipientThread/confirmationRef, scope=operating-core, 실제 운영 obsidianProcess와 rendererProcess identity, enabled=true/leafCount1, actualOfficialCLIReadOnly=true/loadedVerifierConfirmed=true, CoreCommit/Tree 및 mainSHA/verifierSHA/runtimeSourceFingerprint를 요구한다. activeVerifierPins=249, rollbackVerifierPins=247. run은 공식 CLI eval의 동일 renderer 실제 closure `p.commandGateway.provider.diagnostic()`와 fingerprint/moduleSHA/helperSHA/helperCDHash/acceptedHostCodeDirectoryHashes를 재대조한다. 두 정확 CDHash 모두 필수이며 기존248 등 추가 pin만으로 거부하지 않는다. 격리 Core/디스크 파일만 새 모듈/옛 proof 재포장은 불가다. 지금 새 loaded249 proof가 없으므로 실행 가능으로 표시하지 않는다. 현재247 운영 baseline verifier SHA `4add9c68b44bfff44bfe28da179f93847a28594a3e045273a3ecfa9035ab3678`를 새249 loaded proof로 재포장하면 거부한다. 옛0715는 원형 이력일 뿐 이번 baseline이 아니다. Core 변경은 이 도구의 범위가 아니다.

새 `ccr.host249-preservation.v1`과 `ccr.host249-recovery.v1`는 같은 slot/owner/구간 및120초 이내 관측이다. legacy known 분기는 기존 관측 true들을 그대로 요구한다. live binding 미확인 분기는 mediaDisposition=authorized-exact-host-shutdown/liveBindingObservation=unavailable/mediaLeaseKnown=false와 실제 inputOwnerKnown bool, singleWriterConfirmed, exactHostShutdownPlanConfirmed, focus/remote/voice/pairing PreservationPlanConfirmed를 구분한다. 미래 보존 결과 true는 금지한다. baselineCaptured의 Core draft-voice-focus, Root settings-and-intent ref/hash/stateDigest를 대조한다. recovery는 실제 독립 복구 참조와 rollbackArtifactVerified를 요구한다.

durableIntent는 기존 고정 intent.json 경로의 SHA/desired 네 bool만 참조한다. credential/key 원문은 읽지 않는다. Native reader의 safe readonly/inode/UID/크기 보호, transportId 키 존재, 원본 raw SHA 및 canonical intent/owner/revision/generation/desired·나머지 보호 상태 비교를 유지한다. 첫 Host 효과 전 raw hash는 strict, 사후 동일 owner의 bindingRevision/transportId 정상 전진만 허용한다. outer state revision은 원형대로 strict다. 9개 preference raw hash를 기록하고 UI 캐시 remoteDevicesSeen 하나만 metadata로 제외하여 나머지8개를 strict 비교한다. 사용자의 변경을 덮거나 복원하지 않는다.

## 실행·보존·실패

기본 prepare는 commands/lock/앱 효과 없이 held를 출력한다. slot을 주어도 static 검증뿐이며 runEligible=false다. `--run`만 고정 APP 전역 flock을 최초 slot검증 전부터 완료/원복/정산 끝까지 유지한다. 이전247 도구와 같은 lock inode를 쓰며 TTL 강제 해제/삭제/새 nonce 우회가 없다. 새 host249- slot intent는 독점 생성하고 기존 intent를 지우거나 재실행하지 않는다.

strict deep codesign/DR/Team/bundle/전체inventory, staged 복사 검증/동일 볼륨 원자 rename, 정확PID·생성시각·sole relay, 정상 SIGTERM 요청과 부재 확인, fixed `/Applications/CCR Sill.app` 실행/ready를 유지한다. 실패 시 자기 inode/정확 process만247로 복구·재실행하고 strict readback한다. source/Core/보존을 효과 직전 재검증한다. stderr·효과 불명확·journal 쓰기 실패는 원 intent/후보/실패를 보존하고 reconciliation 처리한다. rollback 성공을 초기 사실로 승계하지 않는다.

기존 좁은 ps exit1/empty→fresh process list 부재 재확인 경합 처리를 유지한다. 명시 resume 옵션은 향후 새249 동일 slot의 검증된247 복구 및 정확 ps 실패·journal tail SHA·동일 owner/source/candidate·stage inode/whole inventory·fresh proof에만 적용한다. 이전247 slot/journal/schema/실행은 받지 않는다. 자동 재개·새 nonce·일반 실패 retry는 없다.

출력은 storage-route의 development-output/CCR-Vision base 아래 고정 host249-development-cutover-20261211. 실제 APP/flock/Host/Core/GUI/음성 조작은 Root만, worker 검사에서는 차단한다. 실기·재접속·가청입출력·whole product 수용은 별도 미검증이다. mode/productionEnabled/testAccepted/productionEligible/fullProductAccepted를 새로 승인하거나 변경하지 않으며 Journal의 fullProductAccepted는 기존처럼 false 관측 플래그만 유지한다.

## 검사와 반납

`python3 -B Tests/checks/host-development-cutover249/check.py STORAGE_ROUTED_OUTPUT`는 새 전환 조합의 fixture 검사다. Native subprocess/os.kill은 차단하고 temporary 앱/intent/lock만 사용한다. lock 경합만 별도 Python 자식의 임시 파일과 정상 stdin 종료로 검사한다. 고정 운영 APP lock과 실제 intent는 열지 않는다. 실제 정적 영수증·frozen 두 artifact의 읽기 대조는 별도 static-only 결과로 기록하며 runEligible=false다. 새 실물 slot/loaded Core proof는 worker가 만들지 않는다. 제품/게시/통합/실행은 Root 소유이며 소유3파일만 커밋해 반환한다.

# Host250 전환 지원 준비 계약

이 후보는 Root가 지정한 base c4cbf43d713a52807dbfc350ce35349e6f5322ee에서 새 지원 3파일만 작성한다. 기존249 제품·지원 파일과 실행 기록을 보존한다. 실제250 제품 기능은 Root의 다른 WT 소유다. 이 지원본의 작성·fixture 통과는 제품 검수·공식 통합·서명·설치·실기 수용이 아니다.

## 구조와 소유권

Pstack Feature/architect의 관련 절차와 Ponytail 기존 구조 재사용을 적용한다. 별도 설정 로더/런타임 import로249 도구를 호출하는 형태 대신, 검수된 상태기계를250 전용 파일에 보존하고 정확 신원 결합과 진입 차단만 변경했다. Root가 마지막 exact tuple과 전체 검수를 확정한다. 새 모델·Worker·ARENA·순정 Goal은 없다.

- 선행 조건은 미확정 핀 차단이며 fan-out 전에 적용한다.
- 제품 WindowList/Coordinator 수정과 이 지원3파일은 별도 WT·단일 writer로 병렬 진행한다.
- 실제 공유 APP/flock/intent/Core/음성은 이 지원 작업에서 점유하거나 변경하지 않는다.
- 지원3파일은 같은 상태기계·검사 계약에 결합되므로 작성자는 하나다. 독립 최종 검수는 Root에게 반환한다.

## 현재 기본 동작과 미확정 입력

EVIDENCE는 `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host250-global-window-focus-20261211/final250`, CANDIDATE는 그 아래 candidate250.app으로 Root가 확정했다. 경로 확정은 해당 파일의 생성·서명·검수 완료를 의미하지 않는다.

`CANDIDATE_INVENTORY`, `CANDIDATE_PINS.mainSHA256/mainCDHash`와 아래 두 `EVIDENCE_PINS`는 None이다. 총13개 구성 입력 중8개를 확정했고 미확정은5개다. 공식 제품 source는 Root가 전달한 d1c60d4af421281c60ab431e0c89495a679a315b/tree2f814e72e974d4a551a2734ca1af007fe53c7cb9로 기록한다. PRODUCT_REPO는 `/Users/ambrion/.codex/worktrees/host250-global-window-focus-20261211/sill`이다. OLD_CORE_VERIFIER는 Root가 전달한 Core 원담당의 현재249 기준 loaded 회신값 `af7e72bd53cb50ac333521f9eb52430775c41d8e958f5b2c7372f9beac3c2405`로 고정했다. 이 기준값은 새250 수용 증거가 아니며 같은 값으로 새 loaded proof를 구성하면 거절한다. 새Core main/fingerprint 및 fresh250/249 지원 proof는 아직 미확정이다. Root는 제품 검수·전체 Mac Release·paired-adapter 결합48 통과를 전달했으나 이 지원 작업에서 재실행하지 않았다. 서명 준비의 원격ref조회는 DNS 오류로 두 번 중단됐으며 후보 복사/서명/영수증은 부재라고 전달받았다. 현재 SourceGuard verify/원격 수용은 미완료이며 source 상수 기록을 이를 통과한 것으로 표시하지 않는다. 이 지원 작업은 원격재조회·네트워크설정·runtime전환을 수행하지 않는다. 현재 Core 보존제품 a29b69c/52e44b93/package dfb4e490…와 일반Core source도 혼합하지 않는다.

- candidate250.json
- candidate250-inventory.json

원복249 증거 pin은 실제 파일 바이트를 읽어 대조했다. rollback249-readback.json SHA c7a3058089ab84e935396b28964e900ac587bbc4ac7c49a9ae19f4ebe9757042, rollback249-inventory.json SHA eef0242328925011d77530910f29dbf84d438e57152b618643d1be84c73e168c다. inventory792항목의 canonical digest는387b6790cd7d5ac1d456e14145d887a86b12eb7a4281497c2d0e2bf2f9151438이며 schema/source/양쪽서명·전체inventory동일/runtimeRollbackVerified=false를 보존한다. 이 지원 작업은 strict 서명 명령이나 현재 프로세스 조회를 재실행하지 않았다.

`require_exact_configuration()`는 위13개 입력의 경로형식/핀형식을 먼저 검사하며 하나라도 미확정이면 `exact250-configuration-incomplete`와 missingPins를 반환한다. import 자체는 무효과다. CLI 기본/slot/run/resume, load_slot/validate_slot/static_artifacts/execute/_execute_locked는 같은 차단을 거친다. slot/영수증 읽기·APP lock·sourceguard·Native 명령 전에 거절한다. None을 문자열로 바꾸거나 환경변수/CLI로 핀을 주입해 우회하는 경로는 없다.

최초 CLI 결과는 exit2/status held/runEligible=false/effects0/nativeChecksRun=false다. 이0 판정은 구성 미확정 또는 후보-원복 alias를 효과 전에 거절한 경우에만 붙는다. 이후 실제 실행 실패를 effects0이라고 쓰지 않는다.

정확 핀이 후속 Root 검수에서 확정돼도 새 현재slot·운영 loaded proof·sourceguard·보존·복구 증거를 대신하지 않는다. 지원본에서 실제 preflight/run은 수행하지 않는다. 원래 flags의 static-validated는 runEligible=false로 유지된다.

## 제품250과 원복249

제품 source/commit/tree/main SHA/CDHash와 전체 inventory·영수증 파일 SHA는 아직 미확정이다. 제품 commit을 이 지원 commit으로 채우지 않는다. candidate250 receipt는 기존 `ccr.owner-host-candidate.v1`의 build250, top-level mainSHA256/helperSHA256 및 nested signature.CDHash/helperSignature.CDHash를 소비한다. source와 path, inventory를 함께 검사한다.

원복은 기존 최종249 아티팩트 `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host247-activation-failure-20261211/final249/candidate249.app`이다.

- source2cd65bda1a58ff2c8243481ffb7806a8cea8e037/tree729d604c29fdd09967b95329113b1527f1fd534d
- main SHA b7c7c5435bd3524fc5fe1aee1a171458625f4488b444bdeff409988ab7327e03
- main CDHash a9d69f5271648b3a65bc28c8b479da52277bf904
- canonical inventory digest387b6790cd7d5ac1d456e14145d887a86b12eb7a4281497c2d0e2bf2f9151438
- helper SHA1438149a8959b375ee28b3599e88f5ec619a3bbf2131588b2d75835d8fdc7e38/CDHash267031d70be5079a06fd2aa59d7a805f6530e909

main의 실제 바이트는 위 전체 inventory에 묶인다. Team ZPTXHJ866D, bundle com.ambrion.sillcanvas.mac, 지정 요구사항·runtime 서명·helper와 relay의 기존 보호를 유지한다. 원복 readback은 새 `ccr.host249-rollback-readback.v1`, actual/rollback path, installedBuild249, 위 원복 source, 양쪽서명·whole inventory 동일/readonly검증을 결합해야 하며 runtimeRollbackVerified=false다. 새 readback의 파일 SHA는 Root가 현재 설치본과 대조한 뒤 제공한다. 기존249 설치 성공은250→249 런타임 원복 성공이 아니다.

## 새 현재 구간과 운영 Core

새 `ccr.host250-development-slot.v1`와 host250- 접두사만 허용한다. current249는 실제PID/PPID/executable/started와249 CDHash/inventory, rollback249는 고정원복 path와 동일 신원이다. 새 ownerThread/CoreOwnerThread/iPadOwnerThread, userDecisionRef, 같은slot·현재결정에 결합된 confirmed/문자열 confirmationRef를 요구한다. 실제 owner/승인 참조의 사전 대조는 Root의 신뢰입력 경계이며 도구가 인증·승인을 생성하지 않는다.

최대600초 구간과 잔여90초 초과, 각 proof의120초 fresh 검사를 유지한다. CoreReadbackReceipt는 `ccr.core-loaded250-slot-readback.v1`이며 실제 operating-core/공식CLI/같은Obsidian·renderer identity/기능활성/고정leaf1/commit/tree/main/verifier SHA/fingerprint를 요구한다. Native.core는 같은 renderer의 실제 closure diagnostic moduleSHA256/helperSHA/CDHash/acceptedHostCodeDirectoryHashes를 디스크 및 fresh proof와 다시 대조한다. 250과 원복249는 모두 필수이며 기존 추가 pin만으로 거절하지 않는다. OLD_CORE_VERIFIER는 위 확정된 현재249 기준값이며 새250 지원이 확인된 verifierSHA/운영Core proof와 구분한다. 이 지원본은 Core 코드를 바꾸지 않는다.

productSource와 supportSource의 HEAD/tree/clean/live sourceguard를 각각 요구한다. support의 정확 scriptSHA/branch/WT와 실제 __file__도 대조한다.

## intent·음성·APP 보호

새 preservation/recovery schema는 각각 ccr.host250-preservation.v1/ccr.host250-recovery.v1이다. known-legacy 분기의 실제관측 조건을 유지한다. live binding 미관측은 authorized-exact-host-shutdown/liveBindingObservation unavailable/mediaLeaseKnown false와 단일writer·정확종료계획·각 보존계획을 요구하며 미래 PreservationVerified true는 거절한다. Core draft-voice-focus와 Root settings-and-intent baseline의 owner/slot/time/ref/SHA를 결합한다.

기존 intent.json의 safe readonly/inode/UID/mode/크기 검사, raw SHA·canonical intent·identity/revision/generation/desired, transportId 키 존재를 그대로 보존한다. 첫효과 전 raw strict, 이후 동일owner의 정상 bindingRevision/transport 전진만 허용하며 outer state와 나머지 보호필드는 strict다. 사용자 의도를 덮거나 복원하지 않는다. 9개 preference관측/remoteDevicesSeen 캐시만 제외/보호8개 strict도 유지한다.

고정 공유APP key는 기존 `/Users/ambrion/Library/Application Support/CCR Sill Updates/ccr-sill-app-cutover.lock` 그대로다. 실제 run일 때만 첫검증부터 완료/원복/실패정산까지 flock을 유지한다. 임의TTL해제/잠금삭제/새nonce우회는 없다. stage·원본 inode/전체inventory/서명, 정확PID·생성시각·sole relay, SIGTERM요청·부재재관측, 동일볼륨rename·고정APP 실행·readiness/실패시자기249원복을 유지한다. startup 성공은 cleanup·재접속·양쪽모니터·가청·제품수용 성공이 아니다.

이전247/249 slot·journal·stage·nonce·구간은 부활시키지 않는다. 남긴 resume표면도 새250 동일slot에서 검증된249원복·제한된ps실패·정확journal/tail·stage/inode·신선한owner/Core증거에만 해당한다. 이번 작업에서는 실제 resume를 수행하지 않는다.

## 검사·재사용·반환

기존249 ROOT-RESULT/worker-result/독립검수/99개 고유검사는 기존 output에서 보존하고 재사용한다. 기존실패98중fixture30/후속31 및 영향3의 이력도 바꾸지 않는다. 250 check.py는 기존 helper·선택한 경계 검사를 새모듈에 연결하고, 새구성held/세대·slot/운영loadeddualpin/실제nestedDTO·원복source/임시transaction·lateintent·flock을 검사한다. 기존 전체99개나 실제인코더/Host/GUI 시험을 반복하지 않는다.

`python3 -B Tests/checks/host-development-cutover250/check.py STORAGE_ROUTED_OUTPUT`만 임시fixture 검사로 사용한다. output은 storage-route development-output CCR-Vision의 검증된 base 아래 host250-development-cutover-20261211이다. runner는 native subprocess.run/Popen, Native.command, os.kill을 차단한다. 임시flock도 같은Python내 별도fd만 사용하며 자식프로세스를 만들지 않는다. 실제운영 APP lock/intent/설정/프로세스/서명/GUI/Keychain/오디오/공유원장 쓰기는0이다. 새검사 통과는 전체독립검수 또는 실제환경 수용이 아니다.

Root에 exact diff/3파일 SHA/미확정5입력/fixture실패와수정후로그를 반환한다. push/공식통합/실행은0으로 두며 최종exactpin입력뒤 Root가 검수·소스·서명상태를 확정한다.

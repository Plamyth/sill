# Host250 전환 지원 준비 계약

이 후보는 Root가 지정한 base c4cbf43d713a52807dbfc350ce35349e6f5322ee에서 새 지원 3파일만 작성한다. 기존249 제품·지원 파일과 실행 기록을 보존한다. 실제250 제품 기능은 Root의 다른 WT 소유다. 이 지원본의 작성·fixture 통과는 제품 검수·공식 통합·서명·설치·실기 수용이 아니다.

## 구조와 소유권

Pstack Feature/architect의 관련 절차와 Ponytail 기존 구조 재사용을 적용한다. 별도 설정 로더/런타임 import로249 도구를 호출하는 형태 대신, 검수된 상태기계를250 전용 파일에 보존하고 정확 신원 결합과 진입 차단만 변경했다. Root가 마지막 exact tuple과 전체 검수를 확정한다. 새 모델·Worker·ARENA·순정 Goal은 없다.

- 선행 조건은 미확정 핀 차단이며 fan-out 전에 적용한다.
- 제품 WindowList/Coordinator 수정과 이 지원3파일은 별도 WT·단일 writer로 병렬 진행한다.
- 실제 공유 APP/flock/intent/Core/음성은 이 지원 작업에서 점유하거나 변경하지 않는다.
- 지원3파일은 같은 상태기계·검사 계약에 결합되므로 작성자는 하나다. 독립 최종 검수는 Root에게 반환한다.

## 현재 기본 동작과 정확 고정 입력

Root가 확정한 EVIDENCE는 `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host250-global-window-focus-20261211/final250`, CANDIDATE는 그 아래 candidate250.app이다. PRODUCT_REPO는 `/Users/ambrion/.codex/worktrees/host250-global-window-focus-20261211/sill`이다.

- 제품 commit d1c60d4af421281c60ab431e0c89495a679a315b/tree2f814e72e974d4a551a2734ca1af007fe53c7cb9
- main SHA89c24244a6b8dd690d8fd30c1f90d08333a365a7102cd0d2927e3cc9258826a0/CDHash13fc26e7efea7b74453142362d1e0f84ea8bc85a
- canonical candidate inventory digest ec0b88e79a5b292d81c1e5985ec9512d2da86e454f4d171a07dfa45af61bfd4d, 792항목
- candidate250.json 파일 SHA d3979063368d13f41c89424229ac158e41dae8f2bafa0fe7610d081f1f6771c9
- candidate250-inventory.json 파일 SHA ab8534934ed10e24eb4e390bbc43db09a3023d183964ab8de2e821f9630cd234
- rollback249-readback.json 파일 SHA c7a3058089ab84e935396b28964e900ac587bbc4ac7c49a9ae19f4ebe9757042
- rollback249-inventory.json 파일 SHA eef0242328925011d77530910f29dbf84d438e57152b618643d1be84c73e168c

OLD_CORE_VERIFIER는 현재249 기준 loaded 회신값 `af7e72bd53cb50ac333521f9eb52430775c41d8e958f5b2c7372f9beac3c2405`다. 이는 새250 수용 증거가 아니며 같은 값으로 새 loaded proof를 구성하면 거절한다. 현재 Core 보존제품 a29b69c/52e44b93/package dfb4e490…와 일반Core source를 혼합하지 않는다. 새250을 허용하는 실제 Core main/fingerprint/fresh proof는 별도다.

고정 구성13개는 모두 채웠다. `require_exact_configuration()`의 경로형식/핀형식 검사와 원복 alias 거부는 그대로 유지한다. 누락·손상 핀의 fixture는 slot/영수증 읽기·APP lock·sourceguard·Native 명령 전에 exact250-configuration-incomplete로 거절한다. 환경변수/CLI로 pin을 주입하는 경로는 없다.

실제 CLI preflight/run을 실행하지 않고 Native를 차단한 fixture에서 기본 main([])만 확인한다. 이 기본 동작은 exit0/status held/reason fresh-jointSlot250-and-operating-loaded-core-proof-required/runEligible=false/effects0다. exit0을 전환 성공으로 표시하지 않는다. 구성 미확정/원복 alias 거절은 기존 exit2/effects0이며 효과 후 실패를 effects0이라고 쓰지 않는다. static-validated도 runEligible=false다.

Root는 코드 독립검수·Mac Release 완료를 전달했으며 서명 패키지 독립검수는 진행 중이다. 실제 후보 영수증의 installed/launched/actualPhysicalAccepted/wholeProductAccepted/productionEligible/currentCorePinCompatible=false를 보존한다. 핀 고정이나 fixture 통과가 실제 서명 명령 재검증·현재 Core 신뢰·support 검수/게시·현재 구간 승인을 대신하지 않는다. 이 support source는 아직 미검수/미게시로 actual cutover에 사용하지 않는다.

DNS 오류의 원래 두 실패는 보존한다. Root의 sourceguard-dns-recovered.json(SHA e5b5df30bd7efc3822b46680ab7289f8734a0654b09526b8b2b70e7b5410efa1)의 제품 commit/ok/remote_verification=target_live를 읽었으며 이 지원 작업에서 verify를 재실행하지 않았다. dns-git/git 원문 SHA7c72799eb47ea055a8624c2762b088aa2c78f9dbeb79806da3d55a778d86e70a도 읽기 대조했다. fresh DoH/환경값 전달·전역DNS/Tailscale/TLS/Git설정 변경은 하지 않았다. 제품 receipt가 support source의 live verify를 대신하지 않는다.

source-manifest250.json 파일 SHA afdbfab9fd2c6a626f3a091f384a92159b5ca102c97ff95b589b80065cbd635d와 signed Info의 canonical source manifest digest7dcbaa083e55d688c245d988fe92f67ff3e9412b9093398f6155d9efcae16086은 별개다. 두 값과 actual frozen main/helper SHA를 읽어 대조했으며 상품/후보 파일에는 쓰지 않았다.

## 제품250과 원복249

제품 source/commit/tree/main SHA/CDHash와 전체 inventory·영수증 파일 SHA는 위 정확 tuple에 고정했다. 제품 commit을 이 지원 commit으로 채우지 않는다. candidate250 receipt는 기존 `ccr.owner-host-candidate.v1`의 build250, top-level mainSHA256/helperSHA256 및 nested signature.CDHash/helperSignature.CDHash를 소비한다. source와 path, inventory를 함께 검사한다.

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

Root에 exact diff/3파일 SHA/고정구성13개/동적승인과검수의 미완료 경계/fixture실패와수정후로그를 반환한다. push/공식통합/실제preflight/run은0으로 두며 Root가 최종 support검수·게시·같은구간sourceguard/실제loadedCore와 보존·복구 증거를 확정한 뒤에만 실행을 판단한다.

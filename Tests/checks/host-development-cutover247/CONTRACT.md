# Host247 개발 후보 전환 계약 초안

목표는 exact 247 개발 후보의 개별 인플레이스 시험이다. 운영 승격이 아니며 등록부와 acceptance 상태를 쓰지 않는다. 실제 run은 Root만 수행한다. 이 초안은 새 slot 또는 loaded proof를 발행하거나 소유자 승인을 대신하지 않는다. 현재 loaded Core가 247 검증기가 아니므로 실행은 held다.

Pstack feature/architect 경로로 기존 apply246.py를 읽어 상태 전이를 재사용한다. Ponytail에 따라 Python 표준 라이브러리와 고정 macOS 명령만 사용한다. 일반 명령 실행/임의 앱 경로/보호 완화 옵션은 없다. ARENA와 순정 Goal은 사용하지 않는다.

설계 대안은 과거 도구 동적 import와 독립된 고정 247 도구였다. 과거 도구의 import 효과·옛 slot 재사용을 피하기 위해 후자를 택했다. 데이터는 fixed APP 생존 배타잠금 → slot → 검증된 증거 → 독점 intent → staged → stopped → replaced → ready 또는 restored/reconciliation-required다.

- 선행 단계: 원형/정확 후보 근거와 source를 읽고 필수 입력을 문서화한다.
- 독립 작업: 이 worker는 새 도구·무효과 검사만 작성한다. 독립 검수와 Core GUI는 Root/기존 owner가 맡는다.
- 공유 상태: 지금 공유 쓰기 없음. 실제 run에는 Root+Core+iPad가 확인한 단일 writer 구간만 허용한다.
- 최소 분해: 하나의 전환 상태기계이므로 단일 writer로 작성하며 자식 writer를 생성하지 않는다.

## Root가 발행해야 하는 새 증거

`--slot FILE --slot-sha256 SHA`는 파일 전체 바이트를 pin한다. JSON 중복 키/NaN은 거부한다. 형식은 `ccr.host247-development-slot.v1`이며 Root와 Core가 실제 형식을 확정한 후 독립 검수해야 한다. 모르는 필드는 true로 채우지 않는다.

필수 필드:

- `schema`, `slotID`(host247- 접두어, 안전 문자), `status="granted"`, `scope="development-inplace-test"`, `startsAt`, `expiresAt`: timezone 포함, 최대 10분, 실행 전 90초 이상 잔여. 옛246 slot 거부.
- `ownerThread`, `CoreOwnerThread`, `iPadOwnerThread`: Root가 코드 밖에서 실제 Root/Core/iPad 채팅 매핑을 확인하고 이 실행에 고정한 서로 다른 정확 ID. 도구는 비어 있지 않은 서로 다른 문자열과 증거 간 일치만 검사한다. `userDecisionRef`는 현재 실제 적용 결정의 비어 있지 않은 문자열 식별자다.
- `confirmations`: Root/Core/iPad 각각 `{ownerThread,slotID,userDecisionRef,confirmed:true,confirmationRef}`. confirmationRef는 비어 있지 않은 문자열만 허용한다. Root가 이 도구 호출 전에 기존 실제 메시지/영수증을 읽어 정확 owner ID, 현재 결정, 새 slot/시간, exact 후보와 확인 내용을 대조한 신뢰 입력이다. 도구는 참조를 조회·해결하거나 채팅 계정의 신원을 인증하지 않으며, 형식 통과나 confirmed:true를 실제 승인으로 보고해서는 안 된다. 도구가 참조를 발행하거나 임의 owner 문자열을 실제 소유자로 승인하지 않는다. 새로운 인증·승인 계층을 추가하지 않는다.
- `productSource`: `{repo,commit,tree,receipt:{path,sha256}}`. repo는 기존 clean packaging WT, commit18a/treecd715… 고정. sourceguard의 live verify 필수.
- `supportSource`: `{repo,commit,tree,branch,scriptSHA256,receipt:{path,sha256}}`. 이 support WT/브랜치의 별도 clean/published HEAD와 script 바이트, 별도 sourceguard receipt 필수. product commit으로 대체하지 않는다.
- `candidate`: `{path,mainSHA256,mainCDHash,helperSHA256,helperCDHash,inventorySHA256}`. 고정 candidate247.app 및 기존 candidate247.json과 전체 inventory에 일치.
- `current246`: `{pid,ppid,executable,started,inventorySHA256,mainCDHash}`. fixed 앱의 현재 실제 PID/시작시각이며 1136을 무조건 현 상태로 가정하지 않는다.
- `rollback246`: `{path,inventorySHA256,mainCDHash}`. 기존 검증된246 복구 앱.
- `CoreMainSHA256`, `CoreVerifierSHA256`, `CoreRuntimeSourceFingerprint`, `CoreCommit`, `CoreTree`, `CoreReadbackReceipt:{path,sha256}`. 파일 SHA만으로 loaded 확인을 대체하지 않는다.
- `preservationReceipt:{path,sha256}`, `recoveryReceipt:{path,sha256}`. 새 구간과 동일 owner/시각에 결합된 실제 관측.

Core readback는 기존246 형식을 최소 확장한 `ccr.core-loaded247-slot-readback.v1`이다. 기존 `slotID,ownerThread,recipientThread,startsAt,expiresAt,observedAtKST,runtimeSourceFingerprint,mainSHA256,verifierSHA256,CoreCommit,CoreTree,enabled:true,leafCount:1,actualOfficialCLIReadOnly:true`를 보존한다. `loadedVerifierConfirmed:true`, `activeVerifierPins`(247의 mainCDHash/helperSHA256/helperCDHash), `rollbackVerifierPins`(246 대응값), `confirmationRef`를 요구한다. `scope="operating-core"`, `obsidianProcess`와 `rendererProcess`의 `{pid,ppid,executable,started}`도 필수다. 실제 loaded 진단을 Core owner가 발행해야 한다. 공식 CLI 반환의 renderer PID와 실제 process ancestry를 동일 운영 Obsidian main PID/시작 식별에 대조한다. 격리 Core 증거는 거부한다. runtimeSourceFingerprint는 run 시 고정 공식 CLI의 읽기 eval 결과와 재대조한다. 같은 eval 응답에서 `p.commandGateway.provider.diagnostic()`의 실제 closure 진단도 읽는다. provider.runtimeSourceFingerprint를 같은 rendererPID의 loaded fingerprint/proof와 대조하고, verifier.moduleSHA256을 proof/설치 verifier SHA, helperSHA256/helperCodeDirectoryHash를 정확247·246 helper proof와 대조한다. acceptedHostCodeDirectoryHashes에는 정확247·246 두 핀이 모두 있어야 하며, 기존248 등 추가 핀의 존재나 순서 차이만으로 거부하지 않는다. 단일 hostCodeDirectoryHash=246만 있는 옛 진단·디스크만 새 모듈인 경우·진단 누락은 held다. 새 require/모듈 인스턴스로 loaded 진단을 대체하지 않는다. eval은 플러그인 재적재/설정/등록을 하지 않는다. 현재 CCR/Ego 변경 중단 지시 아래 이 선행검사가 거부되면 실제 장벽으로 남기며 Core 변경 또는 실행 가능 표시로 우회하지 않는다.

보존 영수증은 `ccr.host247-preservation.v1`, 복구 영수증은 `ccr.host247-recovery.v1`. 공통 `slotID,ownerThread,startsAt,expiresAt,observedAtKST`가 있어야 한다. 보존에는 `singleWriterConfirmed:true,mediaLeaseKnown:true,inputOwnerKnown:true,focusPreservationVerified:true,remotePreservationVerified:true,voicePreservationVerified:true,pairingPreservationVerified:true,stateDigest`가 필수다. 활성 media를 비활성이라고 가정하지 않는다. 이 값들은 실제 owner가 관측한 구간·의도 보존을 의미하며 키/초안/개인정보 원문을 넣지 않는다. 복구에는 `independentRecoveryVerified:true,recoveryRef,rollbackArtifactVerified:true`가 필수다. observation은 현재 구간 내 120초 이내여야 한다. 현재 알려진246 verifier SHA0715641a…는 새 schema로 감싸도 거부한다.

## 실행 경계와 근거

인자 없음은 prepare 설명만 출력하며, slot을 주면 static validate만 한다. 기본 경로는 subprocess/process/앱 호출과 파일 쓰기가 없다. `--run`의 execute()는 최초 slot/source/Core 검증 전, 고정 APP 자원용 `/Users/ambrion/Library/Application Support/CCR Sill Updates/ccr-sill-app-cutover.lock`에 프로세스 생존 fcntl.flock(LOCK_EX|LOCK_NB)을 획득한다. 완료·원복·실패 정산과 journal 쓰기가 끝나야 descriptor를 닫으며, 예상치 못한 프로세스 종료 때는 OS가 잠금만 반환한다. 서로 다른 slot/새 nonce도 같은 잠금을 사용하여 효과와 slot 검증 전에 app-resource-busy로 거부된다. TTL 강제 해제·잠금 파일 삭제/교체·임의 lock 경로 CLI 옵션은 없다. 잠금 파일 inode를 유지하고 기존 intent는 자동 제거·재시도하지 않는다. 중단된 intent/효과 불명확 상태는 Root가 실제 근거로 정산하기 전 새 nonce로 우회하지 않는다. `--run`만 sourceguard/live Core/서명/프로세스/설정을 현재 재검증하고 효과를 시도한다. slot 파일과 증거는 첫 효과 직전 재검증한다. intent는 slotID 하나로 독점 생성하며 기존 성공·실패·불명확 intent가 있으면 재실행하지 않는다. 출력은 storage-route가 돌려준 development-output/CCR-Vision/host247-development-cutover-20261211 아래만 사용한다. staging/backup은 fixed 앱과 같은 볼륨의 자기 slot 전용 CCR Sill Updates 하위다. 기존 후보는 이동하지 않고 복사한다.

strict deep codesign, designated requirement, 전체 파일 inventory와 source/build, 정확 PID+시작시각/직계 relay 검사를 한다. 설정/저널은 해시만 기록하고 쓰지 않는다. 새 앱은 fixed /Applications/CCR Sill.app만 배경 실행한다. 기존PID가 달라지거나 자식 정체성이 모호하면 다른 프로세스를 종료하지 않는다. 실패 시 자기 inode와 정확 process identity가 확인되는 범위만246으로 복구한다. receipt 쓰기 실패도 복구를 시도하며 intent/append journal/보존 후보를 남긴다. 설정 불일치는 원본 설정을 덮어서 숨기지 않고 reconciliation-required다. 원복 실패를 성공/수용으로 기록하지 않는다. SIGKILL·전원차단 뒤 자동 재시도/새 nonce 재발행은 하지 않는다.

readiness는 fixed host+정확 relay와 loopback17648 listener의 시작 준비 증거다. 전체 Host/Core 신뢰/원격 handshake/UI/실기 수용과는 다르다. 출력의 `fullProductAccepted`, `physicalAccepted`, `runtimeRollbackVerified`는 초기 false이며 rollback 실제 복구 검증 후에만 마지막 값을 true로 바꾼다. testAccepted/productionEligible/mode/productionEnabled/registry는 생성·변경하지 않는다.

재사용 원형 apply246 SHA d6a76b6a921a6fc4de411c7b02a2b019877f5cd96ce4677626db405a8032ac3a. 실제 과거246 영수증은 설명 근거이며 실행 권한이 아니다. candidate247.json SHA00cfb2a388da939db34756a0b4ba1fc1fb2d708378d803a7f83ecc601471553f, inventory JSON SHA34e34495cdf366bfdd6ad3862133a075f9928770d73df5ee8dafda949b914b84, rollback readback SHA6e59d322104188c9104a24cfa89a2c2d81153a81831d7a862b2160947fa39e3c를 재사용한다.

## 무효과 검사와 인계 상태

`PYTHONDONTWRITEBYTECODE=1 python3 Tests/checks/host-development-cutover247/check.py <storage-route 반환 출력 경로>`로 검사한다. native subprocess와 실제 signal은 전역 mock으로 차단하며 임시 앱 트리만 쓴다. `--findings`를 출력 경로 뒤에 붙이면 이번 finding의 영향검사와 필수 회귀만 실행한다. 배타잠금 검사는 같은 임시 lock 파일만 사용하는 별도 Python 프로세스를 띄워 실제 OS 잠금 경합·정상 종료 후 반환을 검사하고, 신호로 종료하지 않는다. 운영 APP 잠금이나 Host/Core는 열지 않는다. 기존 e01의30개 검사 로그/결과는 덮지 않고 재사용한다. stderr 원문은 저장하지 않고 프로그램 경로·종료 코드·해시 또는 timeout/효과 불명확을 기록한다. 현재 live sourceguard/새 slot/운영 loaded Core proof는 Root가 제공해야 하며 본 worker는 native 명령·GUI·실제 앱 전환을 실행하지 않는다. 최종 개발 후보 분류·독립 검수·게시·실행은 Root 및 BT 원담당의 범위다.

## 기존 출력 폴더의 storage-route 소비

실제 명령은 `storage-route path development-output --project CCR-Vision`으로 filename을 생략한다. 반환된 base가 정확한 `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision`의 실제 디렉터리이고 error 없는 development-output 응답일 때만 고정 `host247-development-cutover-20261211`을 결합한다. base·OUTPUT의 canonical path와 디렉터리 여부를 확인하고, 기존 OUTPUT과 증거는 유지한다. 종료0이어도 error/UUID 불일치 응답·path 누락/잘못된 타입·다른 base·symlink 경로는 intent/앱 효과 전에 거부한다. slot별 Journal의 exist_ok=False와 동일 실패 intent 재실행 거절은 변경하지 않는다. `--storage`는 이 소비 경로의 새 mock 회귀만 실행한다. 기존30/21 및 독립 검수 결과를 덮거나 전체 검사를 반복하지 않는다.

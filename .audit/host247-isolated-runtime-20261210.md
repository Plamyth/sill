# Host247 격리 프로세스 복구 adapter

제품 후보 18a607788de08d6195e094cbfc72e576fafb2143/tree cd715247815b07b2484b39304792b60fcbf658b5는 변경하지 않는다. 지원 도구 기준은 f7e91821408323acb17ba156270800acb95f802a다. 기존 파일 3-case와 정상247 encoder prototype은 재실행하지 않는다.

Pstack Feature/architect, Ponytail full을 적용한다. 추가 agent·ARENA·순정 Goal은 금지다. 독립 검수는 Root가 별도 수행하며 이 worker는 검수 전 clean source commit까지만 소유한다.

## 설계와 처리량

| 형태 | 상태 소유와 선택 |
| --- | --- |
| deploy/accept 별도 실행이 PID를 재수용 | 이전 PID·재사용·늦은 호출 위험 때문에 제외 |
| 단일 run이 세 child를 만들고 회수, check는 파일만 검증 | 채택. Invocation → owned ProcessGeneration → receipt |

- 선행 조건: exact receipt/package/전체 inventory/strict signature 및 prototype 해시 확인.
- 독립 작업: 해당 없음. 작은 adapter·그 lifecycle 검사는 한 writer가 직접 구현한다. 기존 등록/Core writer와 파일을 공유하지 않는다.
- 공유 상태: 운영 앱·PID는 읽기만 한다. scratch는 새 출력이며 generation마다 별도 하위 폴더다.
- 최소 분해: Python stdlib 제어기 하나와 기존 Security/proc 코드만 사용하는 Swift 관측 helper 하나. 제품·전역 도구 수정 없음.

## 소비 계약

`python3 Scripts/host-isolated-runtime.py run --out <storage-route development-output --project CCR-Vision의 path>/host247-isolated-runtime-20261210/runtime-candidate/runtime`

`python3 Scripts/host-isolated-runtime.py check --receipt <out>/runtime-receipt.json`

schema `ccr.host-isolated-runtime.v1`, scope `encoder-selftest`.
`invocation`: id, adapterPID, argv, sourceCommit, sourceTree, toolSHA256, sourceHashes, clean.
`generations`: generationID, build, pid, parentPID, executable, startSeconds, startMicroseconds, signature, readiness, termination, exitCode, pidAbsentAfterWait.
`processRecoveryVerified`는 246 시작→살아 있는247 실패 주입→새246 정상 종료의 제한된 복구만 뜻한다. `wholeHostRuntimeRollbackVerified`, `actualHostAccepted`, `physicalAccepted`, `testAccepted`, `productionEligible`은 항상 false다.

sandbox는 기존 prototype의 제한을 재사용한다. 네트워크, 사용자 파일 읽기·쓰기, 보안·defaults·WindowServer lookup, 다른 실행파일을 거부한다. HOME·환경·defaults·키 복사와 DYLD 주입은 없다. 단기 subprocess이며 listener/service/lease를 만들지 않는다.

프로세스 조작은 이번 Popen 객체가 만든 unreaped child만 허용한다. parent/birth/path/signature를 확인하고 지연 generation token은 거부한다. identity가 불명확하면 종료하지 않고 reconciliation을 남긴다. 운영 연결/GUI/오디오/키/권한/등록 변경은 허용하지 않는다.

Root progress.json은 이 worker가 쓰지 않는다. 중간 계약 전달은 native ancestor 메시지 경로가 차단되어 이 파일과 진행 보고에 남겼다.

## 자체 검사와 인계

- `PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s Tests/checks/host-isolated-runtime -v`: 17개 단위 검사. 잘못된 receipt/이전247, invalid bundle 정적 거부, encoder 무출력/생성 실패/watchdog, PID·부모·birth·path 불일치, stale token, timeout 재확인과 예외 정리, accept의 전체 Host/운영 수용 확대 거부를 포함한다.
- `/usr/bin/xcrun swiftc -typecheck Scripts/host-runtime-identity.swift`: 성공. helper API는 기존 ProviderPeerVerifier/RemoteScreenDemandIdentity/HostSentryPlatform에서 재사용하고 Security Context7 문서의 guest/dynamic validation 경로를 대조했다.
- `git diff --check`: 성공. 실제 `run`과 sandbox 부정 probe는 실행하지 않았다. 새 프로세스 서명·3세대 복구·부정 syscall의 실제 결과는 아직 미검증이다. 이를 단위 검사로 대체하지 않는다.
- Root의 2026-12-10 명시 지시에 따라 실제 실험은 exact source 동결·독립 검수 뒤 공식 등록 명령 deploy가 한 번 수행한다. 등록 writer는 별도 BT worktree이며 공통 소스 쓰기나 설치 도구 변경을 이 worker가 수행하지 않았다.
- 재실행은 기존 out을 거부한다. 실패 시 receipt/error/reconciliation을 보존하며 자동으로 다른 run ID/출력 경로를 만들지 않는다. SIGKILL/전원 손실 자동 복구·운영 Host/Core/원격·오디오 복원은 제공하지 않는다.

소스 SHA 고정 대상은 `Scripts/host-isolated-runtime.py`, `Scripts/host-runtime-identity.swift`, 재사용한 `Scripts/host-isolated-rollout.py` 세 개다. 제품18a와 지원 source commit/tree는 별개다. 최종 검수·push/PR/공식 merge·설치 여부는 Root가 판단한다. 이 문서의 자체 검사는 독립 검수 verdict가 아니다.

2026-12-10 Root가 등록 writer를 통해 확정한 배열은 deploy=`[/usr/bin/python3,program,run,--out,outputRoot/runtime]`, accept=`[/usr/bin/python3,program,check,--receipt,outputRoot/runtime/runtime-receipt.json]`이다. outputRoot는 위 `runtime-candidate`이며 등록 측이 소유한 기존 부모 디렉터리여야 한다. invocation은 등록 핀 전용이고 별도 runtimeManifest는 없다. adapter는 새 `runtime`만 만들며 기존 runtime을 덮어쓰지 않는다. 이전 suffix 없는 output은 파일 접근 전에 거부한다. 이 경로 조정 뒤에도 실제 run·프로세스 실험은 실행하지 않았다.


## 독립 검수 후 R1/R2 수정

f6cbfa33 독립 검수는 수기 영수증 수용 P1, 출력 부모 교체 P2, Mach probe 누락 P2를 지적했습니다. 과거 f6 검사 결과를 현재 안전 수용으로 재사용하지 않습니다.

Root가 Python R1/R2를 직접 수정했습니다. check는 고정 실행 출력과 현재 clean commit/tree·명령에 결합하고, helper/빌드 기록/보존 before-after/부정 검사/세대별 로그·프로파일의 필수 폐쇄 집합을 재검증합니다. 단순 파일 검사는 악의적인 전체 위조의 OS 실행 증명이 아니며, 공식 등록 deploy가 직접 관측한 adapter PID와 반환 receipt digest를 봉인해야 합니다. accept는 그 봉인과 같은 digest만 소비합니다.

출력은 부모·신규 디렉터리의 device/inode/uid/mode와 열린 fd에 결합합니다. 파일·디렉터리 생성은 dir_fd/O_NOFOLLOW/O_EXCL을 쓰고, 외부 도구 전후와 세대 실행 전후에 경계를 다시 확인합니다. 경계가 바뀌면 새 경로 쓰기를 거부하고 원본·unknown identity를 보존합니다.

기존 17개 검사와 새 6개 fault 검사가 통과했습니다. 수기 영수증의 필수 근거 누락/잘못된 source, 부모·세대 디렉터리 교체, symlink/기존 파일 덮기, 서비스 부재를 정책 거부로 해석하는 경계를 다뤘습니다. 실제 서명 프로세스 재실행과 운영 변경은 없습니다. R3 Swift는 별도 한 파일 writer 결과를 통합한 뒤 같은 독립 reviewer가 수정된 exact 소스를 재검수합니다.


## 실제 한 번 실행 뒤 보존 실패 근거 누락 수정

공식 등록 CLI와 설치된 adapter로 3세대 실행을 한 번 수행했습니다. 실제 negative9개가 모두 거부됐고 246·247·246의 정확 동적 서명, readiness, 종료·PID부재와 복구246 hardware150/software21 frames를 관측했습니다. 운영 환경 비교는 true였습니다. 그러나 sourceArtifactsUnchanged=false로 공식 deploy가 held 됐으며, 이 원래 receipt를 성공으로 바꾸지 않습니다.

후속 읽기에서 246의 전체 내용 digest와 inode/uid/gid/mode/size/mtime는 같고 720개 ctime만 달라졌습니다. 247은 metadata차이0입니다. 두 대표 파일의 provenance값은 실행 전 원복zip과 같았습니다. OS 원인 귀속은 확정하지 않습니다. 기존 코드는 preservation.json 쓰기 전 require가 실패해 before/after 원본을 잃었습니다. 이 후보는 strict 비교를 그대로 유지하고 실패 때도 두 snapshot을 먼저 기록하도록 순서만 바로잡습니다. 이 수정으로 원래 실제 시험이 수용된 것은 아닙니다.

등록·실행용244 source WT와 기존 failed output은 그대로 유지하며, 이 후보는 별도 소유 WT/branch에 둡니다. 실제 재실행·추가 nonce·registry 변경0. 변경 영향 검사25개 통과 후 독립 검수하며 다음 실제 실행 여부와 범위는 원래 담당 계보에서 같은 실패 의도의 조정으로 다룹니다.

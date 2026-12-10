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

`python3 Scripts/host-isolated-runtime.py run --out <storage-route development-output --project CCR-Vision의 path>/host247-isolated-runtime-20261210/runtime-candidate`

`python3 Scripts/host-isolated-runtime.py check --receipt <out>/runtime-receipt.json`

schema `ccr.host-isolated-runtime.v1`, scope `encoder-selftest`.
`invocation`: id, argv, sourceCommit, sourceTree, toolSHA256, sourceHashes.
`generations`: generationID, build, pid, parentPID, executable, startSeconds, startMicroseconds, signature, readiness, termination, exitCode, pidAbsentAfterWait.
`processRecoveryVerified`는 246 시작→살아 있는247 실패 주입→새246 정상 종료의 제한된 복구만 뜻한다. `wholeHostRuntimeRollbackVerified`, `actualHostAccepted`, `physicalAccepted`, `testAccepted`, `productionEligible`은 항상 false다.

sandbox는 기존 prototype의 제한을 재사용한다. 네트워크, 사용자 파일 읽기·쓰기, 보안·defaults·WindowServer lookup, 다른 실행파일을 거부한다. HOME·환경·defaults·키 복사와 DYLD 주입은 없다. 단기 subprocess이며 listener/service/lease를 만들지 않는다.

프로세스 조작은 이번 Popen 객체가 만든 unreaped child만 허용한다. parent/birth/path/signature를 확인하고 지연 generation token은 거부한다. identity가 불명확하면 종료하지 않고 reconciliation을 남긴다. 운영 연결/GUI/오디오/키/권한/등록 변경은 허용하지 않는다.

Root progress.json은 이 worker가 쓰지 않는다. 중간 계약 전달은 native ancestor 메시지 경로가 차단되어 이 파일과 진행 보고에 남겼다.

# Host252→251 전환 지원 계약

기준 `7146977d4b14e192dd642d35f0c01a2464b17935`의 251 지원 원형을 재사용한다. 변경 범위는 `Scripts/host-development-cutover252.py`, 같은 검사 폴더의 `check.py`, 이 문서 세 파일이다. 기존 251 지원 파일·제품·실행 증거를 수정하지 않는다. Pstack worker 경로와 Ponytail 최소 충분성 판단에 따라 세대·경로·정확 핀만 바꾼다. 범용화·새 프로토콜·등록기·새 Agent·ARENA·순정 Goal·Mac mini 작업은 없다.

## 고정 경로

- 지원 WT `/Users/ambrion/.codex/worktrees/host252-development-cutover-20261212/sill`
- 지원 branch `codex/host252-development-cutover-20261212`
- 제품 WT `/Users/ambrion/.codex/worktrees/host252-top-window-20261212/sill`
- EVIDENCE `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host251-dock-front-20261212/top-window252/final252`
- 후보는 EVIDENCE 아래 `candidate252.app`
- OUTPUT `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host252-development-cutover-20261212`
- 원복 `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host251-dock-front-20261212/final251/candidate251.app`

시작 시 clean 브랜치/HEAD와 sourceguard-base.json의 기준을 대조하고 실제 verify의 target_live를 확인했다. 새 지원 소스의 게시·sourceguard는 Root 담당이다. 이 작업은 제품 WT나 원격 ref에 쓰지 않는다.

## 정확 252 후보와 251 원복

252 제품 source는 `ccbd20293155ca3e9a88ad664daec1495b517178`, tree는 `e2c3e4529baa81e3f9611d39f53475151ddafaa5`다.

- main SHA `010f2bf9e6ff3a2acbbf6c9e66fb5e823d31632ee16bf826ec0093a1a354dd04`
- main CDHash `4ce7bb5f6a39dab1b48b5189931422feb1a36cf8`
- canonical inventory digest `97ecc493e1ef2221bb2cd87eb01bc35cd8ec8d61d6b2c0d8d08213580f3a325a`
- candidate252.json 파일 SHA `3600b696c2e076ddc3fc2f2bdb19e120d41d243f9b780e4bde09b161fa07581b`
- candidate252-inventory.json 파일 SHA `84237341f3a70b6a17b8dbd3da3613eff2d54951c303afaa9543c20c21b42731`

251 원복 source는 `abfde02de93749985d7c33872aa307d71880f1db`, tree는 `90bd65243f190347acf1ae6cdbdd05290f057c3e`다.

- main SHA `e9ec9d804ab023d73a9a42a546df83a069c1ae9d6b0fc6ff534f95d97af45c68`
- main CDHash `1344ca750601f666606ed7cb473858a01ab6e12d`
- canonical inventory digest `7137733f829791f47af9d6522544fcebe505ba0b4e38f563f83e536d680e13c7`
- EVIDENCE 아래 rollback251-readback.json 파일 SHA `b9f86f460a639eb0c56e0fd4ce9ac0d8dcb2e082cc131b5cddd3d5e79673f4ac`
- EVIDENCE 아래 rollback251-inventory.json 파일 SHA `1ec4743138f4c6b3d0d017fdb66d72f8d835ecf76285da6986c229c9c52e721c`

두 세대의 helper SHA는 `1438149a8959b375ee28b3599e88f5ec619a3bbf2131588b2d75835d8fdc7e38`, CDHash는 `267031d70be5079a06fd2aa59d7a805f6530e909`로 같다. Team `ZPTXHJ866D`, bundle `com.ambrion.sillcanvas.mac`, 지정 요구사항과 runtime 서명 검사는 원형을 유지한다. canonical digest와 파일 SHA는 별개다. nested signature.CDHash/helperSignature.CDHash 및 top-level 실행파일 SHA를 그대로 소비한다. 원복 readback의 runtimeRollbackVerified=false를 유지하며 과거 251 실행 성공을 252→251 원복 성공으로 바꾸지 않는다.

## 그대로 유지하는 보호

고정 `/Applications/CCR Sill.app`과 `CCR Sill Updates/ccr-sill-app-cutover.lock`을 유지한다. 실제 run의 첫 검증부터 완료·원복·실패 정산까지 잠그는 상태기계는 이름 세대 외 동일하다. 이 작업에서는 운영 APP lock을 열지 않는다.

ccr.host252-development-slot.v1/host252- 및 current251/rollback251만 사용한다. 같은 slot·현재 사용자 결정·Root/Core/iPad owner 확인을 요구한다. 기존 최대 600초, 잔여 90초 초과, proof 120초 freshness도 그대로다. ccr.core-loaded252-slot-readback.v1과 실제 운영 renderer/Obsidian PID·시작시각, closure diagnostic, 디스크 main/verifier SHA, fingerprint, 252+251 dual pin, helper를 대조한다. OLD_CORE_VERIFIER `9bdbe0f16d018b1428ee9d99e27a4905a5e56687bd97d45e65537dd6acff8c2c`는 현재 251 기준값이며 새 252 수용 증거가 아니다. 기존 추가 pin은 보존한다.

제품·지원 sourceguard/HEAD/tree/clean·scriptSHA 및 실제 경로 검사, 고정 storage-route 소비, baseline/미래 보존 계획 구분, 설정 9개 관측 중 캐시 외 8개 strict, intent 파일 안전 읽기·canonical identity·transportId 필수 키·동일 owner의 정상 metadata 전진 검사를 유지한다. 첫 효과 전 raw SHA는 strict다.

정상 SIGTERM 요청, 정확 PID/start/executable과 relay singleton, 종료 경쟁의 제한된 재조회, 같은 볼륨 rename, 자기 inode/process만 원복하고 불확실 실패를 정산하는 원형을 유지한다. 이전 slot/journal을 부활시키지 않는다. 제한된 resume도 새 252 동일 slot과 검증된 251 원복·정확 stage/journal·fresh 증거가 필요하다. startup은 cleanup·재접속·영상·입력·가청·제품 수용과 별개다.

## 검사와 반환

이전 251의 34 fixture 및 보호 AST 17개/정규화 함수 49개 근거를 재사용한다. 새 252 세대 fixture와 실제 signed static_artifacts 읽기만 검사한다. `python3 -B Tests/checks/host-development-cutover252/check.py STORAGE_ROUTED_OUTPUT`에서 subprocess.run/Popen, Native.command, os.kill을 차단한다. 임시 flock은 임시 fd만 사용한다. 후보·원복 전체 inventory와 signed main/helper·CodeResources 및 영수증 SHA의 읽기 전후 불변을 확인한다. codesign 명령을 새로 호출하지 않으며 strict 서명 판정은 Root의 서명 영수증에서 읽은 값과 구분한다.

기본 main은 exit0/status held/reason fresh-jointSlot252-and-operating-loaded-core-proof-required/runEligible=false/effects0다. 구성 손상은 기존 require_exact_configuration에서 효과 전에 거절한다. static-validated도 runEligible=false다.

같은 세 파일만 커밋해 정확 head/tree·diff·SHA·검사·기존 보호 불변을 반환한다. 실제 APP/Runtime/OS signal/GUI/키/Host/Core/오디오/서비스/registry/공유원장/push/설치 효과는 0이다. 독립 검수와 게시·fresh 공동 구간·실제 loaded Core·보존·독립 복구 증거 및 전환은 Root 단일 writer가 담당한다. 지원 fixture 통과를 실기·전환 수용으로 확대하지 않는다.

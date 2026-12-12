# Host251 전환 지원 계약

사용자가 승인한 Dock 수정의 실제 적용 준비를 위해 검수된 Host250 전환 도구를 251→250으로만 옮긴다. 작성 범위는 이 문서, `Scripts/host-development-cutover251.py`, 같은 폴더 `check.py` 세 파일이다. 기준은 `1568096e21d92e825d6bc97af09aa31fe01152da`이며 기존 250 파일과 실행 기록은 수정하지 않는다. 실제 설치는 Root 단일 writer가 담당한다.

Pstack worker 경로와 Ponytail 기존 구조 재사용을 적용한다. 기존 상태기계와 자료형을 유지하고 세대·경로·정확 핀만 변경한다. 새 프로토콜·등록기·범용화·하위 에이전트·ARENA·순정 Goal·Mac mini 작업은 없다. 제품 구현은 다른 작업트리 소유이며 이 지원본과 병렬이다. 공유 APP·Core·GUI·오디오를 이 작업에서 점유하지 않는다.

## 고정 경로와 최종 입력

- 지원 WT `/Users/ambrion/.codex/worktrees/host251-development-cutover-20261212/sill`
- 지원 branch `codex/host251-development-cutover-20261212`
- 제품 WT `/Users/ambrion/.codex/worktrees/host251-dock-front-20261212/sill`
- 증거 `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host251-dock-front-20261212/final251`
- 후보 `candidate251.app`, `candidate251.json`, `candidate251-inventory.json`
- 출력 `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host251-development-cutover-20261212`

Root가 서명 완료한 공식 PR128 tuple을 고정했다. 작업 중 0092521e와 tree는 같지만 source 핀은 공식 병합 commit이다.

- 제품 commit `abfde02de93749985d7c33872aa307d71880f1db`, tree `90bd65243f190347acf1ae6cdbdd05290f057c3e`
- main SHA `e9ec9d804ab023d73a9a42a546df83a069c1ae9d6b0fc6ff534f95d97af45c68`, CDHash `1344ca750601f666606ed7cb473858a01ab6e12d`
- canonical inventory digest `7137733f829791f47af9d6522544fcebe505ba0b4e38f563f83e536d680e13c7`
- candidate251.json 파일 SHA `5cc98762b8f669c7de7f89da1a32cb6dfeb1926b62b3979b0ff56d192a5ba631`
- candidate251-inventory.json 파일 SHA `1ec4743138f4c6b3d0d017fdb66d72f8d835ecf76285da6986c229c9c52e721c`

제품 원장의 sourceguard-integration.json은 위 commit/tree를 담은 캡처 영수증이다. Root가 실제 target_live 완료를 전달했다. 이 지원 작업은 원문과 SHA를 읽으며 제품 네트워크 검증을 반복하지 않는다. 누락·손상 핀은 `require_exact_configuration()`이 main·직접 진입·slot·run·resume에서 APP lock, 영수증 읽기, Native 명령 전에 `exact251-configuration-incomplete`, exit2, effects0, runEligible=false로 거절한다. 가짜 핀이나 환경변수 주입으로 활성화하지 않는다.

현재 Core baseline verifier `0349ebc8fb3de832bc2c39da900d6001b9e7bcecec884efd02cd44ed58048b35`는 251 수용 증거가 아니다. slot 없는 기본 동작은 exit0/status held/reason fresh-jointSlot251-and-operating-loaded-core-proof-required, runEligible=false/effects0다. static-validated도 실제 실행 가능 판정이 아니다.

## 정확 250 원복

원복 앱은 `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host250-global-window-focus-20261211/final250/candidate250.app`이다.

- source `d1c60d4af421281c60ab431e0c89495a679a315b`, tree `2f814e72e974d4a551a2734ca1af007fe53c7cb9`
- main SHA `89c24244a6b8dd690d8fd30c1f90d08333a365a7102cd0d2927e3cc9258826a0`, CDHash `13fc26e7efea7b74453142362d1e0f84ea8bc85a`
- canonical inventory digest `ec0b88e79a5b292d81c1e5985ec9512d2da86e454f4d171a07dfa45af61bfd4d`
- helper SHA `1438149a8959b375ee28b3599e88f5ec619a3bbf2131588b2d75835d8fdc7e38`, CDHash `267031d70be5079a06fd2aa59d7a805f6530e909`
- 새 rollback250-readback.json 파일 SHA `0bc7d93fe8667522bf9aa209bfe7d7935fb07738193e6d680f91b470874ae2ca`
- 새 rollback250-inventory.json 파일 SHA `ab8534934ed10e24eb4e390bbc43db09a3023d183964ab8de2e821f9630cd234`

두 새 원복 문서는 final251 아래 Root가 준비했다. source/path/양쪽 서명/전체 inventory와 runtimeRollbackVerified=false를 대조한다. 기존 250 설치 성공은 251→250 실제 런타임 원복 성공이 아니다. helper·Team ZPTXHJ866D·bundle com.ambrion.sillcanvas.mac·지정 요구사항·runtime 서명 검사는 기존 그대로다. 파일 SHA와 canonical digest를 혼동하지 않는다.

## 기존 보호와 실행 경계

고정 APP `/Applications/CCR Sill.app`과 기존 flock key `CCR Sill Updates/ccr-sill-app-cutover.lock`을 유지한다. 실제 run의 첫 검증부터 완료·원복·실패 정산까지 잠금을 유지하는 원형이다. 이 작업에서는 운영 잠금을 열지 않는다.

새 ccr.host251-development-slot.v1/host251- 접두사 및 current250/rollback250만 사용한다. Root/Core/iPad 실제 owner·현재 사용자 결정·확인 참조를 같은 slot에 결합한다. owner 참조의 사전 대조는 Root의 신뢰입력 경계이며 도구가 승인을 생성하지 않는다. 최대 600초, 잔여 90초 초과, proof 120초 freshness를 변경하지 않는다.

ccr.core-loaded251-slot-readback.v1은 같은 운영 renderer/Obsidian PID·시작시각·실제 closure 진단·디스크 main/verifier SHA·fingerprint·251 및 원복250 지문·helper를 대조한다. 이전 Core 파일만 교체하거나 오래된 proof를 재사용하면 수용하지 않는다. 기존 추가 pin은 보존한다. sourceguard/HEAD/tree/clean 및 지원 script SHA·실제 경로 검사도 유지한다.

설정 9개 관측 중 remoteDevicesSeen 캐시만 제외하고 8개 보호값은 strict다. intent의 파일 소유·inode·모드·크기·raw SHA·canonical intent·owner/revision/generation/desired 및 transportId 키 존재를 보존한다. 첫 효과 전에는 raw strict, 이후 같은 owner의 정상 transport 전진만 허용한다. 관측 baseline과 미래 preservation 계획을 구분하고 미래 성공값은 거절한다.

정확 PID/시작시각·relay singleton·SIGTERM 후 부재 재관측·동일볼륨 rename·자기 inode/프로세스만 원복하는 원형과 원장 정산을 유지한다. 이전 slot/journal을 부활시키지 않는다. 제한된 resume는 새251 동일 slot의 검증된250 복구와 정확 journal/stage/원복 identity, fresh owner/Core proof에만 해당한다. startup은 cleanup·재접속·영상·입력·가청·제품 수용과 별개다.

## 재사용과 임시 검사

250의 `independent-support-review.json`, `exact-signed250-support-result.json`, 기존 249의 독립 검수·99개 검사와 250 작성자33개 근거를 재사용한다. 변경 없는 전체 시험을 다시 실행하지 않는다. 17개 보호 함수는 원문 AST 동일, 나머지 세대 결합은 문자열·정확 신원만 바뀌었는지 비교한다.

`python3 -B Tests/checks/host-development-cutover251/check.py STORAGE_ROUTED_OUTPUT`은 새 세대의 임시 fixture 영향 검사다. subprocess.run/Popen, Native.command, os.kill을 전역 mock으로 차단한다. 임시 flock은 같은 Python의 임시 fd만 사용하고 자식프로세스를 만들지 않는다. 운영 APP lock·Native 실행·호스트/Core/오디오/GUI/키/서비스/registry/공유원장/push/설치 효과는 0이다.

최종 핀 영향 검사는 같은 세대 fixture 33개와 실제 고정 후보·원복의 static_artifacts 읽기 1개다. 실제 영수증·서명된 main/helper·CodeResources SHA와 전체 inventory가 읽기 전후 동일한지 대조한다. codesign 명령을 다시 호출하지 않으며 strictDeepSignatureVerified는 Root 서명 영수증의 관측과 구분한다. package와 지원 독립 검수는 Root가 기존 reviewer에게 이어 맡는다. fixture 통과로 해당 검수나 실제 서명 검증을 대신하지 않는다.

최종 Root 반환은 정확 branch/head/diff SHA·세 파일 SHA·새 검사 로그·재사용 원문 해시·미확정 경계다. 이 지원 작업의 fixture 통과를 독립 검수·서명·실제 전환·실기 수용으로 확대하지 않는다. 최종 공식 tuple·지원 검수/게시·fresh 구간·실제 loaded Core·현재 보존 및 복구 증거를 Root가 확정하기 전에는 실행 준비 완료가 아니다.

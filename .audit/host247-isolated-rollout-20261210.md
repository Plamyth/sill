# Host247 격리 파일 전환·원복

목표는 기존 PR119 Host247 서명 후보와 Host246 복구본을 실행하지 않고, 소유 scratch의 실제 파일 rename과 실패 원복을 검증하는 것이다.

## 소유권과 기준

- 단일 writer의 지원 브랜치는 `codex/host247-isolated-rollout-20261210`이다.
- 제품 후보는 commit `18a607788de08d6195e094cbfc72e576fafb2143`, tree `cd715247815b07b2484b39304792b60fcbf658b5`로 고정한다. 지원 도구의 commit은 제품 후보와 별개다.
- 변경 범위는 `Scripts/host-isolated-rollout.py`, 해당 Python unittest, 이 기록과 todo다.
- Core policy, 제품 Swift, 전역 등록부, 운영 설치와 연결은 변경하지 않는다. 추가 agent, ARENA, 순정 Goal을 사용하지 않는다.
- 기존 `apply247.py`의 old→backup, staged→active, 실패 시 active→staged, backup→active 순서를 재사용한다. 해당 스크립트는 import하거나 실행하지 않는다.
- 기존 package review와 archive 재구성 근거를 재사용한다. 이번 새 검사는 실제 복사본 rename·원복이며, 프로세스·Core 수용이 아니다.

## Architect 선택

| 후보 | 상태 소유 | 판단 |
| --- | --- | --- |
| 운영 설치기에서 sandbox 플래그 추가 | 운영 경로와 시험 경로를 함께 소유 | 제외. 운영 분기가 필요 없다. |
| 고정 artifact identity와 격리 Workspace | Artifact는 불변, Workspace가 새 출력과 두 복사본만 소유 | 채택. stdlib와 읽기 전용 codesign, ditto를 쓴다. |

데이터형은 고정 `Artifact`, CLI `Inputs`, 새 디렉터리를 소유하는 `Workspace`, `Phase`를 갖는 `Transaction`이다. 각 전환은 동일한 rename/recover 함수를 사용한다. `old-moved`, `new-installed` 실패 주입도 그 함수를 통과한다.

CLI는 artifact, rollback artifact, package receipt, package inventory, independent review, rollback receipt, rollback archive, sandbox, out을 명시한다. receipt와 review의 바이트 해시, source commit/tree, main SHA/CDHash, 전체 inventory를 고정값과 대조한다. 이전 동명 247은 거부한다.

out은 artifact 부모의 새 `isolated-rollout`이고 sandbox는 그 안의 새 하위 디렉터리 하나다. 기존 경로 덮어쓰기, 앱 내부, 시스템 경로, symlink와 hardlink, 부모/소유권 교체를 거부한다. rename은 고정 디렉터리 fd 안에서 수행한다. 읽기·복사 전후에 원본 전체 inventory와 파일 identity를 대조한다. 같은 UID의 악의적 동시 변경이나 전원 손실의 자동 복구를 보장하지 않는다.

## 수용과 경계

정상 246→247→246과 두 실패 주입 후 246 복구를 실제 서명 번들의 복사본에서 수행한다. 매 readback은 전체 inventory, strict deep signature, source identity, 원래 inode와 candidate 보존을 확인한다. 안전 거부와 receipt 변조는 unittest로 검증한다.

`onboarding`, `testAccepted`, `productionEligible`, `runtimeAccepted`, Core policy 허용은 모두 false다. 실행 중 앱, node, helper, open, kill, defaults, Keychain, 시스템 등록, 기기·오디오·네트워크 호출은 없다. 이 도구의 외부 명령 경계는 `/usr/bin/ditto`와 읽기 전용 `/usr/bin/codesign` 두 개다.

Pstack Feature/architect로 데이터와 전환 경계를 먼저 정했다. Ponytail full로 범용 설치기·설정 계층·새 의존성을 제외했다. Build the Lever는 재실행 가능한 도구와 부정 대조 검사로, Model the Domain은 Artifact/Phase로, Prove It Works는 실제 번들 파일 전환으로 적용한다. 독립 검수와 통합 여부는 원담당의 별도 판단이며 자체 검사를 독립 검수라고 하지 않는다.

## 실제 결과

- 최종 도구 SHA256은 `14461110d5d6d3770e7a646db5d445fb30be0ccce9841c046fcb4547c159cf92`다.
- `PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s Tests/checks/host-isolated-rollout -v`는 21개 모두 통과했다. 초기에는 검사 클래스 상속이 입력 검사를 중복 실행해 fixture 오류 3개를 냈다. 공통 setup 분리 후 통과했고, 생성 중 out을 symlink로 교체하는 부정 대조를 추가했다.
- 2026-12-10 14:49:39~14:49:52 KST에 최종 CLI가 exit 0으로 끝났다. storage-route가 반환한 CCR-Vision 개발 출력의 `host247-pr119-signed-20261210/isolated-rollout`에 썼다.
- 최종 실행은 ditto 복사 2개로 정상 왕복과 old-moved/new-installed 실패 주입을 수행했다. 세 경우 모두 246과 원래 inode를 복원하고 247 후보·inode를 보존했다. 매 readback의 전체 792항목 inventory와 strict deep signature를 대조했다. 이 숫자는 파일 검증 범위이며 제품 수용 수치가 아니다.
- 원본247·원본246과 입력 영수증·archive는 전후 동일했다. 운영 Apps는 읽기 전용으로 전체 inventory와 파일 identity를 전후 비교했고 같았다. 도구의 쓰기 대상은 소유 out/scratch로 제한됐다. 설치·실행·중단·Core·키·권한·오디오·네트워크·전역 등록부 변경은 0이다.
- 첫 실제 검사도 통과했다. 이후 생성 경계를 디렉터리 fd로 보강했으므로 정확한 최종 코드로 한 번 더 검사했다. 이전 실행은 `prior-tool-revision`에 이력을 보존했다. 변경 없는 전체 CI나 제품 빌드는 반복하지 않았다.
- 부정 대조는 잘못된 영수증, 과거 동명247, commit/tree/main 불일치, inventory 내용·mode·추가 파일, symlink/hardlink, unsafe out/sandbox, 소유권·권한·디렉터리 교체를 거부했다. rename 이후 예외·이벤트 실패·새 후보 readback 실패에서도 원복과 candidate 보존을 확인했다. 후자의 오류 검사는 작은 unittest fixture이며 실제 서명 번들의 두 실패 주입과 구분한다.

원본246 앱은 기존 readback이 가리킨 복구본을 재사용했다. ZIP의 SHA256을 새로 대조했으며 이번 실행에서 ZIP을 다시 해제하거나 앱을 실행하지 않았다.

## 증거

아래 파일은 위 개발 출력의 `isolated-rollout` 안에 있다. 명령 인자와 로컬 절대경로는 외장 증거에만 두고 공개 소스에는 넣지 않았다.

| 파일 | SHA256 |
| --- | --- |
| `result.json` | `f2a756990e25ad6203d0e1055078584a21080b2b3933cbaf3de4b452e0dd920b` |
| `cli-execution.json` | `dd372836b25a0df356d3452bc49a657f85902e631cf526b70fbc3f0806b9cf6f` |
| `events.jsonl` | `b7629893c6bbf83988e78b841035453679874afdd51d609baebf5fe568497376` |
| `unittest-receipt.json` | `a36c71e6ef543e3067c5d2bb5a9b6a37c7d4a33b6f2b4512322660ab804cb6fa` |

`source-before.json`, `source-after.json`, `readback-*.json`, `command-*.json`, `verification-summary.json`도 보존했다. unittest 영수증은 실제 도구 응답의 관측을 기록한 것이며 로그를 만들기 위해 검사를 반복하지 않았다.

## 인계

필수 파일 transaction 지원 범위는 완료했다. 공유 호스트의 실제 설치·시작·Core policy binding·loaded-policy readback·운영 원복·기기 수용은 실행하지 않았고 완료로 표시하지 않는다. 원복은 동기 예외와 명시 실패 주입의 파일 복구이며 전원 손실·SIGKILL 자동 재개를 제공하지 않는다. 새 output이 이미 있으면 덮어쓰기·자동 재시도를 거부한다.

deslop/no-comments는 직접 점검했다. 새 추상화·의존성·설치 분기·서술 주석·안전 검사 우회가 없다. 추가 agent와 독립 검수 verdict는 생성하지 않았다. 지원 브랜치 커밋만 생성하며 push·PR·공식 integration·제품 후보 변경은 원담당 판단으로 남긴다.

2026-12-10 후속 사용자 지시에 따라 새 envelope·모듈·실험·SDK 재검사를 추가하지 않았다. 최종 source 도구는 위 SHA로 동결했다. 원담당이 읽던 초기 도구 SHA는 `1a4e20b846476c9b952bef9768f75cf2f4a9c359b548ac89699f766f247efb06`다. 변경은 out/scratch의 생성·open을 parent/out fd 기준으로 고정하고 rename을 고정 네 쌍으로 제한한 것이다. 해당 변경은 최종 실제 3-case CLI와 생성 중 symlink 교체 unit 검사가 검증했다.

`execution-surfaces.json`은 기존 실행의 표면과 결과 경로를 연결한다. 실제 서명 번들 3-case CLI와 Python fixture의 잘못된 receipt·이전247·source 불일치 거부를 구분한다. inventory 변조 검사는 차이 검출이며, 손상 후보 복구 검사는 작은 실제 파일 fixture와 marker inspector를 사용한다. 실제 서명 앱을 손상시킨 CLI/codesign 거부 실행은 하지 않았다. 이를 실제 서명 앱의 손상 거부 수용으로 보고하지 않는다.

후속 사용자가 명시한 소유 scratch 정리를 완료했다. 최종 실행과 이전 도구 실행의 scratch 두 곳에 있던 앱 복사본 4개를 원본 전체 inventory와 대조한 뒤 제거했다. 논리 파일 크기 합계는 748,241,348 bytes이며 실제 디스크 회수량으로 확대하지 않는다. 두 scratch의 부재와 원본247·246의 불변을 readback했다. 운영 앱·서명 원본·ZIP·로그·inventory는 보존했다. `scratch-cleanup-plan.json`과 `scratch-cleanup.json`에 정확한 경로·해시·inode·제거 결과를 남겼다. 이 정리는 원복 직후의 candidate 보존 증거를 대체하거나 삭제하지 않는다.

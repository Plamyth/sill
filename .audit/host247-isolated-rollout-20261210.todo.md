# Pstack Feature

- [x] 1. Trace the affected subsystem.
- [x] 2. `architect` for the shape.
- [x] 3. Write the throughput checkpoint as four todo items.
  - Blocking first steps. 기존 receipt·서명·원복·단일 writer·출력 경로를 확인한다.
  - Independent workstreams. n/a: 추가 agent 금지이며 동일 파일 transaction을 소유한다. 독립 읽기만 병렬화한다.
  - Shared mutable state. 새 소유 scratch 두 복사본만 변경하고 운영 파일과 Core를 제외한다.
  - Smallest safe decomposition. 단일 worker가 고정 artifact와 rename/recover를 구현한다.
- [x] 4. Delegate code-writing to a subagent. 현재 위임받은 단일 writer가 직접 구현했다. 추가 agent·ARENA는 사용자 금지다.
- [x] 5. Verify on the matching surface. Python unittest 21개와 실제 서명 번들의 정상 전환·두 실패 원복이 통과했다.
- [x] 6. Rebase into small, ordered commits. 지원 브랜치에 작업 파일만 커밋한다. 제품 후보는 고정한다.
- [x] 7. If the design is contested, `interrogate` before shipping. skip: 설계 다툼이 없고 추가 agent가 금지됐다.
- [x] 8. Run Opening a PR. skip: push·PR·공식 integration은 원담당 소유다.

## 검증

- [x] 잘못된 receipt·이전 247·source 불일치·inventory 변조를 거부한다.
- [x] unsafe out/sandbox, symlink·hardlink·소유권 교체를 거부한다.
- [x] 실제 복사본 두 개에서 정상 전환 및 두 실패 주입·복구를 확인한다.
- [x] 원본 불변·candidate 보존·운영 Apps 쓰기 0의 근거를 저장한다.
- [x] deslop/no-comments 직접 점검을 수행한다. 추가 reviewer를 만들지 않고 독립 검수로 보고하지 않는다.
- [x] 소유 scratch 복사본을 원본과 대조한 뒤 최신 사용자 지시에 따라 정리하고 부재를 확인했다.
- [x] commit/tree·검사·잔여 경계를 한국어로 반환한다.

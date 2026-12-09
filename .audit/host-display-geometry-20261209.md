# Host 모니터 배치 계약

- 원담당은 공통 Host geometry writer다. 전용 브랜치는 `codex/host-display-geometry-20261209`, 기준은 `a7d4d769ca2885c49d56546e2aa8481edf315d2b`다. 독립 검수와 공식 통합은 부모 담당이 맡는다.
- 선택한 형태는 `DisplayInfo`에 optional `bounds`와 `stableIdentity`를 추가하고 기존 `DisplayInventory`의 Equatable 비교와 revision을 재사용하는 것이다. 별도 geometry 메시지 형태는 inventory와 수명주기가 갈라지므로 사용하지 않는다. 새 wire kind/version/module/dependency는 없다.
- `bounds`는 `CGDisplayBounds` 전역 디스플레이 좌표다. 영상 픽셀 `width/height`와 별개다. 음수 원점을 허용하고 invalid bounds는 nil이다.
- `885e58fb37fb24ca158e93fcc8dc0a12a73735d5`의 물리 OS UUID 및 중복 제거 hunk만 재사용한다. 가상·중복·미확인 identity는 nil이다. 기존 role과 iPad 확장 화면 admission은 보존한다.

## 처리량 checkpoint

- 선행 확인은 깨끗한 전용 WT, 기준 HEAD, 기존 inventory/CAS 경로와 외장 storage-route다.
- 독립 작업은 부모의 Vision/iPad 소비자와 독립 검수다. 이 writer는 결합된 Host DTO/getter/검사를 소유한다.
- 공유 쓰기는 이 WT에만 제한한다. 실제 Host·앱·기기·포커스·입력·오디오·설정·키·권한·연결은 조작하지 않는다.
- 최소 분해는 writer 한 명이다. DTO와 producer 및 revision의 같은 계약을 한 묶음으로 검증한다. ARENA/Goal·추가 담당은 만들지 않는다.

## 수용

- 2026-12-09 `python3 Tests/checks/display-geometry/run.py`가 60개 검사를 통과했다. DTO와 `DisplayInventory`는 실제 제품 소스다. getter/admission의 본문은 추출하고 OS 호출 이름만 fake 함수로 연결한다. 테스트 실행파일의 undefined 실제 모니터 API symbol은 0이다.
- 구형 JSON의 nil 호환과 구형 reader, 음수·portrait·HiDPI, origin/size/identity 변경에 따른 revision 회전·이전 CAS 거부, candidate reorder 불변, disconnect/reconnect의 numeric ID 교체, 중복/미확인/가상 UUID, invalid bounds를 확인했다. `CGRect.size`를 직접 읽어 음수 크기의 표준화로 잘못 수용하지 않는다.
- `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`에서 `swift build --scratch-path <출력>/sdk-build --product SillHost`가 통과했다. 실행파일은 실행하지 않았다. 기존 `Tests/checks/source-intent/run.py --suite protocol`도 23개 통과했다.
- 기존 topology fixture는 `connectionIsCurrent`, audio/privacy, Craft 등 현재 Host 멤버 누락으로 컴파일 실패한다. 정확한 기준 커밋의 DTO/inventory와 변경 없는 coordinator/fixture를 사용한 재실행도 같은 오류다. 이번 geometry 회귀로 집계하지 않는다.
- 증거 위치는 `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/spatial-monitors-20261209/host`의 `geometry-check.log`, `protocol.log`, `sdk-build.log`, `topology.log`, `topology-base.log`다. `storage-route path development-output --project CCR-Vision` 반환 경로를 생산자에게 전달했다.
- Pstack Feature의 trace/architect/checkpoint/구현/격리 검증을 완료했다. 자체 deslop/no-comments 확인에서 불필요 추상화·의존성·제품 주석 추가는 없다. 독립 검수·공식 통합·PR은 부모 범위다. 구현 형태는 승인한 sketch와 같다.
- `installed=false`, `uiAccepted=false`. 실제 모니터 API 실험, Host246·앱·기기·포커스·입력·오디오·설정·키·권한·네트워크 연결 조작은 0이다. 부모 `progress.json`은 수정하지 않았다.

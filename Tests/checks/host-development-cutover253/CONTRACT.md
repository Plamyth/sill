# Host253 → 252 개발 후보 전환 지원

기준 `912fd470f3fcdf6d01c2b969c9e7d5eb99da4121`의 검수된 Host252 전환 상태기계를 재사용한다. 변경은 세대·경로·정확한 후보/원복 증거 핀뿐이다. 새 서비스·권한·프로토콜을 추가하지 않는다.

- 제품: `383512b8db9f3fb1ec7bf4a27ddd7698d319edf4` / tree `879598f944834717d5593ac1ac855b545b7760c7`
- 제품 WT: `/Users/ambrion/.codex/worktrees/host-selected-display-window-move-20261213/sill`
- 지원 WT: `/Users/ambrion/.codex/worktrees/host253-development-cutover-20261213/sill` / branch `codex/host253-development-cutover-20261213`
- 후보: `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/selected-display-window-move-20261213/final253/candidate253.app`
- 원복: `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host251-dock-front-20261212/top-window252/final252/candidate252.app`
- 결과: `/Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host253-development-cutover-20261213`
- 후보 main SHA `212e7ed2858a119efc1d3443d297c614f20f1c06d2622bb86ea402cf3ac8af6a` / CDHash `ab168c7da30411d1ca0ee74a5df20b6e8d609501`
- 후보 inventory canonical digest `f2dc3c92dceb4f0b528e7637b1261e35acf179ccbded9d660c7b940b4e8c566c`
- 원복 252 main CDHash `4ce7bb5f6a39dab1b48b5189931422feb1a36cf8` / inventory canonical digest `97ecc493e1ef2221bb2cd87eb01bc35cd8ec8d61d6b2c0d8d08213580f3a325a`
- 기존 Core verifier baseline `6fefb176811403eb3d68eef35448e04b11ffc8a554109640761b43c206838be2`. 이 값은 새 253 실제 로드 증거를 대신하지 않는다.

증거 파일 SHA는 스크립트의 EVIDENCE_PINS에 고정한다. canonical digest와 파일 바이트 SHA를 구분한다. 기존 bundle·Team·지정 요구사항·helper/relay와 설정·페어링·입력·미디어 의도를 보존한다.

고정 APP flock, 실제 운영 renderer/Obsidian 시작 식별과 메모리 diagnostic·디스크 해시 대조, sourceguard와 clean HEAD, owner/사용자 결정 참조 타입, raw intent·canonical identity·transportId 필수 키, 정상 metadata 전진, SIGTERM과 동일 PID/start의 제한된 종료 경쟁 처리, 같은 볼륨 rename·정확 원복 상태기계는 유지한다. 253/252 두 loaded pin과 같은 구간의 fresh 증거가 없으면 실제 실행을 거절한다. 기존 추가 pin은 거절하지 않는다.

이전 slot/journal을 재사용하지 않는다. 현재 승인된 새 구간만 생성하며 기본 실행은 held/effects0이다. 실제 Host 교체 시에만 단일 writer가 고정 APP lock을 사용한다. 미확인 media를 비활성으로 간주하지 않고 기존 명시 shutdown/복구 계획을 검증한다.

검사: `python3 -B Tests/checks/host-development-cutover253/check.py /Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host253-development-cutover-20261213`. 기존34 inert fixture와 보호 본문 대조 및 실제253/252 패키지의 정적 읽기를 사용한다. Native.command/subprocess/os.kill은 차단하며 실제 APP lock·Host·GUI·음성 효과는 없다. 첫 실행의 원복 main 테스트 상수가251을 가리킨 실패는 check-first.log에 보존했고 정확252 핀으로 수정한 check-final.log는34개 통과했다.

제품 코드 검수·빌드는 기존 결과를 재사용한다. 지원 도구는 별도 독립 검수·공식 게시/sourceguard 뒤에만 실제 구간에 사용한다. startup·원복 코드 검사와 실제 재접속·영상·입력·가청·전체제품 수용을 구분한다.

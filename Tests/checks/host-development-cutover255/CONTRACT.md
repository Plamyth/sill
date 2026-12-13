# Host255 → 254 개발 후보 전환 지원

검수된 ab601a33의254 전환 상태기계를 재사용한다. 변경은 세대·경로·정확 핀뿐이며 공유 APP flock·loaded verifier·intent·정확 PID/start·SIGTERM/rename/원복·실패 journal을 유지한다.

- 제품 ca08da67748e89a72227176a3979705e64e56528 / tree bae9ad11ad4669e2195f9e8426bc4128ff85bc07
- 제품 WT /Users/ambrion/.codex/worktrees/host-activation-premove-readback-20261213/sill
- 지원 WT /Users/ambrion/.codex/worktrees/host255-development-cutover-20261213/sill / branch codex/host255-development-cutover-20261213
- 후보 /Volumes/BT-Workspace/Development-Outputs/CCR-Vision/selected-display-window-move-20261213/premove-readback/final255/candidate255.app
- 후보 main 93e76040f71dce1deb82fb40a0de868d686e0aa6aabd545faef779dd1af48510 / CDHash 783b93ae216f857cb53937f4e653ca469bb1bdd9
- 후보 inventory canonical 73bd251ba8115fdbc175df0c0137dd53a76ea29981f05b17f60f34a74338349f
- 원복은 현재254와 전체inventory가 같은 placement-settle/final254/candidate254.app. Source88676ba9/tree2becef37, CDHash920bbee00f54a76c171ecb3a7159aefe228d685c, inventorycf4ee2c4ea5db1f1109ffa90807a26295262823154ded8e869ee9e59402bc421.
- 원래252/253 artifact와254 실기 성공·Dock 역방향 거절 기록은 보존한다. runtimeRollbackVerified=false를 유지한다.

기존 bundle/Team/DR/helper/relay 및 설정·페어링·입력·미디어 의도를 보존한다. baseline과 미래 보존계획을 분리하고 unknown media를 비활성으로 간주하지 않는다. current254/rollback254, 새host255 slot/schema와 실제운영255/254 로드 증거가 없으면 실행을 거절한다. 과거slot/proof는 권한으로 재사용하지 않는다.

검사 명령: python3 -B Tests/checks/host-development-cutover255/check.py /Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host255-development-cutover-20261213
기존34 inert 검사와 실제255/254 정적파일 읽기만 사용하며 Native.command/subprocess/os.kill은 차단한다. 실제 Host/GUI/OSsignal/APP lock 효과0. 지원 소스의 검수·게시/sourceguard 이후 Root 단일writer가 새공동구간에서만 실행한다. startup/원복 코드검사와 실제재접속·영상·입력·가청·전체제품 수용을 분리한다.

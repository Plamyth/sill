# Host256 → 255 개발 후보 전환 지원

기존 f892606d의 보호 상태기계를 유지하고 세대·경로·정확 신원만 바인딩한다. 실제 실행은 새 공동 구간과 현재 운영 Core256/255 로드 증거를 요구한다.

- 제품 5d1595d667e341679126ddc686750e3c1e33b438 / tree 0fcf69e04e9203450651095c3a354ff3f8bbddf4
- 제품 WT /Users/ambrion/.codex/worktrees/host-confirmed-minimized-selection-20261213/sill
- 지원 WT /Users/ambrion/.codex/worktrees/host256-development-cutover-20261213/sill / branch codex/host256-development-cutover-20261213
- 후보 /Volumes/BT-Workspace/Development-Outputs/CCR-Vision/selected-display-window-move-20261213/premove-readback/hidden-window-diagnosis/final256/candidate256.app
- main 5dbb6c1d382a3ee142b0eecf8b0d092e7f4dd77d67dee2ddb7a208fedb7a4d63 / CDHash 19321f6e63239cd3179ce96f21ce2764c508b707
- inventory canonical 0eb41cea61474fae9cbe65b3ce87b5e08eab16eecb761bdbcfd3d8157a722695
- 원복은 현재255와 전체inventory가 같은 /Volumes/BT-Workspace/Development-Outputs/CCR-Vision/selected-display-window-move-20261213/premove-readback/final255/candidate255.app, commit ca08da67/treebae9ad11/CDHash783b93ae216f857cb53937f4e653ca469bb1bdd9.

255의 원래 Dock 실패와 과거 원복·실패 기록을 보존한다. 설정·페어링·키·권한·입력·미디어 의도를 유지하고 unknown media를 비활성으로 보지 않는다. APP flock·같은 프로세스 시작 식별·실제 loaded verifier·sourceguard·journal/rollback·1회 의도는 원형 그대로다. runtimeRollbackVerified/실제 UI/가청/전체제품/운영 승격은 실제 근거 없이 true로 바꾸지 않는다.

검사: python3 -B Tests/checks/host-development-cutover256/check.py /Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host256-development-cutover-20261213
기존34개의 inert검사와 실물255/256 정적파일만 읽는다. Native.command/subprocess/os.kill은 차단하며 실제APP lock/Host/GUI/음성 변경0이다.

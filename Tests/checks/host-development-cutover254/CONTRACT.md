# Host254 → 253 개발 후보 전환 지원

검수된 a16421749dfd40b685df680f70a5dc26e1db31c9의253 전환 상태기계를 재사용한다. 변경은 세대·경로·정확 핀뿐이며 함수 상태·권한·공유 APP flock·loaded verifier·intent·정확 PID/start·SIGTERM/rename/원복·실패 journal을 유지한다.

- 제품 88676ba99f919da1317de130602d83438f9d4737 / tree 2becef37efbca28bb7f1d688264aa0515b9e989c
- 제품 WT /Users/ambrion/.codex/worktrees/host-window-placement-settle-20261213/sill
- 지원 WT /Users/ambrion/.codex/worktrees/host254-development-cutover-20261213/sill / branch codex/host254-development-cutover-20261213
- 후보 /Volumes/BT-Workspace/Development-Outputs/CCR-Vision/selected-display-window-move-20261213/placement-settle/final254/candidate254.app
- 후보 main 1d03d2eaf4dd641a2c8b8c51655a2d28d419983c641015665a726064998351d2 / CDHash 920bbee00f54a76c171ecb3a7159aefe228d685c
- 후보 inventory canonical cf4ee2c4ea5db1f1109ffa90807a26295262823154ded8e869ee9e59402bc421
- 원복은 현재253과 전체inventory가 같은 기존 final253/candidate253.app. Source383512b8/tree879598f9, CDHashab168c7da30411d1ca0ee74a5df20b6e8d609501, inventoryf2dc3c92dceb4f0b528e7637b1261e35acf179ccbded9d660c7b940b4e8c566c.
- 원래252 artifact도 보존한다. 253의 placement-frame 한정 문제를 원복readback에 명시하며253 기능전체 성공으로 세지 않는다.

기존 bundle/Team/DR/helper/relay 및 설정·페어링·입력·미디어 의도를 보존한다. baseline과 미래 보존계획을 분리하고 unknown media를 비활성으로 간주하지 않는다. current253/rollback253, 새host254 slot/schema와 실제운영254/253 로드 증거가 없으면 실행을 거절한다. 과거slot/proof는 권한으로 재사용하지 않는다.

검사 명령: python3 -B Tests/checks/host-development-cutover254/check.py /Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host254-development-cutover-20261213
기존34 inert 검사와 실제254/253 정적파일 읽기만 사용하며 Native.command/subprocess/os.kill은 차단한다. 실제 Host/GUI/OSsignal/APP lock 효과0. 지원 소스의 검수·게시/sourceguard 이후 Root 단일writer가 새공동구간에서만 실행한다. startup/원복 코드검사와 실제재접속·영상·입력·가청·전체제품 수용을 분리한다.

# Host257 개발 후보와 Host256 원복

기존 da298b1c의 전환 절차를 유지한다. 제품 소스 da8d9384c1e9b56f68b0e65633cc4b5eb129a142 및 트리 923a6236ced5d5317eb4ecdcd7c9f112269de231, 실행 파일 서명 070c5121b3d4ff349cdc5a34eaede0b70facb63d와 원복 256 서명 19321f6e63239cd3179ce96f21ce2764c508b707를 대조한다. 양쪽 전체 파일 목록과 서명 증거는 /Volumes/BT-Workspace/Development-Archives/CCR-Vision/sill-ipad-trackpad-20261215/final257에서 읽는다.

새 공동 구간의 운영 CCR 로드 증거와 입력·미디어·설정·복구 조건을 대조한다. 기동 확인과 실제 기기 동작 검증을 구분한다.

검사 명령은 `python3 -B Tests/checks/host-development-cutover257/check.py /Volumes/BT-Workspace/Development-Outputs/CCR-Vision/host257-development-cutover-20261215`이다. 임시 앱과 서명된 두 앱의 파일 검사만 수행한다.

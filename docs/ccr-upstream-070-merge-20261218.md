# CCR Sill iPad · upstream v0.7.0 정식 병합 (2026-12-18)

iPad 계보를 공식 안정판 위에 올려, 이후 upstream 릴리스를 `git merge`로 따라갈 수 있게 한다.

## 원본과 기준

- upstream: `Saffsanity/sill` 태그 `v0.7.0` (`d17af0b82240f018cabec4a3536a43c0bec71d8b`), prerelease 아님. `nightly`는 대상이 아니다.
- iPad 기준: `codex/ccr-ipad-mac-parity-20261217`의 `8c78fde8` (빌드 120).
- 병합 전 공통 조상은 `v0.6.2`였고, 병합 뒤에는 `v0.7.0`이다. 다음 upstream 릴리스는 `v0.7.0` 이후 변경만 들어온다.

## 충돌 판정

- iPad 앱 소스(`iOSClient/`)와 공유 프로토콜(`Sources/StreamProtocol/`)은 모두 우리 쪽을 유지했다. 12-14 작업(`9d6880a3`, `e5de67f1`, `88851b21`, `46856c08`, `bb986dc0`, `10183de7`, `d35530de`)이 이미 v0.7.0의 클라이언트·프로토콜 코드를 옮겨 CCR 동작에 맞춰 고쳤기 때문이다. v0.7.0에만 있는 선언 36개를 대조했고, 남은 것은 CCR이 같은 일을 다르게 하는 부분이다(아래 겹침).
- 병합 결과의 `iOSClient/`와 `Sources/`는 `8c78fde8`과 바이트 단위로 같다. 앱 동작은 빌드 120과 같다.
- Mac 호스트 소스(`Sources/SillHost`, `SillHostCLI`, `SillMenuBar`, `Package.swift`, `Packaging/Info.plist`, `Scripts/make-app.sh`)도 우리 쪽을 유지하고, v0.7.0이 새로 더한 호스트 파일과 `Sources/PenProbe`는 넣지 않았다. 실제 호스트는 별도 계보(`codex/ccr-sill-host-parity-070-20261218`)이며 이 브랜치의 호스트 소스는 배포하지 않는다. 다음 upstream 병합에서 이 호스트 파일들은 수정/삭제 충돌로 드러난다.
- 자동 병합이 만든 잘못된 결과 세 가지를 되돌렸다. `Package.swift`의 `SillAudio` 이중 선언, `iOSClient/SillApp.swift`의 이중 `init()`, upstream이 지운 `iOSClient/Assets.xcassets/AppIcon.appiconset`과 `iOSClient/AudioDecoder.swift`·`AudioPlayout.swift`(우리 프로젝트가 아직 참조).
- 시험(`Tests/checks`)의 충돌 파일은 우리 쪽을 유지했다. upstream이 새로 더한 검사, 문서, 스크립트, 사이트, `Packaging/AppIcon.icon`은 그대로 들어온다.

## upstream과 겹치는 기능 (우리 동작이 기본)

| upstream 0.7.0 | CCR 쪽 | 켜진 것 |
| --- | --- | --- |
| Virtual Desktop 자동 요청(`askForDesktopByItself`, `recheckDesktop`) | 작업 화면(`ipadExtendedDesktop`, `workScreen=true`), `WorkScreenDefault`/automaticPick | CCR |
| 재접속 재시도(`retryReconnect`, `lastRowDialAt`) | `ReturnReconnectPolicy` | CCR |
| #379 PiP 종료(`preparePictureInPictureCategory`) | PiP `keepsLayer`/handoffGrace, `IPadAudioSession` | CCR |
| Hold, Then Drag(`TouchHold`) | 빌드 113의 길게 누르기 판정과 합친 터치 끌기 | CCR 판정(0.7 `TouchHold` 기반) |
| 트랙패드 2pt 슬롭(`trackSlop`) | 탭 뒤 끌기 stroke 모델 | CCR |
| VD 앱 열기 화면, 글자 크기 슬라이더 UI | 상단 Sill 메뉴의 창 배치, 앱 버튼 | CCR |
</content>
</invoke>

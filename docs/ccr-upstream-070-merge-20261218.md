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

## 검사(`Tests/checks`) 판정

- 호스트 소스를 우리 쪽으로 둔 것에 맞춰, upstream이 0.7.0 호스트 기준으로 고친 기존 검사는 우리 쪽으로 되돌렸다: `audio-codec`, `audio-packetizer`, `away-quality`, `capture-scale`, `catalog-windows`, `display-wake`, `installed-apps`, `key-repeat`, `key-strokes`, `ledger`, `lock-policy`, `pointer-control`, `virtual-display-api`, `window-restore`, `Tests/touchrig`. 한국어 문구와 CCR 동작 기준인 `pointer-presence`, `stream-zoom`, `tour`도 우리 쪽이다.
- 이 브랜치에 없는 0.7.0 호스트 코드를 시험하는 새 검사는 넣지 않았다: `capture-restart`, `darken`, `device-files`, `file-hub`, `file-store`, `home-pacing`, `permission-rows`, `pinch-gestures`, `privacy`, `recording-notice`, `sill-displays`, `typed-text`, `vd-apps`, `virtual-desktop`.
- CCR 동작과 다른 upstream 검사도 넣지 않았다: `touch-hold`, `pinch-routing`(빌드 113의 0.5초 길게 누르기와 iPad 핀치, `touch-judge`가 시험), `recording`, `phone-key-row`(영문 문구 31개·9개 고정, 한국어 기대값으로 옮기는 일은 후속).
- 기대 문구만 한국어로 바꿔 넣은 새 검사: `app-icon`(원본 아이콘은 CCR의 `AppIcon.appiconset`, 대체 아이콘 10개는 iPad 타깃만), `files`, `phone-keyboard-lift`. 판정 논리는 그대로다.
- 병합 뒤 실패하는 검사 15개는 `8c78fde8`에서도 같은 이유로 실패한다: `away-quality`, `clipboard`, `compatibility`, `display-wake`, `iPad-remote-audio`, `ipad-070-compat`, `ipad-file-transfer`, `ledger`, `menu-state`, `pointer-control`, `pointer-watch`, `release-ios`, `repo-rules`, `thumbnail-hold`, `tour`.

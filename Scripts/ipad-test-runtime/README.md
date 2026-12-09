# iPad 단일 정상 앱 테스트 경로 준비

## 내부 TestFlight 후보 사전검사

`testflight.py`는 서명·export가 끝난 기존 정상 앱 IPA를 읽는 독립 CLI다. JSON 영수증의 `kind`는 `test-candidate-preflight`이며 성공은 내부 시험 후보의 사전조건에만 해당한다. `testAccepted`·`productionEligible`을 생성하거나 registry를 변경하지 않는다. 기존 `productionEnabled=false`는 운영 승격 상태이며, 이 값을 내부 TestFlight 시험 채널 자체의 금지로 해석하지 않는다. 아래 경로는 기존 Debug deploy/accept·runner·필수 7 checks를 변경하거나 대체하지 않는다.

이 검사와 일반 업로드는 별개다. `release-ios.sh --upload`의 기본 경로는 내부 시험 전용을 고정하지 않아 외부 TestFlight·App Store 배포로 이어질 수 있으므로, 해당 경로의 `production-preflight` 요구는 유지한다. 내부 후보 통과를 근거로 운영 관문을 생략하거나 `productionEnabled=false`를 바꾸지 않는다. 이 CLI는 업로드하지 않는다.

```sh
python3 -B Scripts/ipad-test-runtime/testflight.py \
  --config /Volumes/BT-Workspace/Development-Archives/BT_CCR-ipad/testflight-rollout-20261105/candidate-gate-evidence/config.json \
  --scratch-root /Volumes/BT-Workspace/Development-Archives/BT_CCR-ipad/testflight-rollout-20261105/candidate-gate-evidence
```

종료 코드는 통과 0, held 2다. JSON은 stdout으로 반환한다. scratch-root는 미리 storage-route로 확인한 작업별 디렉터리여야 한다. IPA의 안전한 압축 해제, 공개 서명 인증서 추출, 검사 로그만 그 아래의 임시 디렉터리를 사용하고 종료 때 정리한다. 원본 자료는 수정하지 않는다. 서명 생성·업로드·Apple 계정 호출·기기 조회/설치·Host 조작·새 앱/runner·전역 상태 쓰기는 없다. `codesign`의 verify/display, 공개 provisioning CMS decode, 공개 인증서 만료 검사, 기존 source-guard verify만 호출한다. 비밀키·키체인 내용을 조회하거나 Apple 로그·entitlements·보존 파일 본문을 출력하지 않는다. source-guard는 기존 공식 Git 인증 경로로 원격 ref를 읽는다.

입력 JSON은 `schema="ccr.ipad-testflight-preflight-input/v1"`, `externalTestersAllowed=false`, `repo`(공식 clean `integration/ccr-ipad` 작업공간), `preservedRoot`, `restoredRoot`를 가진다. 아래 각 키의 값은 `{ "path": "절대경로", "sha256": "전체 SHA-256" }`다. 누락·해시 변경·중복 JSON 키·링크 입력은 거부한다. 새 receipt 형식을 강요하지 않고 2026-11-05 기존 export·보존 영수증을 읽는다.

아래 파일명은 과거 77→78 입력의 예시이며 고정 build 조건이 아니다. 현재 build90을 기준으로 검사하려면 같은 build90·marketing version을 증명하는 pinned 설치 서명 참조, 실제 서명 artifact, 설치 metadata, `preservationBefore`와 그에 연결된 전체 보존 자료가 필요하다. 옛 build77 자료의 파일명이나 선언만 바꿔 build90 근거로 사용할 수 없다. 입력 schema와 bundle·Team·prefix·keychain·공개 Host profile의 고정 조건은 그대로다.

| 입력 키 | 기존 자료 또는 의미 |
| --- | --- |
| `ipa` | `Export78Internal/Sill.ipa` |
| `sourceCapture` | `source-capture78.json`; 기존 `codex.source-identity/v1` capture |
| `buildReceipt` | `archive78-live-result.json`; exit·commit/tree·build·Host profile SHA |
| `hostProfile` | 승인된 공식 공개 Host profile, SHA `df7a4b0242b43fa8a7c8a8004bfa1c30305cf86543118ef36fa1beeb7cdd6af3` |
| `installedIdentity`, `installedMetadata` | `signed77-identity-continuity.json`, `apps-before.json` |
| `preservationManifest`, `preservationBefore` | `full-preservation-readback.json`, `preservation-before.json` |
| `preservationArchive` | `private-before.tar.gz` |
| `originalScene`, `originalPreferences` | `CanvasScene-before.json`, `Preferences-before.plist` |
| `exportOptions` | 실행 입력 `ExportOptions78Internal.plist` |
| `exportedOptions` | Xcode 출력 `Export78Internal/ExportOptions.plist` |
| `exportIntent`, `exportResult`, `exportReadback` | `export78-intent.json`, `export78-result.json`, `export78-readback.json` |
| `exportLog`, `packagingLog`, `distributionSummary` | `export78.log`, Xcode 출력 `Export78Internal/Packaging.log`, `DistributionSummary.plist` |

`preservedRoot`는 기존 `private-before`, `restoredRoot`는 별도 `independent-restore/private-before`다. 과거 원본 55개는 역사적 수치다. 지금은 `fileCount`가 정수이고 비어 있지 않은 `files`의 실제 개수와 일치해야 한다. 파일 수를 늘리거나 줄여도 전체 manifest와 크기, tar 전체 SHA와 각 member SHA, 별도 복원본 전체 SHA, 원래 scene·Preferences 바이트를 모두 실제 재대조한다. `independentRestoreMatches=true`만 믿고 통과시키지 않는다. 영수증의 `installedBuild`와 `scope=existing-local-build<build>-backup-only`는 재검사한 로컬 보존 자료의 출처 build이며, `newDevicePreservationVerified=false`를 유지한다. 모든 입력이 과거 build77로 일치하면 build77의 로컬 자료로만 보고한다. 현재 기기의 build·metadata 최신성이나 새 설치 전 사용자 데이터 보존 완료를 추정하지 않는다.

IPA는 Apple anchor·Team `ZPTXHJ866D`·정상 bundle·application-id를 strict로 검증한다. 설치 artifact의 build와 단일 정상 bundle metadata의 `bundleVersion`, `preservationBefore.installedBuild`가 문자열까지 정확히 일치해야 한다. marketing version도 세 입력에서 일치해야 한다. 후보 build는 검증된 baseline보다 반드시 높아야 한다. 기존 build 형식 검사·비교를 재사용하므로 77→78과 90→91은 허용하고 90→90·89 및 수치상 같은 90→90.0은 거부한다. 공식 capture/실제 clean 소스/Info.plist/build receipt 일치, 승인 공개 Host profile SHA, App Store provisioning 종류·만료·정확한 app-id/prefix·실제 leaf 인증서 포함·인증서 유효기간, `get-task-allow=false`, `beta-reports-active=true`도 필수다. source-guard verify와 소스 readback은 통과 전 다시 확인한다.

profile의 `keychain-access-groups`는 앱에 허용된 패턴 목록이다. Apple의 `ZPTXHJ866D.*`와 `com.apple.token`은 실제 앱의 entitlement가 아니다. 설치 baseline과 후보 앱에 명시 그룹이 없으면 application-id가 기본 그룹이다. 앱의 실효 그룹은 그 기본 그룹 하나와 같아야 하며 `com.apple.token`·다른 prefix·wildcard·추가 그룹 요청은 거부한다. 설치 metadata와 baseline의 공개 서명 영수증·실제 artifact도 읽기 재검사하며 기기를 새로 조회하지 않는다.

내부 전용 설정은 요청 옵션 하나나 `internalTestingOnly=true` 자가선언으로 통과하지 않는다. 실제 Xcode 출력 옵션이 IPA 옆에 있어야 하며 입력·출력 모두 `testFlightInternalTestingOnly=true`, `destination=export`, App Store Connect method와 고정 Team을 요구한다. 두 옵션, export intent/result, 성공 로그, DistributionSummary의 cert/profile/entitlements/version, 서명 IPA 전체 SHA와 app manifest, archive Info.plist·source를 연결한다. IPA 안의 내부 전용 표지를 증명했다고 주장하지 않으며 영수증은 `ipaEmbeddedInternalOnlyFlagVerified=false`와 export 근거 범위를 명시한다. 외부 testers 허용 입력은 검사 시작 전에 실패한다.

privacy는 **실제 IPA에서 꺼낸 바이너리와 내장 manifest**를 검사한다. 공식 소스의 `release-ios.sh`를 함수 정의로만 source하고 기존 `check_required_reasons`를 재사용한다. release 실행 진입점은 호출하지 않는다. 기존 함수가 nm/otool 오류를 `|| true`로 가리므로 두 도구의 실제 실행 성공을 먼저 확인한다. 경고는 실패로 바꾸며 exit0이어도 누락 category나 경고가 있으면 held다. manifest의 reason 배열도 비어 있으면 실패한다. 별도 API 표나 Apple reason 의미 판정기를 만들지 않는다. 기존 분석 표의 범위와 reason의 실제 사용 목적·Apple 심사는 별개다.

```sh
python3 -B Scripts/ipad-test-runtime/test_testflight.py
```

unittest는 native 명령 경계만 mock하고 실제 JSON/plist/zip/tar/hash 검증을 실행한다. 정상 Apple profile의 넓은 허용 범위와 앱 그룹 확대 거부, 누락·변조·다른 bundle/team/prefix·debug 서명·구버전·내부 전용 export 근거 누락·privacy 경고 exit0·도구 실패를 확인한다. 77→78·90→91, 같거나 낮은 후보 거부, artifact/metadata/preservation의 build·marketing version 불일치, 과거 보존 기록을 현재 build와 섞는 경우, 동적 파일 수와 manifest 개수·목록·총 바이트 변조도 검사한다. 기존 로컬 보존 자료가 있으면 과거 55개 파일·tar·독립 복원본을 mock 없이 읽는다. fixture의 정상 예시는 단위검사이며 실제 IPA의 통과나 현재 기기 baseline의 최신성 증명으로 해석하지 않는다.

2026-11-05 실제 검사 대상은 공식 `71091dfc01d909bb365973539940bdd4b3de4dd4` / tree `91c4a7eb68ba48456171e4c84e98976f1a0c8b35`, build78 IPA SHA `9ebf02e98f415398174166340476614df7704bb7ecadbaa0b43cebbf2a5c8bf6`다. 당시 전체 CLI 결과는 `privacy_required_reason_missing:FileTimestamp`로 **held**였으며 `actual-ipa-preflight.json`에 보존했다. 프로파일 `30a6314d-1aaa-4bfc-b8b0-a9a346be5cee`의 공개 서명·export 검사와 보존 재검사는 수행했으나 후보 전체 통과가 아니다. privacy 추가 전 중간 통과 영수증은 `pre-privacy-superseded.json`으로 보존했고 최종 통과 근거로 사용하지 않는다. 이후 부모 공식 integration이 `79bfe34b1bed781f27984e2ed9cac870a461efff`로 이동했으므로 마지막 전체 CLI는 이전 IPA를 `official_source_readback_mismatch`로 먼저 차단했다. 이 관측은 `current-source-held.json`, 커밋된 도구의 별도 artifact privacy 재검사는 `actual-privacy-only.json`에 구분한다. 기존 입력을 수정하거나 source 검사를 우회하여 전체 CLI 통과로 만들지 않는다.

Pstack Feature의 기존 구조 조사와 직접 위임 범위를 적용하고 Ponytail로 adapter·source identity·release 분석을 재사용했다. 부모는 공식 profile/서명/export, 별도 worker는 StreamClient와 privacy 수정을 소유한다. 이 worker는 독점 worktree에서 이 CLI·unittest·본 절만 변경한다. 공유 기기/Host/원장 쓰기는 없고 ARENA·순정 Goal은 사용하지 않는다. 부모의 독립 검수·통합은 남아 있다. 실제 TestFlight 설치는 후속 test-deployment와 runtime readback 후 기존 `runtime-source`, `native-canvas-ui`, `vault-roundtrip`, `isolation`, `error-contract`, `fixture-reset`, `user-data-preserved` 7 checks 및 별도 accept를 모두 거쳐야 한다. 이 IPA는 후속 handoff 수정 전 개체다.

legacy **deploy와 저수준 install은 계속 held**다. 부모가 준비한 정상 서명 Debug artifact에 한정한 `deploy-prepared`는 실제 사전조건을 검사하고 통과하면 같은 정상 bundle 설치와 격리 실행까지 진행한다. `accept`와 harness는 이 배포의 exact artifact·source·시도 영수증·최신 runtime/PID/metadata 및 기존 runner 이력이 확인될 때 기존 수용 core에 진입한다. 누락·불일치는 구체 사유와 종료 코드 2로 반환한다. 임의 override나 새 runner/app을 설치하는 fallback은 없다. 기존 진단 앱이나 XCTest runner를 삭제하지 않는다.

이번 구현·검사는 소스와 mock 경계에 한정한다. 실제 기기 조회·설치·실행은 수행하지 않았다. 정상 앱 설치나 실제 제품 기능 수용을 완료했다고 표시하지 않는다.

## 확인한 현재 경로

- 정상 앱 `SillApp`의 Debug `--ccr-test-runtime UUID` 분기는 `CanvasWorkspace`를 직접 열며 `ContentView`와 그 `StreamClient`를 만들지 않는다. 잘못된 context는 오류 화면으로 끝난다.
- `CanvasRuntime.resolve`는 앱의 exact commit/tree와 시험 context를 대조하고 UUID 아래 state만 허용한다. scene/recovery/checkpoint/workspace와 새 `CanvasPreferences.json`이 그 경로를 사용한다.
- `CanvasRelay.loadConnection`은 isolated에서 context 주소·token을 반환하고 invalid에서는 nil을 반환한다. 정상 Documents의 이전 연결과 keychain 읽기·이관은 그 뒤 normal 분기에 있다. 요청 역시 context의 주소·token·origin을 강제한다. 이 소스 추적을 실기기의 keychain·relay 왕복 수용으로 확대하지 않는다.
- Store의 기본 지우개 설정은 isolated에서 시험 JSON으로 읽고 쓴다. 명시적으로 넘긴 UserDefaults도 isolated/invalid에서는 사용하지 않는다. invalid는 일반 defaults로 복귀하지 않으며 손상된 시험 설정 파일도 덮지 않는다. normal에서는 기존 UserDefaults 주입과 기본 standard 경로를 유지한다.

## legacy 설치 차단과 새 경로의 검사 경계

1. 기존 deploy는 `com.ambrion.rea.ipad-runtime`을 만들고 버전을 1로 고정하며 합성 OwnerBootstrapFixture를 넣는다. bundle 이름만 `com.ambrion.sillcanvas.ipad`로 바꾸면 안 된다. 현재 정상 설치 버전·서명·Team `ZPTXHJ866D`·keychain entitlements를 대조하지 않은 낮은 버전 재설치는 금지한다.
2. normal68의 기존 보존 절차를 재사용해 snapshots에 note recovery·Legacy·workspace와 Documents/전체 Preferences의 파일 트리 SHA를 추가했다. `same_user_data`는 설치 metadata를 사용자 바이트와 분리해 비교하므로 정상 버전 갱신 자체를 데이터 손상으로 판정하지 않는다. metadata의 bundle/team/버전은 별도 exact 검사가 필요하다. 추가된 디렉터리 copy/readback은 이번 단위에서 mock과 실제 로컬 파일로 검증했으며 최신 기기의 최신 후보 수용을 대신하지 않는다.
3. 정상 앱의 `SillAppDelegate.buildMenu`는 isolated 분기 밖에서도 실행될 수 있고 Debug 메뉴 표시 설정을 standard defaults에서 읽는다. 관측된 이 경로는 읽기이며, 이번에 수정한 Store 쓰기 누수와 구분한다. 이 파일은 쓰기 범위 밖이므로 그대로 두었다. 앱 전체의 일반 Preferences 읽기 차단까지 완료했다고 하지 않으며, 이 읽기 관측만을 영구 설치 차단 사유로 삼지 않는다.
4. harness의 build-for-testing fallback을 제거했다. 공식 `xcodebuild.xctestrun(5)`의 `UseDestinationArtifacts=true`는 목적지의 기존 artifacts를 사용하고 테스트 artifacts를 설치하지 않는다. `destination_artifacts_run`은 v1/v2에서 단일 UI target만 허용하고 TestHostPath/TestBundlePath/UITargetAppPath/DependentProductPaths를 제거한 뒤 기존 runner와 정상 앱 bundle identifier로 연결한다. 새로운 runner/app 설치를 요구하는 local product 경로를 넘기지 않는다. 정상 Debug runtime readback과 기존 runner identity 영수증·입력 xctestrun의 고정 SHA가 없으면 진행하지 않는다. 이 전환의 실제 기기 실행은 부모의 공유 구간에 남긴다.
5. Debug 격리 테스트 종료 후 플래그 없는 정상 실행으로 돌아갈 때 기존 keychain 참조·마지막 Mac·원래 연결/오디오 의도와 전체 사용자 데이터가 그대로임을 아직 검증하지 않았다. 실제 설치·정상 복귀의 공유 구간은 부모가 소유한다.

## 기존 공개 bootstrap 참조

부모가 제공한 공개 리소스는 `/Volumes/BT-Workspace/Development-Archives/BT_CCR-ipad/owner-mac-bootstrap-20261022/public-profile-from-ipad-saved.json`이며, SHA-256은 `7bcf8ce74bf4292d1a20b07d45bfa0c040957e1ade3d80dd4be37c5eb96cf8c7`이다. 원본을 변경하거나 키를 복사하지 않는다.

`owner_bootstrap_identity`는 후보 설정의 `ownerBootstrapProfile`과 `ownerBootstrapSHA256`를 읽기 전용으로 대조하고 기존 provisioner의 공개 schema 검사를 재사용한다. 값의 본문·인증정보는 반환하지 않는다. 이 검사는 설치나 현재 Host 일치의 승인·수용이 아니다. 정상 bundle 설치 후보는 반드시 이 승인된 실제 공개 리소스 identity와 기존 keychain 참조를 보존해야 한다. synthetic bootstrap은 미설치 단위/SDK 검사에만 허용한다. legacy deploy는 계속 held다. deploy-prepared는 이 승인된 SHA를 독립 상수와도 대조하고 signed app 안의 동일 리소스·기존 설치 서명 참조와 일치해야 진행한다.

## 자동 검사

```sh
python3 -B Scripts/ipad-test-runtime/test_adapter.py
```

Apple SDK 검사는 storage-route가 확인한 외장 증거 디렉터리를 지정한다.

```sh
CCR_NATIVE_ADAPTER_TEST_DIR=/Volumes/BT-Workspace/Development-Archives/BT_CCR-ipad/rea-completion-20261028/adapter-evidence/native \
python3 -B Scripts/ipad-test-runtime/test_adapter.py
```

legacy CLI의 사전 차단과 준비 증거가 없는 accept/harness의 무부작용 종료를 검사한다. 정상 준비 fixture는 실제 production 사전검사 함수를 거쳐 install/격리 launch/test-without-building 명령과 xcresult 확인에 도달한다. source/metadata/서명/입력 변조, runner 미설치 이력·없는 method는 거부한다. core 검사는 실제 임시 파일의 CAS·scene/asset/note SHA·사용자 바이트·UUID 정리까지 확인하고, 이미 개별 검증하는 rotation/comment/review 하위 흐름만 별도 fixture로 격리한다. 명령·기기 copy/HTTP 경계는 mock이다. 순수 xctestrun 변환·xcresult parser 시험에서만 사전검사 의존성을 mock하며 운영 우회 옵션은 없다. native Debug 검사는 실제 flagged context와 잘못된 context에서 일반 defaults 읽기/쓰기를 실패시키는 객체를 전달하고, 격리 설정 저장→새 Store 재열기와 비어 있지 않은 전체 Preferences fixture의 바이트 불변을 확인한다.

기존 descriptor·release 등록은 그대로이며 이 후보를 testAccepted로 승격하지 않는다. 기존 진단 앱 강제 제거, 새 앱·runner 설치, 실기기 조회·Host·오디오·키·권한·계정 변경은 하지 않는다.

## 기존 normal68 보존 절차의 재사용

`normal68-device-20261026/normal68-install-preservation.json`, `normal68-observation.json`, `normal68-post-reconnect-preservation.json`, `normal68-preferences-delta.json`을 읽기 전용으로 확인했다. 당시 정상 설치의 보호 파일·note recovery·Preferences 바이트 보존과 재연결 뒤 `Sill.savedMacs.infoIssuedAt` 변경 관측은 과거 세대의 구체 근거다. snapshots의 원본별 byte hash와 metadata 분리를 이번 소스에 재사용했다. 이 timestamp 변화를 일반적인 Preferences 변경 허용으로 확장하지 않으며 최신 후보는 최신 before/after와 정확한 설치 버전·원본 bundle/team을 다시 확인해야 한다.

## 기존 runner만 사용하는 준비 입력

`existingXctestrun`/`existingXctestrunSHA256`, `existingRunnerReceipt`/`existingRunnerReceiptSHA256`가 필요하다. runner 영수증은 `ccr.known-installed-runner/v1`이며 `lineage`에 아래 `ccr.known-installed-artifact/v1` 참조를 넣는다. 로컬 runner의 서명·executable hash·설치 명령·설치 후 metadata와 최신 `devicectl device info apps --bundle-id …` metadata를 대조한다. `installed=true` 자가 선언을 입력으로 사용하지 않는다. 실제 보존 test binary를 nm/swift-demangle로 읽고 요청 method가 있는지도 검사한다.

가장 가까운 보존 입력은 `/Volumes/BT-Workspace/Development-Archives/BT_CCR-ipad/normal68-device-20261026/HarnessDerivedData/Build/Products/CanvasBridge_iphoneos27.0-arm64.xctestrun`이다. runner는 `com.ambrion.rea.appaudit.UITests.xctrunner`, 상대 test bundle은 `__TESTHOST__/PlugIns/CanvasBridgeUITests.xctest`다. 원 project의 `com.ambrion.rea.appaudit` 대상 경로는 파생 run에서 제거하고 정상 Sill bundle을 지정한다. 로컬 보존 binary의 서명과 22개 method를 실제 확인했다. `harness-build-result.json`은 `installed=false`인 빌드 근거이므로 runner 설치 이력으로 쓰지 않는다. 이후 보존 xcresult에서 공식 Xcode 설치·실행 이력과 10월28일 inventory의 동일 URL을 연결했다. 아래 Xcode 전용 분기를 사용하며 devicectl install JSON으로 꾸미지 않는다. 현재 기기 설치내용은 별도로 대조한다.

`deployment.json`은 정상 Debug 배포의 artifact manifest, 보호 baseline, 설치 후 metadata hash, source와 UUID를 묶는다. accept/harness는 원 signed artifact와 staged 사본 및 준비 context의 고정 SHA를 재검사하고 최신 앱 metadata·실행 PID/경로·runtime hash를 읽는다. 원본 xctestrun을 수정하지 않고 `ExistingRunner.xctestrun`만 만든다. 실제 검증은 정확한 요청 method가 한 번 실행·통과했는지 xcresult까지 확인한다. 기존 runner에 없는 새 method를 생성하지 않는다. fixture 교체 전에는 확인한 격리 PID만 중지한다. 정상 앱의 다른 PID가 보이면 중지·교체하지 않는다. 시험 state가 비워져 runtime.json이 없어진 경우에는 직전 중지 영수증과 최신 PID 부재를 함께 확인한 뒤 기존 runner로 다시 연다.

`accept`는 기존 source guard·release contract·native/vault/CAS/역방향/rotation/comments/review/xcresult/readback/보호 snapshot/fixture cleanup 검사를 유지한다. `deploy-prepared`는 설치와 격리 source readback만 담당하며 이 UI 검사를 자동 실행하지 않는다. 일반 정상 실행 복귀는 부모의 명시 단계다.

준비된 8793 relay를 빌리려면 `existingRelayReceipt`/`existingRelayReceiptSHA256`를 지정한다. schema `ccr.existing-ipad-test-relay/v1`의 필드는 testId/address, 기존 lifecycle의 leaseId/owner/serviceId/generation/pid/birth, vault, encoder/encoderSHA256/encoderSourceCommit, configurationPath/configurationSHA256다. 이것은 기존 lease와 설정 파일의 pinned 참조이며 별도 서비스 원장이 아니다. authoritative lease의 현재 process/birth/만료·8793 listener, source generation과 argv의 기존 relay.js/설정 경로, private config의 vault/token/host/port/relayRepo 및 시험 소유 store/snapshot/hidden/audit 경로를 대조한다. vault는 `work/isolated-vault/UUID`여야 하고 외부 symlink는 거부한다. 기존 encoder의 exact source/hash와 ready 응답도 요구한다. 서버 start/renew/release는 하지 않으며 cleanup은 기존 relay를 보존하고 이 UUID vault와 기기 state만 비운다. 준비된 서버가 이 namespace를 사용하지 않으면 부모가 기존 공유 구간에서 준비해야 하며 worker가 새 서버로 대체하지 않는다.

공식 로컬 근거는 `/Applications/Xcode.app/Contents/Developer/usr/share/man/man5/xcodebuild.xctestrun.5`의 destination artifacts 절이다. legacy 빌드는 정상 후보 경로로 전환하지 않는다. 새 경로는 부모가 이미 준비한 signed artifact를 읽고, 현재 설치 build보다 높은 버전과 실제 owner bootstrap identity를 검사하며 metadata를 바꾸거나 재서명하지 않는다.

## 준비된 정상 artifact 설치

```sh
python3 -B Scripts/ipad-test-runtime/adapter.py deploy-prepared --config PRIVATE_JSON
```

실행은 부모가 lease와 공유 기기·미디어 구간을 조율한 뒤 수행한다. 이 단위에서는 실행하지 않았다. `repo`는 clean 공식 integration이고 기존 source guard를 통과해야 한다. `outputRoot`는 기존 storage-route 외장 하위 경로다. 일반 설정의 deviceUDID/developmentTeam/leaseFile/relayHost/relayPort 외에 다음 입력을 요구한다.

- `preparedArtifact`: 부모가 이미 서명한 정상 Sill.app. 이 함수는 빌드·재서명·Info.plist 갱신을 하지 않는다.
- `preparedArtifactReceipt`와 `preparedArtifactReceiptSHA256`: 부모 빌드/검사 원본 영수증과 정확한 파일 SHA.
- `installedIdentityReceipt`와 `installedIdentityReceiptSHA256`: 기존 설치 artifact 이력 참조와 정확한 파일 SHA. 아래 schema를 따른다.
- `preparedContext`와 `preparedContextSHA256`: 기존 격리 relay의 준비된 시험 context 파일과 SHA. 함수가 인증 token이나 relay 서버를 새로 만들지 않는다.
- `ownerBootstrapProfile`와 `ownerBootstrapSHA256`: 위 승인된 실제 공개 리소스와 SHA.

artifact 영수증 schema는 `ccr.signed-ipad-artifact/v1`이다. commit/tree, bundleIdentifier, team, build, configuration, ownerBootstrapSHA256, entitlementsSHA256, files, manifestSHA256, buildSettings를 포함한다. files는 app 하위 모든 regular file의 상대 경로→SHA mapping이며 symlink는 거부한다. manifestSHA256은 files의 UTF-8 canonical JSON(sort_keys=True, separators=(',', ':'), ensure_ascii=False)의 SHA다. entitlementsSHA256은 실제 codesign에서 추출한 plist를 `plistlib.dumps(sort_keys=True)`로 직렬화한 SHA다.

buildSettings는 CONFIGURATION=Debug, SWIFT_ACTIVE_COMPILATION_CONDITIONS 배열의 DEBUG, PRODUCT_BUNDLE_IDENTIFIER, DEVELOPMENT_TEAM, CURRENT_PROJECT_VERSION을 포함한다. signed executable과 이 부모 빌드 증거를 같은 artifact manifest로 묶는다. metadata에 Debug라고 적었다는 이유만으로 임의 Release artifact를 허용하지 않는다. source commit/tree와 source identity verified가 signed Info와도 일치해야 한다.

코드 서명은 strict 검증과 Apple anchor/정상 identifier/Team requirement를 확인한다. 실제 entitlements의 application identifier·team·get-task-allow를 대조하며 embedded provisioning의 서명 해석·Team·만료·기기 등록·app/keychain 허용 범위도 검사한다. keychain을 읽거나 복사하지 않고, 기존 보안 entitlement map과 비교해 get-task-allow 이외 변경을 거부한다. 새 인증서·프로파일·페어링·권한을 만들지 않는다.

설치 참조 schema는 `ccr.known-installed-artifact/v1`이다. `artifact`(보존 app 경로), `artifactManifestSHA256`, `signingReadbackPath`/`signingReadbackSHA256`, `installRecordPath`/`installRecordSHA256`, `metadataPath`/`metadataSHA256`를 요구한다. manifest는 위 files map의 canonical digest다. signing readback의 CFBundleIdentifier/CFBundleVersion, executableSHA256, entitlements, signatureValid를 실제 app의 codesign·Info·binary와 대조한다. 정상 앱은 기존 CCRSourceCommit/Tree/IdentityVerified와 bootstrapSHA256도 일치해야 한다. install JSON의 성공 outcome·정확한 UDID·동일 보존 app 경로, 설치 결과 URL과 당시 metadata의 단일 bundle/build를 연결한다. 최신 metadata의 row canonical hash와 deviceIdentifier도 같아야 한다. 후보 build는 현재 build보다 엄격하게 커야 한다.

서명 entitlement는 **로컬 artifact에서 직접 계산**하고 get-task-allow만 제외해 후보와 비교한다. 실제 normal68에는 명시적 keychain-access-groups가 없으며 누락을 새 group 생성으로 보충하지 않는다. `signingReadbackVerified=true`나 부모가 작성한 securityEntitlements map을 설치 참조 입력으로 받지 않는다. 증거 종류는 `known-installed-artifact-lineage`, `remoteSignatureReadback=false`다. 최신 기기 서명 바이트를 직접 추출했다는 주장이 아니다. devicectl apps metadata에는 전체 entitlements가 없으므로 해당 명령으로 서명 검증을 대체하지 않는다.

로컬 실제 검사는 보존된 `build68-20261026/.../Sill.app`, `signed-source-readback.json`, `normal68-install.json`, `normal68-after-install-before-launch-installed-user-app.json`의 pinned SHA를 production validator에 전달해 수행했다. Apple requirement는 파일명 해석을 피하도록 `=anchor …` 리터럴로 전달하며 실제 codesign 통과와 mock 명령 검사를 구분한다. 공개 profile/서명/metadata의 과거 연결 확인은 최신 기기 설치/원본 보존 수용을 대신하지 않는다.

시험 context는 기존 `ccr.ipad-test-context/v1` schema, exact source, UUID, private IPv4의 8793 relay와 준비된 test token을 가진다. 사용자 실사용 relay 8791은 허용하지 않는다. 원본 context 내용이나 token을 stdout·일반 로그에 남기지 않는다.

흐름은 로컬 artifact/서명 검증 → 현재 앱 metadata/보호 파일/전체 Documents·Preferences snapshot → private artifact 사본과 동일 SHA 검증 → 직전 lease/source/입력·상태 재검사 → 시도 영수증 원자 기록과 fsync → 정상 bundle install → 새 metadata/기존 사용자 바이트 대조 → UUID context/state만 앱 컨테이너에 복사 → --ccr-test-runtime launch → source/executable/build/launch PID/실제 실행 경로 대조 → 최종 사용자 바이트와 새 metadata 대조다. 실제 쓰기는 설치와 UUID 시험 경로에 한정한다. 원본 폴더 초기화·keychain 접근·정상 실행은 하지 않는다.

`prepared-install-attempt.json`이 있으면 같은 의도를 자동 재설치하지 않는다. 결과 불명확·설치 후 데이터 변화·runtime 불일치는 held로 보존하며 자동 rollback, 버전 내림, 앱 삭제, 일반 Sill launch를 하지 않는다. 결과는 `normalReturnRequired=true`, `functionalAcceptance=false`다. 부모가 미디어·포커스 구간을 확보해 정상 복귀를 명시적으로 수행해야 한다.

PreparedInstallContract는 완전한 fixture가 실제 install/격리 launch 명령을 생성하는 경로와 사전조건 실패·중간 입력 변조·설치 결과 미확인·설치/격리 후 데이터 변화·잘못된 runtime/PID 경로의 차단을 검사한다. commands와 devicectl copy는 mock이며 실기기 성공을 뜻하지 않는다.


## 공식 Xcode runner 설치 이력 분기

`ccr.known-installed-artifact/v1`에 `installEvidenceKind=xcode-xcresult`를 넣으면 runner 전용 분기로 검증한다. 정상 Sill 설치 참조와 기존 devicectl 분기는 그대로다. 이 분기에는 fake installRecord/signingReadbackVerified 입력이 없다. 로컬 서명은 매번 직접 검증하며 `remoteSignatureReadback=false`를 유지한다.

최상위 입력은 artifact/artifactManifestSHA256, metadataPath/metadataSHA256이며 `xcode`에는 다음 필드를 넣는다.

- xcresultPath/xcresultManifestSHA256: 원본 보존 xcresult의 모든 regular file map을 canonical digest로 고정한다.
- invocationLogPath/invocationLogSHA256/invocationSHA256: 원본 Xcode stdout 파일 SHA와 유일한 xcodebuild argv를 shlex로 읽은 문자열 배열의 canonical digest다. exact test-without-building·UDID·method·결과 bundle 경로를 대조한다. 원본 xctestrun의 과거 실행 당시 SHA를 새로 추정하지 않는다.
- actionSHA256/sessionSHA256: 원본 xcresult에서 공식 xcresulttool로 다시 읽은 action JSON의 canonical digest와 export diagnostics의 유일한 Session-CanvasBridgeUITests 로그의 raw SHA다. 별도의 임의 JSON을 action 입력으로 받지 않는다.
- method: 이력을 연결하는 실제 단일 Passed method. 보존 사례는 testReviewReopen이다.
- compiledTestsSHA256: 설치 이력에 연결된 local signed runner 안의 실제 test binary SHA다.

validator는 action의 유일한 설치 group에서 성공 result/exitCode와 Successfully installed, 같은 group의 runner launch·AppInstallationResult·remote URL을 검증한다. 실제 testDetails.runnablePath와 local artifact는 samefile로 대조한다. Session 로그의 local bundle mapping과 기기 testBundleURL도 같은 경로여야 한다. summary는 전체 실행 1개·Passed 1개·실패/skip/expected failure 0개여야 하고, 기존 actual_xcresult의 exact method/단일 configuration/device 및 UDID 검사도 통과해야 한다. 보존 metadata의 공식 apps 명령/UDID/성공·bundle/build/URL도 연결한다.

현재 지원 대상은 formal-runtime/3e2bfd…의 실제 설치 이력과 연결된 21-method runner다. normal68의 별도 22-method artifact와 SHA가 다르다. 현재 accept core의 필수 16개를 모두 확인하며, testReviewSelectedGrade는 이 runner에 없다. 요청하면 최신 기기 metadata 조회 전에 `existing_runner_method_unavailable:testReviewSelectedGrade`로 거부한다. 새 method·runner 업데이트로 보충하지 않는다.

`xcode-runner-lineage.json`에는 artifact/xcresult/호출/action/session/compiled binary의 pinned SHA, 사용 가능한 method, wrapper/test bundle의 Xcode·SDK 값과 실제 로컬 도구 버전을 기록한다. 제품 기능의 source identity는 기존 정상 Sill 실행 executableSHA256·commit/tree/runtime readback이 정본이며 runner 증거로 대체하지 않는다.

부모의 다음 lease에서 공식 `devicectl device info apps --device <동일 UDID> --bundle-id com.ambrion.rea.appaudit.UITests.xctrunner --json-output <기존 증거 경로>`를 한 번 읽는다. 현재 CoreDevice identifier, 단일 runner row의 exact URL/build=1/containerAccessible=true 및 canonical SHA가 10월28일 보존 row와 같아야 한다. `verified_runner`가 이 비교를 유지한다. 증거 종류는 known-installed-artifact-lineage-from-xcode이며 현재 기기의 서명/파일 SHA 직접 추출 보장은 아니다. 다르면 held로 두고 새 설치나 자가 선언으로 보충하지 않는다.

검사 범위는 실제 보존 xcresult·로컬 codesign 읽기와 그 action/session/호출/metadata 필드의 상관관계 변조, 다른 normal68 artifact, 0 tests·복수 Passed/실행의 거부다. 도구 응답 변조 fixture는 원본 증거를 수정하지 않는다. 기기 조회·설치·GUI는 수행하지 않는다.


## Debug loader와 실제 구현 이미지 readback

`ccr.ipad-test-runtime/v1`에 `codeImages`와 `loadedCodeImagePaths`를 추가했다. 각 map의 key는 main executable 이름과, 존재할 때 `<executable>.debug.dylib`다. main의 기존 executableSHA256 필드는 유지한다. receipt는 MachO의 실제 dyld 이미지 목록에서 같은 파일 identity(device/inode)가 로드됐는지 확인한 뒤 해당 파일 바이트의 SHA와 실제 로드 경로를 기록한다. dylib 파일이 존재하지만 로드되지 않았거나 읽을 수 없으면 receipt를 갱신하지 않는다.

prepared 경로는 부모가 최종 서명한 app manifest에서 같은 image 집합과 SHA를 계산하고 runtime readback의 exact map·설치 URL 아래 실제 로드 경로를 대조한다. deployment에는 그 map과 canonical codeImagesSHA256을 보존하고 runtimeId에도 map digest를 쓴다. 재진입 및 최종 accept readback에서도 재검사한다. main loader가 같은 다른 구현 dylib, 빠진/추가 image, 다른 로드 위치 및 새 필드 없는 old runtime/deployment는 명시적으로 held다. 조용히 main-only 검증으로 fallback하지 않는다. dylib 자체가 없는 빌드는 명시적인 main-only map과 실제 로드 경로를 요구한다.

이 새 필수 readback은 prepared 후보에 적용한다. 기존 실제 signed68의 known-installed 설치 이력 참조에 새 runtime 필드를 요구하거나 과거 source를 새 검증 통과로 바꾸지 않는다. unsigned build4의 Info/버전을 수정하거나 설치 후보로 삼지 않는다. 부모가 최종 통합 후 실제 설치68보다 높은 CURRENT_PROJECT_VERSION으로 정식 Xcodebuild·서명을 수행하고 그 최종 signed manifest를 사용해야 한다.

NativeCodeImagesContract는 별도 Mac 명령행 fixture(정상 Sill 설치 후보가 아님)에서 실제 main/dlopen dylib의 파일 SHA·로드 경로와 실패 시 receipt 원바이트 보존을 확인하고 같은 Model을 iOS27 SDK로 typecheck한다. CanvasRuntime receipt 함수의 launchState 인자는 그 격리 fixture 주입용이며 기본은 기존 launch다. 실제 iPad 이미지/기기 readback·부모 제품 수용을 완료했다고 표시하지 않는다.


### R1: loaded UUID와 파일 UUID 결속

경로의 현재 inode만으로 이미 로드된 파일을 증명할 수 없다. receipt는 main과 Debug dylib 각각에 대해 `_dyld_get_image_header`의 실제 LC_UUID를 읽고, 해시를 계산하는 동일 Data의 Mach-O UUID와 CPU/subtype별로 대조한다. thin64와 fat/fat64의 해당 slice만 지원하며 UUID 누락·중복·일치하지 않는 아키텍처·경로 교체는 거부한다. 로드된 Debug dylib가 디스크에서 사라진 경우에도 main-only로 축소하지 않는다. `codeImageUUIDs`를 추가하고 prepared readback에 필수로 요구하므로 이 결속 필드가 없는 old receipt는 거부한다. 이는 file hash와 loaded LC_UUID의 결속이며 실행 메모리 전체의 SHA나 현재 기기 서명 직접 추출로 부르지 않는다.

실제 Mac fixture에서 정상 A/B, A를 계속 실행하면서 dylib 경로만 B로 교체, main 경로 교체, 로드된 dylib 삭제를 검사했다. 변경 경로는 receipt를 갱신하지 않고 이전 바이트를 보존한다. 실제 iPad에서 파일 교체가 가능함이나 전체 prepared 설치 우회가 입증됐다는 의미는 아니다.


### R2: 단일 Xcode 실행 문맥

session 전체에서 세 문자열이 발견되는 것만으로 결속하지 않는다. 단일 Beginning test session의 ID/host PID, 같은 host의 RemotePath, 단일 runner의 Loading test bundle/active configuration PID와 순서를 확인한다. active configuration 안의 sessionIdentifier·testBundleURL·testApplicationDependencies의 runner mapping을 함께 검증하고 같은 session 파일의 중복·모순 URL/mapping은 거부한다. 과거 정상 문구를 붙인 현재 다른 container, 서로 떨어진 진단 문구, 중복 session, 다른 host/runner PID 및 다른 session ID는 거부한다. 이는 xcode_install_identity 파서의 반례 수정이며 전체 pinned xcresult/서명/device 검증이 우회됐다는 주장이 아니다.


## CanvasConflictRecovery 보존 범위

사용자가 확정한 새 복구 원본 위치는 정확히 `Library/Application Support/CanvasConflictRecovery/`다. ORIGINALS에 이 디렉터리를 추가했고, 기존 Documents/전체 Preferences와 같은 전체 tree SHA 계산을 재사용한다. choice/local-UUID/attempt-UUID뿐 아니라 내부 모든 regular file과 빈 디렉터리를 기록한다. filename prefix 필터는 없다. 디렉터리 부재는 null, 존재하는 빈 tree는 빈 map, 파일·하위 디렉터리 추가/삭제/변경은 다른 map으로 구분한다. symlink·비정규 파일·기존 recovery snapshot 목적지 재사용은 거부하고 원본·이전 증거를 삭제하지 않는다.

여러 페이지 문서의 `Library/Application Support/CanvasDocumentSource.json`도 ORIGINALS의 고정 파일로 보호한다. 전체 문서 캐시뿐 아니라 미확인 전송·명시 복구 의도가 들어 있으므로, 기존 scene 파일이나 선택 페이지 snapshot으로 대신하지 않는다. 기존 SHA 비교를 그대로 사용해 부재·추가·바이트 변경·삭제를 구분한다. 목록 확장과 격리 단위 검사는 실제 기기 snapshot·설치·복원 완료를 뜻하지 않는다.

이 key를 캡처하지 않은 과거 snapshot을 null/부재로 추정하지 않는다. 부모 설치 전 새 adapter로 전체 보호 baseline을 얻어야 한다. 이 변경은 명명된 디렉터리의 읽기/해시 보존뿐이며, runtime.json이나 일반 Application Support 바깥 쓰기 허용을 넓히지 않는다. Helm의 별도 WT가 새 conflict 파일 URL과 격리 whitelist를 정확한 디렉터리·UUID로 제한하고 부모가 의미 통합한다. 기존 scene/outbox/recovery 위치는 그대로다. 실제 기기 copy 및 최신 후보 보존 수용은 부모 lease의 후속 단계다.

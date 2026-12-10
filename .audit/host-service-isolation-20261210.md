# 실제 HostCore 격리 서비스 검사

운영 Host246과 연결을 유지한 채 실제 Host 서비스·원격 handshake·입력을 합성 화면과 임시 정체성으로 검증하라는 사용자 인계를 따른다. product 기준은18a607788de08d6195e094cbfc72e576fafb2143/treecd715247815b07b2484b39304792b60fcbf658b5이며 Sources와Package.swift는 변경하지 않는다.

Pstack 검증 경로와 Ponytail full을 적용해 기존 PEER_STREAM_CONTRACT/startPeerContract/RemoteServer/Door/RemoteTLS/SyntheticCapture/InputInjector.dryRun을 재사용한다. 일반 --synthetic CLI는 catalog.start/refreshWindows를 호출하고, RemoteAccess.apply는 Core command.sock과 watcher를 시작할 수 있어 실행하지 않는다. 계약 진입점은 catalog를 시작하지 않고 진짜 peer/session/input 경로에 합성 driver만 공급한다. RemoteAccess/Keychain/기존pairing/Core/실기/권한/오디오를 사용하지 않는다.

새 test main은 임시 memory key/trust와TLS1.3 loopback 두 peer, 합성 software HEVC의 epoch별 실제 parameter/frame, 정상/타peer/stale 입력, 상대 해제·재연결, 실패 Sentry의 거부를 관측한다. 실제 macOS 입력은 기존 dryRun으로 유지하고 listener/client를 loopback으로 제한한다. 추가 OS sandbox는 적용하지 않는다. decoder 수용과 encoder drain 완료, 정상 서명247 앱 startup 및 full product acceptance를 주장하지 않는다.

runner는 storage-route 외장 출력, 제품 소스 before/after hash, compiler·최종 main/binary hash와 Git에 결합한 artifact manifest, clean sourceguard, single execution intent, lifecycle TTL lease와 exact cleanup, before/after 운영앱 inode/PID를 연결한다. stdio는 held fd를 lifecycle에 전달하며 main은 stdout의 단일결과행만 쓴다. source와실제실행 근거는 외장 host247-service-isolation-20261210 원본에서 연결한다. 실제 실행은 독립 사전검수 뒤 Root만 한 번 수행하며 실패를 새ID 반복이나 가짜 성공으로 바꾸지 않는다.

Core 원담당의 읽기 대조상 현재 full Host acceptance adapter/requiredChecks와 actual cutover evidence는 없다. 이 격리 서비스 결과가 성공해도 managed/testAccepted/productionEligible/actualHostAccepted로 승격하지 않는다. 인코더 단독 실험과 기존 Core/파일 전환 검사는 반복하지 않는다. ARENA와 순정Goal은 사용하지 않는다.


추가 Root sandbox의 localhost 주소 문법은 바로잡았으나 system/Python/자체 arm64 C stdout 전제 실험에서 dyld CacheFinder/ignition_halt 전초기화 종료가 반복됐다. 실제 Host 서비스·TLS/키·입력은 실행되지 않았다. 해당 가드를 느슨하게 하거나 cache/권한 범위를 넓히는 반복을 중단하고, 기존 peer-coordinator 검사와 같은 native 계약 표면을 사용한다. 이는 새로 만든 보조 sandbox를 쓰지 않는 선택이며 원래 trust/requirePairing/Sentry/source/epoch/dryRun 조건을 해제하지 않는다. Kernel sandbox가 보장한 것처럼 보고하지 않고, 실제 입력·외부 네트워크 부재는 검수된 코드와 loopback/dry 결과 범위로만 구분한다.

R1 수정은 준비 artifact 전체 SHA를 Git fixture-manifest에 결합하고 임의 binary와 최소 fake 성공을 거부한다. R2는 release 실패까지 발생해도 primary 오류와 사후 snapshot·독립 영수증 기록을 시도하도록 cleanup을 분리한다. R3은 유효 window10 요청이 실패 Sentry에서 거부되고 보호 복구 후 같은 요청의 실제 HEVC까지 허용되는 양방향 비교다.

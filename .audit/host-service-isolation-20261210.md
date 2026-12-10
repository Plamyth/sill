# 실제 HostCore 격리 서비스 검사

운영 Host246과 연결을 유지한 채 실제 Host 서비스·원격 handshake·입력을 합성 화면과 임시 정체성으로 검증하라는 사용자 인계를 따른다. product 기준은18a607788de08d6195e094cbfc72e576fafb2143/treecd715247815b07b2484b39304792b60fcbf658b5이며 Sources와Package.swift는 변경하지 않는다.

Pstack 검증 경로와 Ponytail full을 적용해 기존 PEER_STREAM_CONTRACT/startPeerContract/RemoteServer/Door/RemoteTLS/SyntheticCapture/InputInjector.dryRun을 재사용한다. 일반 --synthetic CLI는 catalog.start/refreshWindows를 호출하고, RemoteAccess.apply는 Core command.sock과 watcher를 시작할 수 있어 실행하지 않는다. 계약 진입점은 catalog를 시작하지 않고 진짜 peer/session/input 경로에 합성 driver만 공급한다. RemoteAccess/Keychain/기존pairing/Core/실기/권한/오디오를 사용하지 않는다.

새 test main은 임시 memory key/trust와TLS1.3 loopback 두 peer, 합성 software HEVC의 epoch별 실제 parameter/frame, 정상/타peer/stale 입력, 상대 해제·재연결, 실패 Sentry의 거부를 관측한다. 실제 macOS 입력은 dryRun으로 유지하고 OS sandbox에서도 hid-control/appleevent-send와 non-loopback network를 거부한다. decoder 수용과 encoder drain 완료, 정상 서명247 앱 startup 및 full product acceptance를 주장하지 않는다.

runner는 storage-route 외장 출력, 제품 소스 before/after hash, compiler·최종 main/binary hash, clean sourceguard, single execution intent, lifecycle TTL lease와 exact cleanup, before/after 운영앱 inode/PID를 연결한다. stdio는 held fd를 lifecycle에 전달하며 main은 stdout의 단일결과행만 쓴다. source와실제실행 근거는 외장 host247-service-isolation-20261210 원본에서 연결한다. 실제 실행은 독립 사전검수 뒤 Root만 한 번 수행하며 실패를 새ID 반복이나 가짜 성공으로 바꾸지 않는다.

Core 원담당의 읽기 대조상 현재 full Host acceptance adapter/requiredChecks와 actual cutover evidence는 없다. 이 격리 서비스 결과가 성공해도 managed/testAccepted/productionEligible/actualHostAccepted로 승격하지 않는다. 인코더 단독 실험과 기존 Core/파일 전환 검사는 반복하지 않는다. ARENA와 순정Goal은 사용하지 않는다.

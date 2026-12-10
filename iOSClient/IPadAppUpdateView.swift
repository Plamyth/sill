import SwiftUI

private struct IPadAppUpdateActionKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var openIPadAppUpdate: () -> Void {
        get { self[IPadAppUpdateActionKey.self] }
        set { self[IPadAppUpdateActionKey.self] = newValue }
    }
}

struct IPadAppUpdateView: View {
    @ObservedObject var controller: IPadAppUpdateController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var isOpeningTestFlight = false
    @State private var testFlightMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section("현재 실행 중인 앱") {
                    LabeledContent("버전", value: controller.installed.version.isEmpty ? "미확인" : controller.installed.version)
                    LabeledContent("빌드", value: controller.installed.build.isEmpty ? "미확인" : controller.installed.build)
                    source("소스 커밋", value: controller.installed.sourceCommit)
                    source("소스 트리", value: controller.installed.sourceTree)
                }
                if !Self.releaseNotes.isEmpty {
                    NavigationLink {
                        List(Self.releaseNotes) { note in
                            VStack(alignment: .leading, spacing: 8) {
                                Text("\(note.version) (\(note.build))").font(.headline)
                                if controller.installed.version == note.version, controller.installed.build == note.build {
                                    Text("현재 버전").font(.caption).foregroundStyle(.secondary)
                                }
                                ForEach(note.changes.indices, id: \.self) { index in
                                    Text(note.changes[index])
                                }
                            }
                            .padding(.vertical, 6)
                        }
                        .navigationTitle("업데이트 노트")
                        .accessibilityIdentifier("iPadReleaseNotes")
                    } label: {
                        Label("업데이트 노트", systemImage: "list.bullet.rectangle")
                    }
                    .accessibilityIdentifier("iPadReleaseNotesLink")
                }
                Section("공식 업데이트") {
                    if controller.hasApprovalFeed {
                        Text(controller.message)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("iPadAppUpdateStatus")
                        if controller.isChecking { ProgressView("업데이트 확인 중") }
                        Button("업데이트 확인 및 설치", systemImage: "arrow.down.app") {
                            controller.checkAndInstall { url in
                                await withCheckedContinuation { continuation in
                                    openURL(url) { accepted in continuation.resume(returning: accepted) }
                                }
                            }
                        }
                        .frame(minHeight: 44)
                        .disabled(!controller.canCheck)
                        .accessibilityHint("최신 승인을 새로 조회한 뒤 Apple 설치 화면을 엽니다. 설치 확인은 OS에서 진행합니다.")
                        .accessibilityIdentifier("iPadAppUpdateInstall")
                        if controller.canCancel {
                            Button("작업 대기 취소", role: .cancel) { controller.cancel() }.frame(minHeight: 44)
                        }
                        Text("다운로드·패키지 서명 검증·설치는 Apple이 담당합니다. Apple 화면이 열려도 설치 완료를 뜻하지 않습니다.")
                            .font(.footnote).foregroundStyle(.secondary)
                        Text("TestFlight 초대와 CCR 앱 ID의 관계는 승인 발행자가 확인합니다. 앱은 URL만으로 그 관계를 독자 검증하지 않습니다. 참여 자격·최종 빌드·설치는 Apple에서 확인합니다. 개발 배포채널은 지원하지 않습니다.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        if let testFlightMessage {
                            Text(testFlightMessage)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("iPadAppUpdateStatus")
                        }
                        if isOpeningTestFlight { ProgressView("TestFlight 여는 중") }
                        Button("TestFlight에서 업데이트 확인", systemImage: "arrow.up.forward.app") {
                            openTestFlight()
                        }
                        .frame(minHeight: 44)
                        .disabled(isOpeningTestFlight)
                        .accessibilityIdentifier("iPadAppUpdateTestFlight")
                    }
                }
            }
            .navigationTitle("업데이트")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { controller.cancel(); dismiss() } } }
        }
        .preferredColorScheme(.dark)
        .onAppear { controller.readback() }
        .onDisappear { controller.cancel() }
        .onChange(of: controller.state) { _, _ in
            AccessibilityNotification.Announcement(controller.message).post()
        }
        .onChange(of: testFlightMessage) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
    }

    private struct ReleaseNote: Decodable, Identifiable {
        let version: String
        let build: String
        let changes: [String]

        var id: String { "\(version)-\(build)" }
    }

    private static let releaseNotes: [ReleaseNote] = {
        guard let url = Bundle.main.url(forResource: "IPadReleaseNotes", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([ReleaseNote].self, from: data)) ?? []
    }()

    private func openTestFlight() {
        guard !isOpeningTestFlight else { return }
        isOpeningTestFlight = true
        testFlightMessage = nil
        openURL(IPadAppUpdatePolicy.officialTestFlightURL) { accepted in
            isOpeningTestFlight = false
            testFlightMessage = accepted
                ? "TestFlight 열기 요청을 전달했습니다. 업데이트·설치 결과는 TestFlight에서 확인하세요."
                : "TestFlight 업데이트 화면을 열지 못했습니다. 다시 시도하세요."
        }
    }

    private func source(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
            Text(IPadAppUpdatePolicy.isSHA(value) ? value : "미확인")
                .font(.caption.monospaced()).foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

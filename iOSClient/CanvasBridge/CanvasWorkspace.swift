import PencilKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

private struct CanvasPaperBackground: View, Equatable {
    let pattern: CanvasPagePaper.Pattern
    let width: Double
    let height: Double

    var body: some View {
        Canvas { context,_ in
            guard pattern == .grid else { return }
            var path = Path()
            for (a,b) in CanvasPagePaper.gridLines(width:width,height:height) {
                path.move(to:CGPoint(x:a.x,y:a.y)); path.addLine(to:CGPoint(x:b.x,y:b.y))
            }
            context.stroke(path,with:.color(.white.opacity(0.15)),lineWidth:1)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct CanvasWorkspace: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var store = CanvasStore()
    @StateObject private var dictation = CanvasDictation()
    @StateObject private var legacyInkTextEditing = CanvasInkTextEditing()
    @StateObject private var legacyInkSpacing = CanvasInkSpacingProposal()
    private var inkTextEditing: CanvasInkTextEditing { store.isDocumentSource ? store.documentGlyphEditor : legacyInkTextEditing }
    private var inkSpacing: CanvasInkSpacingProposal { store.isDocumentSource ? store.documentSpacingEditor : legacyInkSpacing }
    @State private var documentFilesMode = false
    @State private var pdfControlsOpen = false
    @State private var pageManagerOpen = false
    @State private var documentConflictOpen = false
    @State private var documentConflictConfirm = false
    @State private var documentDecision: CanvasRelay.ConflictDecision?
    @State private var sourcePickerOwner: CanvasDocument.PageSnapshot?
    @State private var inkSpacingOpen = false
    @State private var inkSpacingTask: Task<Void,Never>?
    @State private var inkTextDeleteOpen = false
    @State private var relayAddress = "http://192.168.45.4:8791"
    @State private var relayToken = ""
    @State private var connectionOpen = false
    @State private var exportOpen = false
    @State private var renderedExport: RenderedExportState = .idle
    @State private var renderedExportTask: Task<Void,Never>?
    @State private var importOpen = false
    @State private var workspacePickerOpen = false
    @State private var workspaceOpening = false
    @State private var workspaceFolder: URL?
    @State private var workspaceDocumentIDs: [UUID] = []
    @State private var workspaceDocumentsOpen = false
    @State private var inspectorOpen = false
    @State private var pendingNodeEdit: (sceneID: UUID, node: CanvasNode)?
    @State private var pendingCommentEdit: UUID?
    @State private var commentEditorOpen = false
    @State private var commentDiscardSession: UUID?
    @State private var commentSelection = NSRange(location:0,length:0)
    @State private var proposalSelection = NSRange(location:0,length:0)
    @State private var proposalInputBusy = false
    @State private var mathSelection = NSRange(location:0,length:0)
    @State private var handwritingSearchOpen = false
    @State private var handwritingSearchOwner: CanvasStore.HandwritingSearchOwner?
    @State private var handwritingQuery = ""
    @State private var dictationOpen = false
    @State private var vaultOpen = false
    @State private var vaultDirectory = ""
    @State private var vaultEntries: [CanvasRelay.VaultEntry] = []
    @State private var vaultStatus = ""
    private var epubReader: VaultEPUBReader? { store.epubReader }
    private var pdfReader: VaultPDFReader? { store.pdfViewReader }
    private var pdfLoading: Bool { store.pdfViewBusy || store.epubBusy }
    @State private var vaultDiscardOpen = false
    @State private var recoveryDiscardOpen = false
    @State private var noteRecoveryDiscardOpen = false
    @State private var pdfRecoveryDiscardOpen = false
    @State private var vaultReview: CanvasStore.VaultReviewSession?
    @State private var vaultReviewFilter: VaultReviewCard.Filter = .due
    @State private var vaultRawMarkdown = false
    @State private var noteConflict: CanvasRelay.NoteConflict?
    @State private var noteConflictLocal: NoteConflictLocalState?
    @State private var noteConflictChoice: NoteConflictLocalChoice?
    @State private var noteConflictArchive: NoteConflictLocalState?
    @State private var noteConflictBusy = false
    @State private var noteConflictMessage = ""
    @State private var noteConflictConfirm = false
    @State private var noteConflictDecision: CanvasRelay.ConflictDecision?
    @State private var noteConflictGeneration: UInt64 = 0
    @State private var syncedLocalSceneSha: String?
    @State private var syncedSceneSha: String?
    @State private var canvasNoteSha: String?
    @State private var pendingSceneSha: String?
    @State private var canvasVaultBlocked = false
    @State private var canvasSaveConflict: VaultSaveConflict?
    @State private var canvasConflictConfirmOpen = false
    @State private var canvasConflictOpen = false
    @State private var canvasConflict: CanvasRelay.VaultConflict?
    @State private var canvasConflictLocalSHA: String?
    @State private var canvasConflictDecision: CanvasRelay.ConflictDecision?
    @State private var canvasConflictPending: CanvasConflictChoice?
    @State private var canvasConflictStatus = ""
    @State private var canvasEditorSheet: CanvasEditorSheet?
    @State private var canvasConflictEpoch: UInt64 = 0
    @State private var canvasConflictSnapshotEpoch: UInt64?
    @State private var canvasConflictSnapshotAddress: String?
    @State private var canvasConflictSnapshotToken: String?
    @State private var canvasConflictReadToken: UUID?
    @State private var canvasSyncBusy = false
    @State private var canvasVaultEnabled = true
    @State private var vaultSceneID: UUID?
    @State private var vaultSyncAddress: String?
    @State private var projectionGeneration = ControlRoomConnectionGeneration()
    @State private var readProjection: ControlRoomProjection?
    @State private var projectionMessage: String?
    @State private var expandedCard: ControlRoomCardReference?
    @State private var pipPlacement = VoicePIPPlacement()
    @State private var pipDragOrigin: CGPoint?
    @State private var diagramMode: DiagramMode = .original

    private enum DiagramMode: String, CaseIterable {
        case original = "원본 그림"
        case diagram = "다이어그램"
        case split = "나란히 보기"
    }

    init() {
        if let connection = CanvasRelay.loadConnection() {
            _relayAddress = State(initialValue:connection.address)
            _relayToken = State(initialValue:connection.token)
            var data = try? CanvasLocalFile.read(Self.canvasVaultCheckpointURL())
            #if DEBUG
            if case .normal = CanvasRuntime.launch {
                data = data ?? UserDefaults.standard.data(forKey:"canvasVaultCheckpoint")
            }
            #else
            data = data ?? UserDefaults.standard.data(forKey:"canvasVaultCheckpoint")
            #endif
            let decoded = data.flatMap { try? JSONDecoder().decode(CanvasVaultCheckpoint.self,from:$0) }
            let matching = decoded.flatMap { $0.address == connection.address ? $0 : nil }
            if let checkpoint = matching ?? Self.recoveryCheckpointWhenMissing(address:connection.address) {
                _vaultSceneID = State(initialValue:checkpoint.sceneID)
                _vaultSyncAddress = State(initialValue:checkpoint.address)
                _syncedSceneSha = State(initialValue:checkpoint.sceneSha)
                _syncedLocalSceneSha = State(initialValue:checkpoint.localSceneSha)
                _canvasNoteSha = State(initialValue:checkpoint.noteSha)
                _pendingSceneSha = State(initialValue:checkpoint.pendingSceneSha)
                _canvasVaultBlocked = State(initialValue:checkpoint.requiresExplicitReconciliation)
                _canvasSaveConflict = State(initialValue:checkpoint.saveConflict)
            }
        }
    }

    private var relay: CanvasRelay { CanvasRelay(address:relayAddress,token:relayToken) }

    // Keep these type boundaries stable. Building all the sheets and modifiers as one
    // concrete SwiftUI type overflowed the main thread stack on iPad in Release.
    private var workspaceLayout: AnyView {
        AnyView(VStack(spacing: 0) {
            AnyView(toolbar).zIndex(1)
            if canvasVaultBlocked {
                Text(VaultBlockRecoveryError.publicationConflict.localizedDescription)
                    .font(.footnote).foregroundStyle(.orange)
                    .accessibilityIdentifier("canvasVaultPublicationConflict")
            }
            if store.isDocumentSource {
                Text("여러 페이지 문서 · \(store.document.pages.firstIndex(where:{ $0.id == store.scene.id }).map { $0 + 1 } ?? 0)/\(store.document.pages.count) · " + store.documentSyncStatus)
                    .font(.footnote).foregroundStyle(store.documentSyncHeld ? .orange : .secondary)
                    .accessibilityIdentifier("canvasDocumentStatus")
            }
            Text(store.fileWorkspaceStatus)
                .font(.footnote).frame(maxWidth:.infinity,alignment:.leading)
                .padding(.horizontal,10).padding(.vertical,6)
                .accessibilityIdentifier("canvasFilesStatus")
            CanvasHierarchyPresentationPicker(store:store)
            if !store.hierarchyOutlineVisible {
            Picker("그림판 보기",selection:$diagramMode) {
                Text("원본 그림").tag(DiagramMode.original)
                Text("다이어그램").tag(DiagramMode.diagram)
                Text("나란히 보기").tag(DiagramMode.split)
            }
            .pickerStyle(.segmented).padding(.horizontal,10).padding(.vertical,6)
            .accessibilityIdentifier("canvasDiagramMode")
            }
            GeometryReader { geometry in
                ZStack(alignment:.topLeading) {
                    if store.hierarchyOutlineVisible {
                        CanvasHierarchyOutlineView(store:store)
                    } else {
                    HStack(spacing:diagramMode == .split ? 1 : 0) {
                        canvas
                            .frame(width:diagramMode == .diagram ? 0 :
                                diagramMode == .split ? max(0,(geometry.size.width - 1) / 2) : geometry.size.width)
                            .clipped()
                            .opacity(diagramMode == .diagram ? 0 : 1)
                            .allowsHitTesting(diagramMode != .diagram)
                            .accessibilityHidden(diagramMode == .diagram)
                        if diagramMode != .original { diagram }
                    }
                    }
                    if geometry.size.width >= 100 && geometry.size.height >= 100 {
                        voicePIP(in:geometry.size)
                    }
                }
                .coordinateSpace(name:"voicePIPContainer")
                .clipped()
                .onChange(of:geometry.size) { _,_ in pipDragOrigin = nil }
                .onChange(of:handwritingSearchSurface(in:geometry.size),initial:true) { _,size in
                    store.setHandwritingSearchSurface(size)
                }
                .onDisappear { store.setHandwritingSearchSurface(nil) }
            }
            Text(store.sceneRecoveryNotice.isEmpty ? store.status : store.sceneRecoveryNotice)
                .font(.footnote).frame(maxWidth:.infinity,alignment:.leading)
                .padding(10).background(Color(uiColor:.secondarySystemBackground))
            if let receipt = store.packet, receipt.state == .rejected {
                Text("최근 전송 거부 · \(receipt.reason ?? "현재 대화에 전달되지 않았습니다.")")
                    .font(.footnote).foregroundStyle(.red)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.horizontal,10).padding(.bottom,10)
                    .accessibilityIdentifier("canvasSendRejected")
            }
        }
        .background(Color.black)
        .preferredColorScheme(.dark))
    }

    private var workspaceLifecycle: AnyView {
        AnyView(workspaceLayout
        .sheet(item:canvasEditorBinding,onDismiss:{ synchronizeCanvasEditorSheet() }) { canvasEditorContent($0) }
        .onChange(of:documentUIBusy,initial:true) { _,busy in
            store.documentPresentationBusy = busy
            if !busy && store.isDocumentSource && !store.documentEditingBlocked { store.saveNow() }
        }
        .onChange(of:requestedCanvasEditors,initial:true) { _,_ in synchronizeCanvasEditorSheet() }
        .onChange(of:canPresentCanvasConflict) { _,allowed in if !allowed { advanceCanvasConflictEpoch() } }
        .onChange(of:canPresentRenderedExport) { _,allowed in if !allowed { cancelRenderedExportPreparation() } }
        .onChange(of:store.hierarchyFocusOwner) { _,owner in
            if let expected = renderedExport.owner, owner != expected { cancelRenderedExportPreparation() }
        }
        .onDisappear { cancelRenderedExportPreparation(); cancelCanvasConflictRead(); dismissCanvasEditorSheet(); inkSpacingTask?.cancel(); inkSpacing.invalidatePending(); store.cancelInkMath(); store.cancelInkShape(); inkTextEditing.invalidatePending(); dictation.cancel(); store.cancelLink(); store.clearLinkSelection(); store.saveNow() })
    }

    private var workspaceStateChanges: AnyView {
        AnyView(workspaceLifecycle
        .onChange(of:scenePhase) { _,phase in
            if phase != .active {
                cancelRenderedExportPreparation()
                cancelCanvasConflictRead()
                inkSpacingTask?.cancel()
                inkSpacing.invalidatePending()
                store.cancelLink()
                store.clearLinkSelection()
                store.saveNow()
                dictation.cancel()
            }
            else { store.refreshFileWorkspace(); Task { await checkConnection() } }
        }
        .onChange(of:store.scene) { _,_ in inkTextEditing.invalidatePending() }
        .onChange(of:store.inkSelection) { _,_ in inkTextEditing.invalidatePending() }
        .onChange(of:relayAddress) { _,_ in advanceCanvasConflictEpoch(); noteConflictGeneration &+= 1; store.setNoteConnection(address:relayAddress,token:relayToken); store.setDocumentConnection(address:relayAddress,token:relayToken) }
        .onChange(of:diagramMode) { _,_ in store.clearLinkSelection() }
        .onChange(of:relayToken) { _,_ in advanceCanvasConflictEpoch(); noteConflictGeneration &+= 1; store.setNoteConnection(address:relayAddress,token:relayToken); store.setDocumentConnection(address:relayAddress,token:relayToken) })
    }

    private var workspaceSync: AnyView {
        AnyView(workspaceStateChanges
        .task {
            store.filePreview = { await SceneRenderer.png(scene:$0) }
            store.refreshFileWorkspace()
            store.setNoteConnection(address:relayAddress,token:relayToken)
            store.setDocumentConnection(address:relayAddress,token:relayToken)
            await checkConnection()
        }
        .task(id:"\(store.scene.id.uuidString):\(relayAddress):\(relayToken):\(canvasVaultEnabled)") {
            guard !relayToken.isEmpty else { return }
            do { try await Task.sleep(for:.milliseconds(700)) } catch { return }
            while !Task.isCancelled {
                if canvasVaultEnabled && (store.isDocumentSource || !store.scene.strokes.isEmpty || !store.scene.nodes.isEmpty ||
                    !store.scene.links.isEmpty || store.scene.penSettings != nil) {
                    await refreshCanvasFromVault()
                    await synchronizeCanvasToVault()
                }
                let connection = relay
                await store.refreshVaultNotes(load:connection.vaultNote)
                do { try await Task.sleep(for:.seconds(2)) } catch { return }
            }
        }
        .task(id:ProjectionConnection(address:relayAddress,token:relayToken,active:scenePhase == .active)) {
            guard !Task.isCancelled else { return }
            let generation = projectionGeneration.begin(address:relayAddress,token:relayToken)
            readProjection = generation.retainsContent ? readProjection?.disconnected() : nil
            store.displayedVoice = nil
            defer {
                if projectionGeneration.owns(generation) {
                    readProjection = readProjection?.disconnected()
                    store.displayedVoice = nil
                }
            }
            guard scenePhase == .active, !relayToken.isEmpty else {
                projectionMessage = "Mac 연결 필요 · 마지막 내용은 읽기 전용입니다."
                return
            }
            let connection = relay
            do {
                for await update in try connection.controlRoomEvents(retaining:readProjection) {
                    guard !Task.isCancelled, projectionGeneration.owns(generation) else { return }
                    switch update {
                    case .snapshot(let projection): readProjection = projection
                    case .unavailable: readProjection = nil
                    case .disconnected(let last, _): readProjection = last
                    }
                    projectionMessage = update.message
                    store.displayedVoice = readProjection?.observedSession()
                }
            } catch {
                guard projectionGeneration.owns(generation), !Task.isCancelled else { return }
                projectionMessage = "관제 이벤트 연결을 시작할 수 없습니다. 주소와 연결 상태를 확인하세요."
            }
        })
    }

    private var workspaceDocuments: AnyView {
        AnyView(workspaceSync
        .alert("손글씨 찾기", isPresented:$handwritingSearchOpen) {
            TextField("찾을 글자", text:$handwritingQuery)
            Button("찾기") {
                let query = handwritingQuery
                guard let owner = handwritingSearchOwner else { return }
                Task { await store.searchHandwriting(query,owner:owner) }
            }.disabled(handwritingQuery.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            Button("취소", role:.cancel) { store.cancelHandwritingSearch() }
        } message: {
            Text("현재 페이지의 손글씨를 찾아 선택하고 첫 결과 위치로 이동합니다.")
        }
        .fileImporter(isPresented:$workspacePickerOpen,allowedContentTypes:[.folder]) { result in
            workspacePickerOpen = false
            guard sourcePickerOwner.map(store.document.accepts) == true else { store.status = "문서가 바뀌어 폴더 선택을 적용하지 않았습니다."; return }
            store.documentPresentationBusy = false
            switch result {
            case .success(let folder):
                if workspaceOpening {
                    do {
                        workspaceDocumentIDs = try documentFilesMode ? store.documentWorkspaceDocuments(in:folder) : store.workspaceDocuments(in:folder)
                        workspaceFolder = folder
                        workspaceDocumentsOpen = true
                    } catch { store.status = "원본 폴더 열기 실패: \(error.localizedDescription)" }
                } else { Task { if documentFilesMode { await store.connectDocumentWorkspace(folder) } else { await store.connectFileWorkspace(folder) } } }
            case .failure(let error):
                store.status = (error as? CocoaError)?.code == .userCancelled ?
                    "폴더 선택을 취소했습니다. 기존 연결과 그림은 유지됩니다." :
                    "폴더 선택 실패: \(error.localizedDescription)"
            }
        }
        .sheet(isPresented:$workspaceDocumentsOpen) {
            NavigationStack {
                List {
                    Text(documentFilesMode ? "전체 페이지를 검증한 원본 문서만 엽니다. 한 장 그림 목록과 별도 진입입니다." : "열기 전 현재 그림은 미저장 복구본으로 보존합니다. 원본의 current.json이 가리키는 세대를 엽니다.")
                    if workspaceDocumentIDs.isEmpty { Text("이 폴더에 CCR Sill 원본이 없습니다. 현재 그림 안전 내보내기로 먼저 저장하세요.") }
                    ForEach(workspaceDocumentIDs,id:\.self) { id in
                        Button(id.uuidString.lowercased() + ".sill") {
                            guard let folder = workspaceFolder else { return }
                            workspaceDocumentsOpen = false
                            store.documentPresentationBusy = false
                            Task { if documentFilesMode { await store.connectDocumentWorkspace(folder,opening:id) } else { await store.connectFileWorkspace(folder,opening:id) } }
                        }
                    }
                }
                .navigationTitle(documentFilesMode ? "전체 문서 원본 열기" : "한 장 Files 원본 열기")
                .toolbar { ToolbarItem(placement:.cancellationAction) {
                    Button("취소") { workspaceDocumentsOpen = false }
                } }
            }
        })
    }

    private var workspaceSheets: AnyView {
        AnyView(workspaceDocuments
        .sheet(isPresented:$connectionOpen) { connectionSheet }
        .sheet(isPresented:$inspectorOpen,onDismiss: {
            if let pending = pendingCommentEdit {
                pendingCommentEdit = nil
                if store.commentSession?.id == pending { commentEditorOpen = true }
                return
            }
            guard let pending = pendingNodeEdit else { return }
            pendingNodeEdit = nil
            guard store.scene.id == pending.sceneID,
                  let current = store.scene.nodes.first(where:{ $0.id == pending.node.id }),
                  current == pending.node, current.text.utf8.elementsEqual(pending.node.text.utf8) else {
                store.status = "요소가 바뀌었습니다. 최신 요소를 다시 선택해 주세요."
                return
            }
            store.proposedNode = pending.node.id
            store.proposalText = pending.node.text
        }) {
            NavigationStack {
                ScrollView { inspector }
                    .navigationTitle("구조 데이터")
                    .toolbar { ToolbarItem(placement:.confirmationAction) {
                        Button("닫기") { inspectorOpen = false }
                    }}
            }
        }
        .sheet(isPresented:$commentEditorOpen) { commentSheet }
        .sheet(isPresented:$dictationOpen,onDismiss:{ dictation.cancel() }) {
            dictationSheet
        }
        .sheet(isPresented:$vaultOpen,onDismiss:{ noteConflictGeneration &+= 1; noteConflict = nil }) { vaultSheet.presentationSizing(.page) }
        .sheet(item:$expandedCard) { reference in
            ControlRoomCardDetail(reference:reference,projection:readProjection,message:projectionMessage)
        }
        .sheet(item:Binding(get: { store.proposedNode.map(IdentifiedUUID.init) },
                            set: { store.proposedNode = $0?.id })) { _ in proposalSheet })
    }

    var body: some View {
        let renderedExportID = renderedExport.id
        workspaceSheets
        .fileExporter(isPresented:$exportOpen,
                      document:store.isDocumentSource ? SceneFile(document:store.document) : SceneFile(scene:store.scene),contentType:.json,
                      defaultFilename:"canvas-\(store.isDocumentSource ? store.document.id : store.scene.id)") { result in
            if case .failure(let error) = result { store.status = error.localizedDescription }
        }
        .fileExporter(isPresented:Binding(get:{ renderedExport.document != nil && canPresentRenderedExport },set:{ if !$0 && renderedExport.id == renderedExportID { cancelRenderedExportPreparation() } }),
                      document:renderedExport.document,contentType:renderedExport.document?.format.contentType ?? .pdf,
                      defaultFilename:renderedExport.document?.filename) { result in
            guard renderedExport.id == renderedExportID || !renderedExport.isBusy else { return }
            cancelRenderedExportPreparation()
            switch result {
            case .success: store.status = "공유용 파일을 저장했습니다. 편집 원본과 Obsidian 동기화 상태는 그대로입니다."
            case .failure(let error): store.status = error.localizedDescription
            }
        }
        .fileImporter(isPresented:$importOpen,allowedContentTypes:[.json]) { result in
            do {
                let url = try result.get()
                guard url.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
                defer { url.stopAccessingSecurityScopedResource() }
                guard sourcePickerOwner.map(store.document.accepts) == true else { throw CanvasDocument.Failure.stale }
                importOpen = false; store.documentPresentationBusy = false
                try store.importSourceBytes(CanvasLocalFile.read(url))
            } catch { store.status = "가져오기 실패: \(error.localizedDescription)" }
        }
        .task(id:store.packet?.packetId) {
            guard let packet = store.packet else { return }
            for _ in 0..<90 {
                if Task.isCancelled { return }
                do {
                    if let change = try await relay.revision(for:packet.packetId) {
                        store.applyAgentRevision(change)
                        return
                    }
                } catch let error as CanvasPenSettingsError {
                    store.status = "\(error.rawValue) · \(error.localizedDescription)"
                    return
                } catch { }
                try? await Task.sleep(for:.seconds(2))
            }
        }
    }

    private var toolbar: some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:8) {
                modeButtons(compact:false)
                quickTools(compact:false)
                inkHistoryButtons
                toolsMenu()
                inboxLabel
                sendButton()
            }.fixedSize(horizontal:true,vertical:false)
            compactToolbar(showModeAndHistory:true).fixedSize(horizontal:true,vertical:false)
            compactToolbar(showModeAndHistory:false).fixedSize(horizontal:true,vertical:false)
            compactToolbar(showModeAndHistory:false, grouped:true)
        }
        .padding(.horizontal,8)
        .padding(.vertical,10)
        .background(Color(uiColor:.secondarySystemBackground))
    }

    private func compactToolbar(showModeAndHistory: Bool, grouped: Bool = false) -> some View {
        HStack(spacing:4) {
            if showModeAndHistory {
                modeButtons(compact:true)
            } else {
                Menu {
                    modePicker
                } label: {
                    toolbarLabel("그리기 도구", icon:modeIcon(store.mode), compact:true)
                }
                .accessibilityValue(store.mode.rawValue)
            }
            quickTools(compact:true, grouped:grouped)
            if showModeAndHistory { inkHistoryButtons.labelStyle(.iconOnly) }
            toolsMenu(compact:true, includeHistory:!showModeAndHistory)
            if grouped {
                inboxLabel.labelStyle(.titleOnly).fixedSize(horizontal:false,vertical:true)
            } else {
                inboxLabel
            }
            sendButton(compact:true)
        }
    }

    private func modeButtons(compact: Bool) -> some View {
        ForEach(CanvasMode.allCases,id:\.self) { mode in
            Button { store.mode = mode } label: {
                toolbarLabel(mode.rawValue, icon:modeIcon(mode), compact:compact)
            }
            .buttonStyle(.borderedProminent)
            .tint(store.mode == mode ? .blue : .gray)
            .accessibilityAddTraits(store.mode == mode ? .isSelected : [])
        }
    }

    private func modeIcon(_ mode: CanvasMode) -> String {
        switch mode {
        case .pen: return "pencil.tip"
        case .eraser: return "eraser"
        case .lasso: return "lasso"
        case .select: return "arrow.up.and.down.and.arrow.left.and.right"
        }
    }

    private var modePicker: some View {
        Picker("그리기 도구",selection:$store.mode) {
            ForEach(CanvasMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
        }
    }

    private var inkHistoryButtons: some View {
        CanvasInkHistoryButtons(history:store.inkHistory).disabled(store.documentEditingBlocked)
    }

    @ViewBuilder
    private func quickTools(compact: Bool, grouped: Bool = false) -> some View {
        switch store.mode {
        case .pen:
            if grouped { penSettingsMenu(compact:true) }
            else { quickPenControls }
        case .lasso:
            if grouped {
                Menu {
                    inkSelectionTools()
                } label: {
                    toolbarLabel("선택한 획", icon:"wand.and.stars", compact:true)
                }
            } else {
                inkSelectionTools(compact:compact)
            }
        case .select:
            if grouped {
                Menu {
                    cardTools()
                } label: {
                    toolbarLabel("카드 도구", icon:"point.3.connected.trianglepath.dotted", compact:true)
                }
            } else {
                cardTools(compact:compact)
            }
        case .eraser:
            Menu {
                eraserStylePicker.pickerStyle(.inline)
                eraserSizePicker
            } label: {
                toolbarLabel(store.eraserStyle.rawValue,
                             icon:store.eraserStyle == .partial ? "circle.dotted" : "scribble",
                             compact:compact)
            }
            .accessibilityLabel("지우개 설정")
            .accessibilityValue(store.eraserStyle == .partial
                ? store.eraserStyle.rawValue + ", " + store.eraserSize.label
                : store.eraserStyle.rawValue)
        }
    }

    private var eraserStylePicker: some View {
        Picker("지우기 방식", selection: $store.eraserStyle) {
            ForEach(CanvasEraserStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    private var eraserSizePicker: some View {
        Picker("부분 지우개 크기 · CCR 포인트", selection: $store.eraserSize) {
            ForEach(CanvasEraserSize.allCases, id: \.self) { size in
                Text(size.label).frame(minWidth:44,minHeight:44).tag(size)
            }
        }
        .disabled(store.eraserStyle != .partial)
        .accessibilityValue(store.eraserStyle == .partial ? store.eraserSize.label : "획 전체 지우기에서는 적용되지 않음")
        .accessibilityHint("CCR에서 정한 캔버스 포인트 단위이며 확대 비율에 따라 표시 크기가 달라집니다.")
        .accessibilityIdentifier("canvasPartialEraserSize")
    }

    private var inkSelectionToolsDisabled: Bool {
        store.mode != .lasso || store.inkSelection.isEmpty || store.inkBusy || store.documentEditingBlocked
    }

    private func inkSelectionTools(compact: Bool = false) -> some View {
        Group {
            Button { Task { await store.proposeHandwriting(selectedOnly:true) } } label: {
                toolbarLabel("선택한 글자 인식", icon:"text.viewfinder", compact:compact)
            }
            Button { store.proposeInkShape() } label: {
                toolbarLabel("선택한 획 도형 보정", icon:"wand.and.stars", compact:compact)
            }.accessibilityIdentifier("canvasProposeInkShape")
            Button { Task { await store.proposeInkMath() } } label: {
                toolbarLabel("선택한 수식 계산", icon:"function", compact:compact)
            }.accessibilityIdentifier("canvasProposeInkMath")
        }.disabled(inkSelectionToolsDisabled)
    }

    private func cardTools(compact: Bool = false) -> some View {
        Group {
            Button { store.addNode(.note) } label: {
                toolbarLabel("메모 추가", icon:"square.and.pencil", compact:compact)
            }
            Button { store.beginLink() } label: {
                toolbarLabel("화살표 연결", icon:"arrow.right", compact:compact)
            }.disabled(store.selectedNode == nil)
            Button { store.beginChildLink() } label: {
                toolbarLabel("하위 요소 연결", icon:"point.3.connected.trianglepath.dotted", compact:compact)
            }.disabled(store.selectedNode == nil)
        }.disabled(store.documentEditingBlocked)
    }

    private func toolbarLabel(_ title: String, icon: String, compact: Bool) -> some View {
        Group {
            if compact { Label(title, systemImage:icon).labelStyle(.iconOnly) }
            else { Label(title, systemImage:icon) }
        }
        .frame(minWidth:44,minHeight:44)
        .contentShape(Rectangle())
    }

    private func toolsMenu(compact: Bool = false, includeHistory: Bool = false) -> some View {
        Menu {
            if canvasVaultBlocked {
                Button("Obsidian 충돌 자료 비교·명시 조정") { Task { await readCanvasConflictNote() } }
                    .disabled(canvasSyncBusy || store.inkBusy || store.vaultInputBusy)
                Divider()
            }
            Menu("저장 위치 · Files 원본") {
                Button("현재 그림 안전 내보내기·폴더 연결",systemImage:"folder.badge.plus") {
                    workspaceOpening = false; documentFilesMode = false
                    sourcePickerOwner = try? store.document.pageSnapshot(); workspacePickerOpen = true
                }
                Button("폴더에서 원본 열기",systemImage:"folder") {
                    workspaceOpening = true; documentFilesMode = false
                    sourcePickerOwner = try? store.document.pageSnapshot(); workspacePickerOpen = true
                }
                Button("외부 변경 확인") { store.refreshFileWorkspace() }
                Button("원본 저장 다시 시도") { store.retryFileWorkspaceSave() }
                Text("앱 내부 보관은 캐시·미저장 복구본입니다. 기존 문서는 덮어쓰지 않습니다.")
            }.disabled(store.isDocumentSource)
            Menu("여러 페이지 문서") {
                if store.isDocumentSource {
                    Button("페이지 목록·복제") { pageManagerOpen = true }.disabled(!store.canTransitionDocument)
                    Button("전체 문서 Files 폴더 연결") { openDocumentFolder(opening:false) }.disabled(!store.canTransitionDocument)
                    Button("전체 문서 원본 저장") { Task { await store.saveDocumentWorkspace() } }.disabled(store.documentEditingBlocked)
                    Button("전체 문서 외부 변경 확인") { store.refreshDocumentWorkspace() }.disabled(store.documentBusy || store.documentSyncHeld)
                    Button("기존 한 장 그림으로 돌아가기") { do { try store.returnToLegacySource() } catch { store.status = error.localizedDescription } }.disabled(!store.canTransitionDocument || !store.documentFileReady)
                    if store.documentSyncHeld {
                        Button("미확인 문서 저장 · 전체 원본 재확인") { Task { await store.confirmDocumentAcknowledgement(relay) } }
                            .disabled(documentUIBusy || store.documentBusy || store.inkBusy)
                        Button("문서 충돌 비교·명시 조정") {
                            Task { await store.readDocumentConflict(relay); if store.documentConflict != nil { documentConflictOpen = true } }
                        }.disabled(documentUIBusy || store.documentBusy || store.inkBusy)
                    }
                } else {
                    Button("현재 그림을 여러 페이지 문서로 시작") { do { try store.createDocument() } catch { store.status = error.localizedDescription } }.disabled(!store.canTransitionDocument)
                }
                Button("폴더에서 전체 문서 열기") { openDocumentFolder(opening:true) }.disabled(!store.canTransitionDocument)
                Text("문서 전체를 별도 형식으로 저장합니다. 기존 장면 API로 줄여 보내지 않습니다.")
            }.disabled(!store.documentOperationsEnabled)
            Divider()
            Button("Obsidian 노트",systemImage:"doc.text") {
                vaultOpen = true
                Task { await loadVaultEntries() }
            }.disabled(store.documentEditingBlocked)
            Divider()
            modePicker
            if includeHistory { inkHistoryButtons }
            penSettingsMenu()
            Menu("용지 · " + ((try? CanvasPagePaper.pattern(in:store.scene))?.label ?? "설정 확인")) {
                ForEach(CanvasPagePaper.Pattern.allCases,id:\.rawValue) { pattern in
                    Button(pattern.label) { store.applyPagePaper(pattern) }
                }
            }.disabled(!store.canTransitionDocument || (try? CanvasPagePaper.pattern(in:store.scene)) == nil)
                .accessibilityIdentifier("canvasPagePaper")
            Toggle("자", isOn: $store.rulerEnabled)
                .accessibilityHint("그리기 화면에서만 표시합니다. 자를 끄면 손가락으로 캔버스를 이동하고 확대할 수 있습니다.")
                .accessibilityIdentifier("canvasRuler")
            eraserStylePicker
            eraserSizePicker
            Button("손글씨 찾기",systemImage:"magnifyingglass") {
                store.cancelHandwritingSearch()
                handwritingSearchOwner = store.captureHandwritingSearchOwner()
                handwritingSearchOpen = handwritingSearchOwner != nil
            }.disabled(store.hierarchyFocusRootID != nil || store.hierarchyOutlineVisible)
            Button("글자 인식") { Task { await store.proposeHandwriting() } }
            inkSelectionTools()
            Button("원본 획 간격 편집") { inkSpacing.cancel(); inkSpacingOpen = true }
                .disabled(!store.canProposeInkSpacing)
                .accessibilityIdentifier("canvasInkSpacingOpen")
            Button("선택한 원본 획의 한 글자 삭제") { inkTextDeleteOpen = true }
                .disabled(store.inkTextDeletionTarget == nil)
                .accessibilityIdentifier("canvasInkTextDeleteOpen")
            Button("글자 삭제 되돌리기") { store.undoInkTextDeletion(inkTextEditing) }
                .disabled(!inkTextEditing.canUndo)
                .accessibilityIdentifier("canvasInkTextDeleteUndo")
            Button("글자 삭제 다시 실행") { store.undoInkTextDeletion(inkTextEditing, redo: true) }
                .disabled(!inkTextEditing.canRedo)
                .accessibilityIdentifier("canvasInkTextDeleteRedo")
            Button("음성 설명",systemImage:"mic") { dictationOpen = true }
            Button("상자") { store.addNode(.box) }
            cardTools()
            foldButton
            CanvasHierarchyFocusMenu(store:store)
            CanvasCardMergeMenu(store:store)
            CanvasGroupMenu(store:store)
            CanvasCardTagsMenu(store:store)
            if store.linkStart != nil { Button("연결 취소") { store.cancelLink() } }
            Button("구조 데이터",systemImage:"sidebar.right") { inspectorOpen = true }
            Button("구조 수정 되돌리기",systemImage:"arrow.uturn.backward") { store.undoGraphEdit() }
                .disabled(!store.canUndoGraph)
            Button("구조 수정 다시 실행",systemImage:"arrow.uturn.forward") { store.redoGraphEdit() }
                .disabled(!store.canRedoGraph)
            Button("연결",systemImage:"network") { connectionOpen = true }
            Button("가져오기") { sourcePickerOwner = try? store.document.pageSnapshot(); importOpen = true }.disabled(store.documentEditingBlocked)
            Menu("내보내기") {
                Button("편집 원본 JSON · 보존용 사본") { exportOpen = true }.disabled(store.documentBusy)
                Button("현재 페이지 PNG 이미지") { prepareRenderedExport(.png) }.disabled(!canPresentRenderedExport)
                Button("현재 페이지 PDF · 한 장 이미지로 저장") { prepareRenderedExport(.pdf) }.disabled(!canPresentRenderedExport)
                Button("현재 개요 PDF") { prepareOutlineExport() }.disabled(!canPresentRenderedExport || renderedExport.isBusy)
            }.disabled(renderedExport.isBusy)
        } label: {
            toolbarLabel("도구", icon:"slider.horizontal.3", compact:compact)
        }
    }

    private var documentUIBusy: Bool { handwritingSearchOpen || otherDocumentUIBusy }
    private var otherDocumentUIBusy: Bool {
        inspectorOpen || commentEditorOpen || pendingNodeEdit != nil || pendingCommentEdit != nil ||
        dictationOpen || dictation.isListening || dictation.isStarting || dictation.isFinalizing || vaultOpen || pdfLoading || expandedCard != nil ||
        connectionOpen || workspacePickerOpen || workspaceDocumentsOpen || importOpen || exportOpen ||
        renderedExport.isBusy || proposalInputBusy ||
        inkSpacingOpen || inkTextDeleteOpen || canvasConflictOpen || canvasEditorSheet != nil ||
        pageManagerOpen || documentConflictOpen || documentConflictConfirm
    }
    private func openDocumentFolder(opening: Bool) {
        guard store.canTransitionDocument else { return }
        documentFilesMode = true; workspaceOpening = opening
        sourcePickerOwner = try? store.document.pageSnapshot(); workspacePickerOpen = true
    }
    private var documentPagesSheet: some View {
        NavigationStack {
            List {
                Text("같은 문서의 순서 있는 페이지입니다. 복제는 글·연결·댓글 ID를 다시 만들고 원본 필기와 출처 참조를 보존합니다.")
                ForEach(Array(store.document.pages.enumerated()),id:\.element.id) { index,page in
                    HStack {
                        Button {
                            dismissCanvasEditorSheet(); store.documentPresentationBusy = false
                            Task { await store.selectDocumentPage(page.id) }
                        } label: {
                            Label("페이지 \(index + 1)",systemImage:page.id == store.scene.id ? "checkmark.circle.fill" : "doc")
                        }
                        .buttonStyle(.borderless)
                        Spacer()
                        Button("앞으로",systemImage:"arrow.up") {
                            dismissCanvasEditorSheet(); store.documentPresentationBusy = false
                            Task { await store.moveDocumentPage(page.id,by:-1) }
                        }.buttonStyle(.borderless).disabled(index == 0)
                            .accessibilityLabel("페이지 \(index + 1)을 앞으로 이동")
                        Button("뒤로",systemImage:"arrow.down") {
                            dismissCanvasEditorSheet(); store.documentPresentationBusy = false
                            Task { await store.moveDocumentPage(page.id,by:1) }
                        }.buttonStyle(.borderless).disabled(index + 1 == store.document.pages.count)
                            .accessibilityLabel("페이지 \(index + 1)을 뒤로 이동")
                    }
                }
                Button("빈 페이지 추가",systemImage:"doc.badge.plus") {
                    dismissCanvasEditorSheet(); store.documentPresentationBusy = false
                    Task { await store.addBlankDocumentPage() }
                }.disabled(store.document.pages.count >= CanvasDocument.pageLimit)
                    .accessibilityIdentifier("canvasAddBlankPage")
                Button("현재 페이지 복제",systemImage:"doc.on.doc") {
                    dismissCanvasEditorSheet(); store.documentPresentationBusy = false
                    Task { await store.duplicateDocumentPage() }
                }
            }.navigationTitle("문서 페이지")
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("닫기") { dismissCanvasEditorSheet() } } }
        }
    }
    private var documentConflictSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    Text(store.documentSyncStatus)
                    Text("로컬 전체 원본은 Files의 이전 세대에 보존됩니다. 서버 자료도 삭제하지 않습니다. 읽기만으로 미확인 상태가 해제되지 않습니다.")
                    ForEach(CanvasDocumentRelay.MaterialName.allCases,id:\.rawValue) { name in
                        if let material = store.documentConflict?.materials[name] {
                            Text(documentMaterialTitle(name)).font(.headline)
                            Text("원문 SHA: " + material.sha256).font(.caption).textSelection(.enabled)
                            if let candidate = store.documentCandidates[name] {
                                Text("\(candidate.document.pages.count)페이지 · 전체 문서 revision \(candidate.document.revision)")
                                ForEach(Array(candidate.document.pages.enumerated()),id:\.element.id) { index,page in
                                    Text("페이지 \(index + 1) · \(page.nodes.count)요소 · \(page.strokes.count)획")
                                    ForEach(page.nodes) { node in Text(node.text).textSelection(.enabled) }
                                }
                            } else { Text(material.refusal ?? "이 자료의 전체 문서 자산을 확인하지 못해 선택할 수 없습니다.") }
                            if let bytes = Data(base64Encoded:material.markdownBase64), let text = String(data:bytes,encoding:.utf8) {
                                Text(text).font(.caption.monospaced()).textSelection(.enabled)
                            }
                        }
                    }
                    ForEach(CanvasRelay.ConflictDecision.allCases) { decision in
                        Button(decision == .keepCurrent ? "서버 현재 전체 문서 유지" : "보존된 외부 전체 문서 사용") {
                            documentDecision = decision; documentConflictConfirm = true
                        }.disabled(store.documentBusy || store.documentConflict.flatMap { store.documentCandidates[$0.chosen(decision)] } == nil)
                    }
                }.padding()
            }.navigationTitle("문서 충돌 비교")
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("닫기") { dismissCanvasEditorSheet() }.disabled(store.documentBusy) } }
            .confirmationDialog("비교한 전체 문서로 조정할까요?",isPresented:$documentConflictConfirm,titleVisibility:.visible) {
                if let decision = documentDecision {
                    Button("선택한 전체 문서로 조정") {
                        Task { await store.resolveDocumentConflict(decision,relay:relay)
                            if !store.documentSyncHeld { dismissCanvasEditorSheet() }
                        }
                    }
                }
                Button("취소",role:.cancel) { documentDecision = nil }
            } message: { Text("현재와 보존 자료 SHA가 바뀌면 적용하지 않습니다. 기존 원본·외부·제안 세대는 유지합니다.") }
        }.interactiveDismissDisabled(store.documentBusy)
    }
    private func documentMaterialTitle(_ name: CanvasDocumentRelay.MaterialName) -> String {
        switch name { case .active: return "서버 현재 원문"; case .base: return "기준 원문"; case .displaced: return "보존된 외부 원문"; case .proposal: return "우리 제안 원문" }
    }

    private enum RenderedExportState {
        case idle, rendering(UUID,CanvasStore.HierarchyFocusOwner), ready(UUID,RenderedSceneFile,CanvasStore.HierarchyFocusOwner)
        var document: RenderedSceneFile? { if case .ready(_,let file,_) = self { return file }; return nil }
        var id: UUID? {
            switch self { case .idle: return nil; case .rendering(let id,_), .ready(let id,_,_): return id }
        }
        var owner: CanvasStore.HierarchyFocusOwner? {
            switch self { case .idle: return nil; case .rendering(_,let owner), .ready(_,_,let owner): return owner }
        }
        var isBusy: Bool { if case .idle = self { return false }; return true }
    }

    private var canPresentRenderedExport: Bool {
        !store.documentEditingBlocked &&         !store.hasPendingInkProposal && store.proposedNode == nil && !inkSpacingOpen && !inkTextDeleteOpen &&
        !proposalInputBusy && !store.cardTagInputBusy && !inspectorOpen && !commentEditorOpen && !vaultOpen && !dictationOpen &&
        !connectionOpen && !workspaceDocumentsOpen && !workspacePickerOpen && !importOpen && !exportOpen &&
        !handwritingSearchOpen && expandedCard == nil && canvasEditorSheet == nil
    }

    private func prepareRenderedExport(_ format: RenderedSceneFile.Format) {
        guard !renderedExport.isBusy, canPresentRenderedExport else { return }
        let scene = store.scene, token = UUID(), scale = UIScreen.main.scale, owner = store.hierarchyFocusOwner
        guard scene.width.isFinite, scene.height.isFinite, scene.width > 0, scene.height > 0,
              scene.width <= 16384, scene.height <= 16384,
              scene.width * scene.height * scale * scale <= 32 * 1024 * 1024 else {
            store.status = "현재 그림은 이미지 내보내기 크기 한도를 넘습니다. 편집 원본 JSON은 그대로 내보낼 수 있습니다."
            return
        }
        guard let originalSHA = try? CanvasFileWorkspace.sceneSHA(scene) else {
            store.status = "편집 원본을 확인하지 못했습니다. 내보내기와 원본 변경은 하지 않았습니다."
            return
        }
        renderedExport = .rendering(token,owner)
        renderedExportTask = Task { @MainActor in
            do {
                guard let png = await SceneRenderer.png(scene:scene) else { throw CocoaError(.fileReadCorruptFile) }
                guard case .rendering(let current,_) = renderedExport, current == token else { return }
                guard canPresentRenderedExport else {
                    renderedExport = .idle
                    store.status = "다른 편집창이 열려 이미지 내보내기를 취소했습니다. 현재 입력과 원본은 유지합니다."
                    return
                }
                guard owner == store.hierarchyFocusOwner, try CanvasFileWorkspace.sceneSHA(store.scene) == originalSHA else {
                    renderedExport = .idle
                    store.status = "그림이 바뀌어 이전 이미지 내보내기를 취소했습니다. 현재 그림과 원본은 그대로 유지합니다."
                    return
                }
                let file = try RenderedSceneFile(png:png,size:CGSize(width:scene.width,height:scene.height),format:format,
                    filename:"canvas-\(scene.id.uuidString.lowercased())-r\(scene.revision)")
                renderedExport = .ready(token,file,owner)
            } catch {
                guard case .rendering(let current,_) = renderedExport, current == token else { return }
                renderedExport = .idle
                store.status = error.localizedDescription
            }
        }
    }

    private func prepareOutlineExport() {
        guard !renderedExport.isBusy, canPresentRenderedExport else { return }
        do {
            let snapshot = try store.hierarchyOutlineSnapshot(), token = UUID()
            let rows = snapshot.entries.map { CanvasOutlinePDF.Row(id:$0.id,depth:$0.depth,text:$0.text,reference:$0.reference,isGroup:$0.isGroup) }
            renderedExport = .rendering(token,snapshot.owner)
            renderedExportTask = Task { @MainActor in
                do {
                    let file = try await RenderedSceneFile(outlineRows:rows,
                        filename:"canvas-outline-\(snapshot.owner.pageID.uuidString.lowercased())")
                    guard case .rendering(let current,_) = renderedExport, current == token else { return }
                    guard canPresentRenderedExport, store.acceptsHierarchyOutlineSnapshot(snapshot) else {
                        cancelRenderedExportPreparation()
                        store.status = "문서나 표시 범위가 바뀌어 개요 내보내기를 취소했습니다. 원본은 유지합니다."
                        return
                    }
                    renderedExport = .ready(token,file,snapshot.owner)
                } catch {
                    guard case .rendering(let current,_) = renderedExport, current == token else { return }
                    cancelRenderedExportPreparation()
                    if !(error is CancellationError) { store.status = error.localizedDescription }
                }
            }
        } catch { store.status = error.localizedDescription }
    }

    private func cancelRenderedExportPreparation() {
        renderedExportTask?.cancel(); renderedExportTask = nil
        renderedExport = .idle
    }

    private func penSettingsMenu(compact: Bool = false) -> some View {
        let scene = store.scene
        let settings = scene.effectivePenSettings
        return Menu {
            penColorPicker(scene:scene)
            penWidthPicker(scene:scene)
        } label: {
            if compact { toolbarLabel("다음 획의 펜 설정", icon:"paintpalette", compact:true) }
            else { Text("다음 획의 펜 설정") }
        }
        .disabled(penSettingsDisabled)
        .accessibilityLabel("다음 획의 펜 설정")
        .accessibilityValue("\(settings.color.label), \(Int(settings.width))포인트")
        .accessibilityHint("기존 획은 바꾸지 않으며 다음에 그리는 펜 획부터 적용합니다.")
        .accessibilityIdentifier("canvasPenSettings")
    }

    private var penSettingsDisabled: Bool { store.inkBusy || store.documentEditingBlocked }

    private var quickPenControls: some View {
        let scene = store.scene
        let settings = scene.effectivePenSettings
        return Group {
            Menu {
                penColorPicker(scene:scene).pickerStyle(.inline)
            } label: {
                Circle().fill(Color(uiColor:store.penTool.ink.color))
                    .overlay { Circle().strokeBorder(.secondary, lineWidth:1) }
                    .frame(width:20,height:20)
                    .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }
            .accessibilityLabel("펜 색")
            .accessibilityValue(settings.color.label)
            Menu {
                penWidthPicker(scene:scene).pickerStyle(.inline)
            } label: {
                Capsule().fill(.primary)
                    .frame(width:24,height:CGFloat(settings.width))
                    .frame(minWidth:44,minHeight:44).contentShape(Rectangle())
            }
            .accessibilityLabel("펜 굵기")
            .accessibilityValue("\(Int(settings.width))포인트")
        }.disabled(penSettingsDisabled)
    }

    private func penColorPicker(scene: CanvasScene) -> some View {
        let settings = scene.effectivePenSettings
        return Picker("펜 색", selection: Binding(get: { settings.color }, set: { color in
            store.choosePenSettings(.init(color:color, width:settings.width), expectedScene:scene)
        })) {
            ForEach(CanvasPenSettings.Color.allCases, id:\.self) { color in
                Text(color.label).frame(minWidth:44,minHeight:44).tag(color)
            }
        }.accessibilityIdentifier("canvasPenColor")
    }

    private func penWidthPicker(scene: CanvasScene) -> some View {
        let settings = scene.effectivePenSettings
        return Picker("펜 굵기 · CCR 포인트", selection: Binding(get: { settings.width }, set: { width in
            store.choosePenSettings(.init(color:settings.color, width:width), expectedScene:scene)
        })) {
            ForEach(CanvasPenSettings.widths, id:\.self) { width in
                Text("\(Int(width))포인트").frame(minWidth:44,minHeight:44).tag(width)
            }
        }.accessibilityIdentifier("canvasPenWidth")
    }

    private var foldButton: some View {
        let node = store.scene.nodes.first { $0.id == store.selectedNode }
        let collapsed = node?.isCollapsed == true
        return Button { store.toggleSelectedChildren() } label: {
            Label(collapsed ? "하위 요소 펼치기" : "하위 요소 접기",
                  systemImage: collapsed ? "chevron.down" : "chevron.right")
                .frame(minWidth:44,minHeight:44)
        }
        .disabled(node.map { !store.scene.canToggleChildren(of:$0.id) } ?? true)
        .accessibilityValue(collapsed ? "접힘" : "펼침")
        .accessibilityHint("하위 요소의 표시만 바꾸며 원본 획과 연결을 보존합니다.")
        .accessibilityIdentifier("canvasHierarchyFold")
    }

    private func sendButton(compact: Bool = false) -> some View {
        Button {
            Task { await send() }
        } label: {
            toolbarLabel("그림 수신함으로 보내기", icon:"paperplane.fill", compact:compact)
        }.buttonStyle(.borderedProminent).disabled(store.sendBusy)
    }

    private var inboxLabel: some View {
        Label("고정 그림 수신함",systemImage:"tray.full")
            .font(.subheadline)
            .accessibilityIdentifier("canvasInboxLabel")
    }

    private var vaultSheet: some View {
        NavigationStack {
            VStack(spacing:0) {
                if let snapshot = noteConflict { noteConflictPanel(snapshot) }
                else {
                    if store.canCompareNoteConflict && (store.vaultBlocked || store.noteReconciliationHeld ||
                        store.noteRecovery?.saveConflict?.requiresExplicitReconciliation == true ||
                        store.blockRecovery?.saveConflict?.requiresExplicitReconciliation == true || store.noteConflictChoice != nil) {
                        Button("일반 노트 충돌 자료 비교·명시 복구") { Task { await readNoteConflict() } }
                            .frame(minHeight:44).disabled(noteConflictBusy)
                            .accessibilityIdentifier("noteConflictCompare")
                    }
                    if let archive = noteConflictArchive {
                        DisclosureGroup("이전 미저장 입력·문단 작업 ID 보존본") {
                            Text(archive.noteRecovery?.draft ?? archive.blockRecovery?.draft ?? archive.draft).textSelection(.enabled)
                            if let operation = archive.blockRecovery?.pending?.operationId { Text("이전 작업 ID: \(operation.uuidString)").font(.caption) }
                            Button("보존 입력을 새 원문 위 미저장 초안으로 열기") {
                                do { try store.resumeArchivedNoteDraft(archive) } catch { store.vaultStatus = error.localizedDescription }
                            }.disabled(store.vaultBlocked || store.vaultDirty || store.vaultSaving || store.vaultInputBusy)
                        }.padding()
                    }

                if !store.noteRecoveryNotice.isEmpty {
                    VStack(alignment:.leading,spacing:6) {
                        Text(store.noteRecoveryNotice).font(.footnote)
                        if let recovery = store.noteRecovery, store.vaultNote == nil {
                            Text(recovery.base.path).font(.caption).textSelection(.enabled)
                            Button("보존된 노트 입력 열기") {
                                store.setNoteConnection(address:relayAddress,token:relayToken)
                                let connection = relay
                                Task {
                                    await store.restoreNoteDraft(load:connection.vaultNote)
                                }
                            }.frame(minHeight:44).disabled(store.vaultLoading)
                                .accessibilityIdentifier("obsidianRestoreNoteDraft")
                            Button("보존된 노트 입력 버리기",role:.destructive) { noteRecoveryDiscardOpen = true }
                                .frame(minHeight:44).disabled(store.vaultLoading)
                                .accessibilityIdentifier("obsidianDiscardNoteRecovery")
                        }
                    }.padding(.horizontal)
                }
                if !store.pdfExcerptRecoveryNotice.isEmpty {
                    VStack(alignment:.leading,spacing:6) {
                        Text(store.pdfExcerptRecoveryNotice).font(.footnote)
                        if let recovery = store.pdfExcerptRecovery, let view = recovery.viewRecovery {
                            Text(recovery.path).font(.caption).textSelection(.enabled)
                            if let reader = pdfReader {
                                Button("전송 없이 보기 설정 저장 결과 확인") {
                                    let connection = relay
                                    Task { await store.reloadPDFView(reader:reader,load:connection.vaultNote) }
                                }.disabled(store.pdfViewBusy || store.vaultSaving || recovery.saveConflict?.requiresExplicitReconciliation == true)
                                    .frame(minHeight:44)
                            }
                            Button("보존된 PDF 보기 초안 열기") { Task { await openVaultPDF(view.draft.state.pdfPath) } }
                                .frame(minHeight:44).disabled(store.vaultSaving || pdfLoading)
                        } else if let recovery = store.pdfExcerptRecovery, recovery.sourceKind == .epub {
                            Text(recovery.path).font(.caption).textSelection(.enabled)
                            Button("보존된 EPUB 발췌 원문 보기") {
                                do {
                                    guard let excerpt = try VaultEPUBExcerpt.parse(recovery.draft) else { throw VaultEPUBError.invalid }
                                    Task { await openVaultEPUB(excerpt.sourcePath,source:excerpt) }
                                } catch { store.vaultStatus = error.localizedDescription }
                            }.frame(minHeight:44).disabled(store.vaultSaving || pdfLoading)
                            Button("전송 없이 발췌 저장 결과 확인") { Task { await saveEPUBExcerpt(allowCreate:false) } }
                                .frame(minHeight:44).disabled(store.vaultSaving || pdfLoading)
                            Button("같은 EPUB 발췌 ID로 저장 재확인") { Task { await saveEPUBExcerpt(allowCreate:true) } }
                                .frame(minHeight:44).disabled(store.vaultSaving || pdfLoading || recovery.saveConflict?.requiresExplicitReconciliation == true)
                        } else if let recovery = store.pdfExcerptRecovery {
                            Text(recovery.path).font(.caption).textSelection(.enabled)
                            Button("보존된 발췌 결과 확인") { Task { await savePDFExcerpt(allowCreate:false) } }
                                .frame(minHeight:44).disabled(store.vaultSaving || store.vaultLoading || pdfLoading)
                            Button("같은 발췌 ID로 저장 재확인") { Task { await savePDFExcerpt(allowCreate:true) } }
                                .frame(minHeight:44).disabled(store.vaultSaving || store.vaultLoading || pdfLoading)
                            Button("발췌 생성 의도 버리기",role:.destructive) { pdfRecoveryDiscardOpen = true }
                                .frame(minHeight:44).disabled(store.vaultSaving || store.vaultLoading)
                        }
                    }.padding(.horizontal)
                }
                if !store.blockRecoveryNotice.isEmpty {
                    VStack(alignment:.leading,spacing:6) {
                        Text(store.blockRecoveryNotice).font(.footnote)
                        if store.blockRecovery != nil && !store.vaultBlockEditing {
                            Button("보존된 문단 입력 열기") { _ = store.restoreLinkedBlockDraft() }
                                .frame(minHeight:44).accessibilityIdentifier("obsidianRestoreBlockDraft")
                            Button("보존된 입력 버리기",role:.destructive) { recoveryDiscardOpen = true }
                                .frame(minHeight:44).accessibilityIdentifier("obsidianDiscardBlockRecovery")
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal)
                        .disabled(store.vaultDirty || store.vaultSaving || store.vaultLoading)
                }
                if store.hasPendingEPUBExcerpt {
                    VaultEPUBConflictControls(store:store,onCompare:{
                        let connection = relay
                        Task { await store.compareEPUBExcerptConflict(load:connection.vaultNoteConflict,loadCurrent:connection.vaultNote) }
                    },onResolve:{ decision in
                        let connection = relay
                        Task { await store.resolveEPUBExcerptConflict(decision,resolve:connection.resolveVaultNoteConflict) }
                    },onAdopt:{
                        let connection = relay
                        Task { await store.adoptEPUBExcerptCurrent(load:connection.vaultNote) }
                    })
                }
                if let reader = epubReader {
                    VaultEPUBStoreReader(reader:reader,canAct:store.epubIsCurrent(reader) && !store.vaultSaving && !store.hasPendingEPUBExcerpt,
                        searchIsCurrent:{ store.epubIsCurrent(reader) && !store.vaultSaving && !store.hasPendingEPUBExcerpt }) {
                        do {
                            guard store.epubIsCurrent(reader) else { throw VaultEPUBError.changed }
                            let excerpt = try reader.prepareExcerpt()
                            if store.prepareEPUBExcerpt(excerpt) { Task { await saveEPUBExcerpt(allowCreate:true) } }
                        } catch { store.vaultStatus = error.localizedDescription }
                    }
                    Button("EPUB 닫고 노트로 돌아가기") { _ = store.closeEPUBReader() }
                        .frame(minHeight:44).disabled(store.vaultSaving)
                } else if let reader = pdfReader {
                    VaultPDFPageControls(reader:reader).id(ObjectIdentifier(reader))
                        .disabled(store.vaultSaving || pdfLoading).padding(.horizontal)
                    DisclosureGroup("보기 설정 · 책갈피 · 자르기",isExpanded:$pdfControlsOpen) {
                        ScrollView {
                            VaultPDFViewEditingControls(store:store,reader:reader,
                                onSave:{ request in Task { await savePDFView(request,reader:reader) } },
                                onReload:{ let connection = relay; Task { await store.reloadPDFView(reader:reader,load:connection.vaultNote) } })
                                .frame(maxWidth:.infinity)
                        }.frame(maxHeight:240)
                    }.padding(.horizontal).accessibilityIdentifier("pdfViewSettings")
                    if store.hasPendingPDFView || store.pdfViewChoice?.closed == false {
                        Button("보기 설정 충돌 원문 비교") {
                            let connection = relay
                            Task { await store.comparePDFViewConflict(reader:reader,load:connection.vaultNoteConflict,loadCurrent:connection.vaultNote) }
                        }.disabled(store.pdfViewBusy || store.vaultSaving).frame(minHeight:44)
                    }
                    if let choice = store.pdfViewChoice, !choice.closed {
                        ScrollView {
                            VStack(alignment:.leading,spacing:12) {
                                Text("보기 설정 충돌 · 원문 비교").font(.headline)
                                Text("로컬 초안\n" + choice.original.draft).textSelection(.enabled)
                                ForEach(["현재","기준","외부","제안"],id:\.self) { label in
                                    let material = label == "현재" ? choice.conflict.materials.active : label == "기준" ? choice.conflict.materials.base : label == "외부" ? choice.conflict.materials.displaced : choice.conflict.materials.proposal
                                    Text(label + "\n" + (material?.markdown ?? "보존된 UTF-8 후보가 없습니다.")).textSelection(.enabled)
                                }
                                Button("현재 원문 유지 · 이전 초안 보존") {
                                    let connection = relay
                                    Task { await store.resolvePDFViewConflict(.keepCurrent,reader:reader,resolve:connection.resolveVaultNoteConflict) }
                                }.disabled(choice.conflict.materials.active?.validNote != true || store.pdfViewBusy)
                                Button("보존된 외부 원문 복원 · 이전 초안 보존") {
                                    let connection = relay
                                    Task { await store.resolvePDFViewConflict(.useDisplaced,reader:reader,resolve:connection.resolveVaultNoteConflict) }
                                }.disabled(choice.conflict.materials.displaced?.validNote != true || store.pdfViewBusy)
                            }.padding()
                        }.frame(maxHeight:320)
                    }
                    if let choice = store.pdfViewLocalChoice, !choice.closed {
                        ScrollView {
                            VStack(alignment:.leading,spacing:12) {
                                Text("현재 보기 원문과 보존된 로컬 초안").font(.headline)
                                Text("로컬 초안\n" + choice.original.draft).textSelection(.enabled)
                                Text("현재 원문\n" + choice.current.text).textSelection(.enabled)
                                Button("현재 보기 채택 · 이전 전체 초안 보존") {
                                    let connection = relay
                                    Task { await store.adoptPDFViewCurrent(reader:reader,load:connection.vaultNote) }
                                }.disabled(store.pdfViewBusy).frame(minHeight:44)
                            }.padding()
                        }.frame(maxHeight:320)
                    }
                    VaultPDFView(reader:reader).frame(maxWidth:.infinity,minHeight:200,maxHeight:.infinity)
                        .accessibilityLabel("PDF 원문 · 보기 설정")
                    Text(reader.snapshot.path).font(.caption).textSelection(.enabled)
                    Button("선택 텍스트를 발췌 노트로 저장하고 카드 연결") {
                        do {
                            let excerpt = try reader.excerpt()
                            store.setNoteConnection(address:relayAddress,token:relayToken)
                            if store.preparePDFExcerpt(excerpt) { Task { await savePDFExcerpt(allowCreate:true) } }
                        } catch { store.vaultStatus = error.localizedDescription }
                    }.frame(minHeight:44).disabled(store.vaultSaving || store.hasPendingPDFExcerpt || pdfLoading)
                    Button("PDF 닫고 노트로 돌아가기") { _ = store.closePDFView() }
                        .frame(minHeight:44).disabled(store.vaultSaving)
                } else if pdfLoading {
                    ProgressView("원문을 확인하는 중입니다.")
                } else if let note = store.vaultNote {
                    ScrollView {
                    VStack(spacing:6) {
                    if note.text.contains("ccr-epub-source") {
                        Button("EPUB 원문 보기 · SHA와 인용 출처 검증") {
                            do {
                                guard let source = try VaultEPUBExcerpt.parse(note.text) else { throw VaultEPUBError.invalid }
                                Task { await openVaultEPUB(source.sourcePath,source:source) }
                            } catch { store.vaultStatus = error.localizedDescription }
                        }.frame(minHeight:44).disabled(store.vaultDirty || store.vaultInputBusy || store.vaultSaving)
                    }
                    if note.text.contains("ccr-pdf-source") {
                        Button("PDF 원문 보기 · 출처 검증") {
                            do {
                                guard let source = try VaultPDFExcerpt.parse(note.text) else { throw VaultPDFError.invalid }
                                Task { await openVaultPDF(source.pdfPath,source:source) }
                            } catch { store.vaultStatus = error.localizedDescription }
                        }.frame(minHeight:44).disabled(store.vaultDirty || store.vaultInputBusy || store.vaultSaving)
                    }
                    Text(note.path).font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal)
                    if store.vaultBlockEditing {
                        VaultMarkdownEditor(text:$store.vaultBlockDraft,selection:$store.vaultBlockSelection,
                            identifier:"obsidianLinkedBlockEditor",label:"Obsidian 연결 문단 편집기",
                            inputBusy:$store.vaultInputBusy,editSession:{ store.vaultInputSessionID })
                            .id(store.vaultInputSessionID)
                            .frame(minHeight:150).disabled(store.vaultLoading || store.vaultInputSessionID == nil)
                            .accessibilityIdentifier("obsidianLinkedBlockEditor")
                        Text("연결 문단 편집 · 블록 표식과 다른 문단은 그대로 보존됩니다.")
                            .font(.footnote).padding(.horizontal)
                    } else {
                        if !vaultRawMarkdown, let session = store.vaultPDFEditSession {
                            VaultPDFFields(store:store,session:session)
                                .id(session)
                        } else if !vaultRawMarkdown, let session = store.vaultReviewEditSession {
                            VaultReviewFields(store:store,session:session,showRawMarkdown:{ vaultRawMarkdown = true })
                                .id(session.inputSessionID)
                        } else {
                            VaultMarkdownEditor(text:$store.vaultDraft,selection:$store.vaultSelection,
                                inputBusy:$store.vaultInputBusy,editSession:{ store.vaultInputSessionID })
                                .id(store.vaultInputSessionID)
                                .frame(minHeight:150)
                                .disabled(store.vaultSaving || store.vaultLoading || store.vaultInputSessionID == nil)
                                .accessibilityIdentifier("obsidianMarkdownEditor")
                        }
                        if let message = store.vaultPDFCardMessage {
                            Text(message).font(.footnote).padding(.horizontal)
                                .accessibilityIdentifier("obsidianPDFSourceState")
                        }
                        if store.vaultReviewEditSession != nil || store.vaultPDFEditSession != nil {
                            Button(vaultRawMarkdown ? (store.vaultPDFEditSession != nil ? "제목·메모 편집" : "질문과 답 편집") : "Markdown 원문 편집") {
                                vaultRawMarkdown.toggle()
                            }.frame(minHeight:44)
                                .disabled(store.vaultInputBusy || store.vaultSaving || store.vaultLoading)
                                .accessibilityIdentifier("obsidianReviewEditorMode")
                        }
                        VStack(alignment:.leading,spacing:6) {
                            Text(store.vaultReviewMessage).font(.footnote)
                            ViewThatFits(in:.horizontal) {
                                HStack { vaultReviewButtons }
                                VStack(alignment:.leading) { vaultReviewButtons }
                            }
                        }.padding(.horizontal)
                    }
                    VStack(alignment:.leading,spacing:6) {
                        if let id = store.vaultLinkedBlockID {
                            Text("연결 블록 ^\(id)").font(.caption).textSelection(.enabled)
                        }
                        if !store.vaultBlockEditing {
                        if store.vaultLinkedBlockID != nil {
                            Button { _ = store.beginLinkedBlockEdit() } label: {
                                Text("연결 문단만 수정").frame(maxWidth:.infinity,minHeight:44)
                            }.disabled(!store.vaultCanAttach)
                                .accessibilityIdentifier("obsidianEditLinkedBlock")
                        }
                        Text(store.vaultExcerptMessage).font(.footnote)
                        Button { Task { await excerptVaultBlock() } } label: {
                            Text("선택 문단 발췌").frame(maxWidth:.infinity,minHeight:44)
                        }
                            .buttonStyle(.borderedProminent)
                            .disabled(store.vaultSelectedBlock == nil)
                            .accessibilityHint("선택한 일반 문단을 고유한 원본 표식으로 연결합니다.")
                        Button {
                            if store.attachOpenedVaultNote() != nil, store.closeVaultEditor() { vaultOpen = false }
                        } label: {
                            Text("전체 노트 연결").frame(maxWidth:.infinity,minHeight:44)
                        }.disabled(!store.vaultCanAttach)
                        }
                        if store.noteRecoveryWriteFailed {
                            Button { store.retryNoteDraftPreservation() } label: {
                                Text("입력 보존 다시 시도").frame(maxWidth:.infinity,minHeight:44)
                            }.disabled(store.vaultBlocked || store.vaultSaving || store.vaultLoading || store.vaultInputBusy)
                                .accessibilityIdentifier("obsidianRetryNotePreservation")
                        }
                        if store.vaultBlocked && !store.vaultDirty {
                            Button { Task { await openVaultNote(note.path) } } label: {
                                Text("원본 다시 읽기").frame(maxWidth:.infinity,minHeight:44)
                            }
                        }
                        if store.vaultDirty {
                            Button(role:.destructive) { vaultDiscardOpen = true } label: {
                                Text("입력 버리고 닫기").frame(maxWidth:.infinity,minHeight:44)
                            }.disabled(store.vaultSaving)
                        }
                    }.padding(.horizontal)
                    }
                    }
                } else if store.vaultLoading {
                    ProgressView("원본 노트를 읽는 중입니다.")
                } else {
                    List(vaultEntries) { entry in
                        Button {
                            if entry.kind == "directory" {
                                vaultDirectory = entry.path
                                Task { await loadVaultEntries() }
                            } else if entry.kind == "epub" {
                                Task { await openVaultEPUB(entry.path) }
                            } else if entry.kind == "pdf" {
                                Task { await openVaultPDF(entry.path) }
                            } else if entry.kind == "note" { Task { await openVaultNote(entry.path) } }
                        } label: {
                            Label(entry.name,systemImage:entry.kind == "directory" ? "folder" : entry.kind == "pdf" ? "doc.richtext" : entry.kind == "epub" ? "book.closed" : "doc.text")
                        }.frame(minHeight:44)
                    }
                }
                Text(store.vaultStatus.isEmpty ? vaultStatus : store.vaultStatus)
                    .font(.footnote).frame(maxWidth:.infinity,alignment:.leading).padding(10)
                }
            }
            .navigationTitle(epubReader != nil ? "EPUB 원문" : pdfReader == nil ? (store.vaultNote == nil ? "Obsidian 노트" : "노트 편집") : "PDF 원문 · 보기 설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.topBarLeading) {
                    if noteConflict != nil { EmptyView() }
                    else if epubReader != nil {
                        Button("EPUB 닫기") { _ = store.closeEPUBReader() }.frame(minWidth:44,minHeight:44).disabled(store.vaultSaving)
                    } else if pdfReader != nil {
                        Button("PDF 닫기") { _ = store.closePDFView() }.frame(minWidth:44,minHeight:44)
                            .disabled(store.vaultSaving)
                    } else if store.vaultNote != nil {
                        Button("목록") { _ = store.closePDFView(); _ = store.closeVaultEditor() }.frame(minWidth:44,minHeight:44)
                    } else if !vaultDirectory.isEmpty {
                        Button("상위 폴더") {
                            vaultDirectory = vaultDirectory.split(separator:"/").dropLast().joined(separator:"/")
                            Task { await loadVaultEntries() }
                        }
                    }
                }
                ToolbarItemGroup(placement:.topBarTrailing) {
                    if noteConflict != nil { EmptyView() }
                    else if store.vaultNote != nil {
                        Button(store.vaultBlockHasPendingSave ? "저장 결과 확인" : "저장") { Task { await saveVaultNote() } }
                            .frame(minWidth:44,minHeight:44)
                            .disabled(store.vaultBlockEditing ? !store.vaultBlockCanSave : !store.vaultCanSave)
                    } else {
                        Button("새로고침",systemImage:"arrow.clockwise") { Task { await loadVaultEntries() } }
                            .disabled(store.vaultLoading)
                    }
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button(noteConflict != nil ? "비교 닫기 · 입력 보존" : (store.vaultDirty && !store.vaultBlockEditing ? "취소 · 초안 보존" : "닫기")) {
                        if noteConflict != nil { noteConflictGeneration &+= 1; noteConflict = nil }
                        else if store.vaultDirty && !store.vaultBlockEditing {
                            if store.pauseVaultNoteEditing() { vaultOpen = false }
                        } else if store.closeEPUBReader() && store.closePDFView() && store.closeVaultEditor() { vaultOpen = false }
                    }.frame(minWidth:44,minHeight:44)
                        .disabled(noteConflictBusy || store.vaultInputBusy || store.vaultSaving || store.vaultLoading || store.noteRecoveryWriteFailed)
                        .accessibilityIdentifier("obsidianClosePreservingDraft")
                }
            }
            .interactiveDismissDisabled(noteConflictBusy || store.vaultDirty || store.vaultSaving || store.vaultInputBusy || pdfLoading || pdfReader?.hasViewEdits == true)
            .onChange(of:store.vaultInputSessionID) { _,_ in vaultRawMarkdown = false }
            .onChange(of:relayAddress) { _,_ in _ = store.closeEPUBReader(); _ = store.closePDFView() }
            .onChange(of:relayToken) { _,_ in _ = store.closeEPUBReader(); _ = store.closePDFView() }
            .onChange(of:store.scene.id) { _,_ in _ = store.closeEPUBReader(); _ = store.closePDFView() }
            .onDisappear { _ = store.closeEPUBReader(); _ = store.closePDFView() }
            .sheet(item:$vaultReview) { session in
                VaultReviewSheet(store:store,session:session) { grade in
                    store.setNoteConnection(address:relayAddress,token:relayToken)
                    let connection = relay
                    return await store.rateVaultReview(session,grade:grade,injectedDate:Date(),save:{ path,sha,text in
                        try await connection.saveVaultNote(at:path,baseSha256:sha,text:text)
                    },load:connection.vaultNote)
                }
            }
            .alert("발췌 생성 의도를 버릴까요?",isPresented:$pdfRecoveryDiscardOpen) {
                Button("생성 의도 버리기",role:.destructive) { _ = store.discardPDFExcerptRecovery() }
                Button("취소",role:.cancel) {}
            } message: {
                Text("이 기기의 생성 의도만 비웁니다. 저장된 Markdown이나 PDF 원본은 지우지 않습니다.")
            }
            .alert("선택한 일반 노트 원문으로 복구할까요?",isPresented:$noteConflictConfirm) {
                Button("선택 원문으로 명시 복구") { if let decision = noteConflictDecision { Task { await resolveNoteConflict(decision) } } }
                Button("취소",role:.cancel) {}
            } message: {
                Text("현재 또는 외부 변경 원문을 서버에서 선택하고 다시 읽습니다. 기존 원문·미저장 입력·제출문·문단 작업 ID는 별도 보존하며 자동 재전송하지 않습니다.")
            }
            .alert("보존된 노트 입력을 버릴까요?",isPresented:$noteRecoveryDiscardOpen) {
                Button("입력 버리기",role:.destructive) { _ = store.discardNoteRecovery() }
                Button("취소",role:.cancel) {}
            } message: {
                Text("이 기기에 보존한 미저장 노트 입력만 버립니다. Obsidian 원본과 이미 저장된 결과는 변경하지 않습니다.")
            }
            .alert("보존된 입력을 버릴까요?",isPresented:$recoveryDiscardOpen) {
                Button("입력 버리기",role:.destructive) { _ = store.discardLinkedBlockRecovery() }
                Button("취소",role:.cancel) {}
            } message: {
                Text("이 기기의 복구 입력과 미확인 작업 기록만 버립니다. 이미 서버에 저장된 결과는 취소되지 않습니다.")
            }
            .alert("저장하지 않은 입력을 버릴까요?",isPresented:$vaultDiscardOpen) {
                Button("입력 버리고 닫기",role:.destructive) {
                    if store.closeVaultEditor(discard:true) { vaultOpen = false }
                }
                Button("계속 편집",role:.cancel) {}
            } message: {
                Text("현재 입력만 버립니다. Obsidian 원본은 변경하지 않습니다.")
            }
        }
    }

    private func noteChoiceURL() throws -> URL { try CanvasRuntime.conflictRecoveryURL("NoteConflictChoice.json") }
    private func readNoteConflict(refresh: Bool = false) async {
        guard !noteConflictBusy, !pdfLoading, pdfReader == nil, !Task.isCancelled, let path = store.noteConflictPath,
              CanvasRelay.ordinaryNotePath(path) else { return }
        store.setNoteConnection(address:relayAddress,token:relayToken)
        let address = relayAddress, token = relayToken, generation = noteConflictGeneration
        do {
            let local = try store.captureNoteConflictLocal(path:path)
            noteConflictBusy = true; defer { noteConflictBusy = false }
            var previous: NoteConflictLocalChoice?
            if let raw = try? CanvasLocalFile.read(noteChoiceURL()) {
                guard raw.count <= 12*1024*1024 else { throw VaultBlockRecoveryError.corrupt }
                if store.pdfViewChoice != nil || store.pdfViewLocalChoice != nil {
                    guard store.pdfViewChoice?.closed == true || store.pdfViewLocalChoice?.closed == true else { throw VaultBlockRecoveryError.publicationConflict }
                    try store.archiveCompletedPDFViewChoiceForNoteEditor()
                } else {
                let old = try JSONDecoder().decode(NoteConflictLocalChoice.self,from:raw).validated()
                if old.address == address, old.path == path, old.sceneID == local.sceneID {
                previous = old
                let archive = try CanvasRuntime.conflictRecoveryURL(old.backupFilename)
                let archiveBytes = try CanvasLocalFile.read(archive)
                guard CanvasPacket.sha(archiveBytes) == old.backupSHA256 else { throw VaultBlockRecoveryError.corrupt }
                noteConflictArchive = try JSONDecoder().decode(NoteConflictLocalState.self,from:archiveBytes)
                if !refresh && [.pending,.refreshRequired,.serverResolved].contains(old.phase) {
                    noteConflict = try JSONDecoder().decode(CanvasRelay.NoteConflict.self,from:old.snapshot).validated(path:path)
                    noteConflictLocal = local; noteConflictChoice = old
                    noteConflictMessage = "이전 복구 선택을 보존했습니다. 서버 거부 뒤에는 새 자료를 읽고, 결과 미확인이면 같은 선택만 명시 확인하세요."
                    return
                }
                } else {
                    guard [.completed,.superseded].contains(old.phase) else { throw VaultBlockRecoveryError.context }
                }
                }
            }
            let snapshot: CanvasRelay.NoteConflict
            do { snapshot = try await relay.vaultNoteConflict(path:path) }
            catch let error as NSError where error.domain == "CanvasRelay" && error.code == 404 && previous?.phase == .completed {
                guard generation == noteConflictGeneration, relayAddress == address, relayToken == token else { return }
                noteConflict = nil; store.vaultStatus = "현재 미조정 충돌은 없습니다. 이전 미저장 입력은 보존본에서 확인할 수 있습니다."
                return
            }
            guard !Task.isCancelled, generation == noteConflictGeneration, relayAddress == address, relayToken == token,
                  try store.captureNoteConflictLocal(path:path) == local else { throw VaultBlockRecoveryError.changed }
            if refresh, var prior = previous {
                let archive = try CanvasRuntime.conflictRecoveryURL("NoteConflictAttempt-\(UUID().uuidString.lowercased()).json")
                try CanvasLocalFile.write(JSONEncoder().encode(prior),to:archive)
                // A fresh GET is not authority to resolve an unfinished local choice.
                if ![.completed,.superseded].contains(prior.phase) { prior.phase = .refreshRequired }
                try CanvasLocalFile.write(JSONEncoder().encode(prior),to:noteChoiceURL())
            }
            noteConflict = snapshot; noteConflictLocal = local; noteConflictChoice = nil
            noteConflictMessage = "현재·기준·외부 변경·제안 원문과 보존 입력을 대조한 뒤 선택하세요. 조회는 저장하지 않습니다."
        } catch {
            guard generation == noteConflictGeneration, relayAddress == address, relayToken == token else { return }
            noteConflictMessage = error.localizedDescription; store.vaultStatus = "일반 노트 복구 자료 확인 실패 · 입력과 작업 ID 유지: \(error.localizedDescription)"
        }
    }
    private func resolveNoteConflict(_ decision: CanvasRelay.ConflictDecision) async {
        guard !noteConflictBusy, !Task.isCancelled, let snapshot = noteConflict, let local = noteConflictLocal else { return }
        let address = relayAddress, token = relayToken, generation = noteConflictGeneration
        do {
            guard local.address == address, try store.captureNoteConflictLocal(path:snapshot.path) == local,
                  snapshot.selected(decision)?.validNote == true else { throw VaultBlockRecoveryError.changed }
            noteConflictBusy = true; defer { noteConflictBusy = false }
            var choice: NoteConflictLocalChoice
            if let prior = noteConflictChoice {
                guard [.pending,.serverResolved].contains(prior.phase), prior.decision == decision.rawValue else { throw VaultBlockRecoveryError.changed }
                choice = prior
            } else {
                let filename = "NoteConflictLocal-\(UUID().uuidString.lowercased()).json"
                let backup = try CanvasRuntime.conflictRecoveryURL(filename)
                let bytes = try JSONEncoder().encode(local)
                try CanvasLocalFile.write(bytes,to:backup)
                guard try CanvasLocalFile.read(backup) == bytes else { throw VaultBlockRecoveryError.corrupt }
                choice = NoteConflictLocalChoice(schema:"ccr.note-conflict-choice/v1",sceneID:local.sceneID,address:address,path:snapshot.path,
                    backupFilename:filename,backupSHA256:CanvasPacket.sha(bytes),snapshot:try JSONEncoder().encode(snapshot),decision:decision.rawValue,phase:.pending)
                if let old = try? CanvasLocalFile.read(noteChoiceURL()) {
                    let preservedChoice = try CanvasRuntime.conflictRecoveryURL("NoteConflictAttempt-\(UUID().uuidString.lowercased()).json")
                    try CanvasLocalFile.write(old,to:preservedChoice)
                }
                try CanvasLocalFile.write(JSONEncoder().encode(choice),to:noteChoiceURL())
                noteConflictChoice = choice
            }
            let backup = try CanvasRuntime.conflictRecoveryURL(choice.backupFilename)
            let archiveBytes = try CanvasLocalFile.read(backup)
            guard CanvasPacket.sha(archiveBytes) == choice.backupSHA256 else { throw VaultBlockRecoveryError.corrupt }
            let archived = try JSONDecoder().decode(NoteConflictLocalState.self,from:archiveBytes)
            let originalEncoder = JSONEncoder(); originalEncoder.outputFormatting = [.sortedKeys]
            if local.noteRecovery != nil, try originalEncoder.encode(local.noteRecovery) != originalEncoder.encode(archived.noteRecovery) { throw VaultBlockRecoveryError.changed }
            if local.blockRecovery != nil, try originalEncoder.encode(local.blockRecovery) != originalEncoder.encode(archived.blockRecovery) { throw VaultBlockRecoveryError.changed }
            let selected = try await relay.resolveVaultNoteConflict(snapshot,decision:decision)
            guard !Task.isCancelled, generation == noteConflictGeneration, relayAddress == address, relayToken == token,
                  try store.captureNoteConflictLocal(path:snapshot.path) == local else { throw VaultBlockRecoveryError.changed }
            choice.phase = .serverResolved; choice.resolvedSHA256 = selected.sha256
            try CanvasLocalFile.write(JSONEncoder().encode(choice),to:noteChoiceURL())
            noteConflictChoice = choice
            try store.installReconciledNote(selected,expected:local,archive:backup,archiveSHA:choice.backupSHA256)
            choice.phase = .completed
            try CanvasLocalFile.write(JSONEncoder().encode(choice),to:noteChoiceURL())
            try store.finishNoteReconciliation(selected)
            noteConflictArchive = archived; noteConflict = nil; noteConflictChoice = nil; noteConflictLocal = nil
        } catch {
            if generation != noteConflictGeneration || relayAddress != address || relayToken != token { return }
            if VaultSaveConflict.classified(error) != nil, var choice = noteConflictChoice {
                choice.phase = .refreshRequired; noteConflictChoice = choice
                try? CanvasLocalFile.write(JSONEncoder().encode(choice),to:noteChoiceURL())
            }
            noteConflictMessage = "복구 미확인 · 원문·입력·작업 ID를 보존합니다. 자동 재시도하지 않습니다. \(error.localizedDescription)"
            store.vaultStatus = noteConflictMessage
        }
    }
    private func noteConflictPanel(_ snapshot: CanvasRelay.NoteConflict) -> some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                Text(noteConflictMessage).foregroundStyle(.orange)
                Text(snapshot.path).font(.caption).textSelection(.enabled)
                noteConflictMaterial("현재 서버 원문",snapshot.materials.active)
                noteConflictMaterial("저장 전 기준 원문",snapshot.materials.base)
                noteConflictMaterial("보존된 외부 변경본",snapshot.materials.displaced)
                noteConflictMaterial("제안본",snapshot.materials.proposal)
                DisclosureGroup("iPad 미저장 입력과 문단 작업 ID") {
                    Text(noteConflictLocal?.noteRecovery?.draft ?? noteConflictLocal?.blockRecovery?.draft ?? noteConflictLocal?.draft ?? "").textSelection(.enabled)
                    if let op = noteConflictLocal?.blockRecovery?.pending?.operationId { Text(op.uuidString).font(.caption) }
                }
                ForEach(CanvasRelay.ConflictDecision.allCases) { decision in
                    Button(decision.title) { noteConflictDecision = decision; noteConflictConfirm = true }
                        .frame(minHeight:44).disabled(noteConflictBusy || snapshot.selected(decision)?.validNote != true ||
                            noteConflictChoice?.phase == .refreshRequired ||
                            (noteConflictChoice != nil && noteConflictChoice?.decision != decision.rawValue))
                        .accessibilityIdentifier("noteConflict-" + decision.rawValue)
                }
                Button("이전 선택·입력을 보존하고 새 자료 읽기") { Task { await readNoteConflict(refresh:true) } }.disabled(noteConflictBusy)
            }.padding()
        }
    }
    @ViewBuilder private func noteConflictMaterial(_ title: String,_ material: CanvasRelay.NoteConflictMaterial?) -> some View {
        DisclosureGroup(title) {
            if let material {
                Text(material.sha256).font(.caption2).textSelection(.enabled)
                Text(material.validNote ? "원문 바이트·SHA 확인" : "선택할 수 없는 보존 자료").font(.caption)
                ScrollView([.horizontal,.vertical]) { Text(material.markdown ?? "원문을 UTF-8로 표시할 수 없습니다.").font(.system(.caption,design:.monospaced)).textSelection(.enabled) }.frame(height:180)
            } else { Text("자료 없음") }
        }
    }

    @ViewBuilder
    private var vaultReviewButtons: some View {
        Button("복습 카드 추가") {
            if store.insertVaultReviewTemplate() { vaultRawMarkdown = false }
        }
            .frame(minHeight:44).disabled(!store.vaultReviewCanInsert)
            .accessibilityIdentifier("obsidianInsertReviewCard")
        if let item = store.vaultReviewItem {
            Picker("복습 대상",selection:$vaultReviewFilter) {
                ForEach(VaultReviewCard.Filter.allCases,id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu).frame(minHeight:44)
                .accessibilityIdentifier("obsidianReviewFilter")
            TimelineView(.explicit([Date(),Date(timeIntervalSince1970:Double(item.card.metadata.dueAt ?? 0))].sorted())) { tick in
                if item.isVisible(filter:vaultReviewFilter,at:tick.date) {
                    Button("복습 보기") { vaultReview = store.beginVaultReview(filter:vaultReviewFilter,at:Date()) }
                        .frame(minHeight:44).disabled(!store.vaultReviewCanBegin)
                        .accessibilityIdentifier("obsidianReviewCard")
                } else if let due = item.card.metadata.dueAt {
                    Text("다음 복습: \(Date(timeIntervalSince1970:Double(due)).formatted(date:.abbreviated,time:.shortened))")
                        .accessibilityIdentifier("obsidianReviewDeferred")
                }
            }
        }
    }

    private func loadVaultEntries() async {
        let directory = vaultDirectory, address = relayAddress, token = relayToken
        do {
            let entries = try await relay.vaultEntries(in:directory)
            guard !Task.isCancelled, vaultDirectory == directory,
                  relayAddress == address, relayToken == token else { return }
            vaultEntries = entries
            vaultStatus = "Mac Obsidian 보관함 · \(entries.count)개 항목"
        } catch { vaultStatus = "노트 목록을 읽지 못했습니다: \(error.localizedDescription)" }
    }

    private func openVaultEPUB(_ path: String, source: VaultEPUBExcerpt? = nil) async {
        guard !noteConflictBusy, noteConflict == nil else { return }
        store.setNoteConnection(address:relayAddress,token:relayToken)
        let connection = relay
        _ = await store.openEPUB(path,source:source,load:connection.vaultEPUB)
    }
    private func saveEPUBExcerpt(allowCreate: Bool) async {
        store.setNoteConnection(address:relayAddress,token:relayToken)
        let connection = relay
        _ = await store.saveEPUBExcerpt(allowCreate:allowCreate,create:{ path,text in
            try await connection.createVaultNote(at:path,text:text)
        },load:connection.vaultNote)
    }
    private func openVaultPDF(_ path: String, source: VaultPDFExcerpt? = nil) async {
        guard !noteConflictBusy, noteConflict == nil else { return }
        store.setNoteConnection(address:relayAddress,token:relayToken)
        let connection = relay
        _ = await store.openPDFView(path,source:source,loadPDF:connection.vaultPDF,loadNote:connection.vaultNote)
    }
    private func savePDFView(_ request: VaultPDFViewState.SaveRequest, reader: VaultPDFReader) async {
        let connection = relay
        await store.savePDFView(request,reader:reader,save:{ path,base,text in
            if let base { return try await connection.saveVaultNote(at:path,baseSha256:base,text:text) }
            return try await connection.createVaultNote(at:path,text:text)
        },load:connection.vaultNote)
    }
    private func savePDFExcerpt(allowCreate: Bool) async {
        store.setNoteConnection(address:relayAddress,token:relayToken)
        let connection = relay
        let id = await store.savePDFExcerpt(allowCreate:allowCreate,create:{ path,text in
            try await connection.createVaultNote(at:path,text:text)
        },load:connection.vaultNote)
        if id != nil { _ = store.closePDFView() }
    }

    private func openVaultNote(_ path: String, nodeID: UUID? = nil) async {
        store.setNoteConnection(address:relayAddress,token:relayToken)
        let connection = relay
        await store.openVaultNote(path,nodeID:nodeID,load:connection.vaultNote)
    }

    private func saveVaultNote() async {
        store.setNoteConnection(address:relayAddress,token:relayToken)
        let connection = relay
        if store.vaultBlockEditing {
            await store.saveLinkedBlock(replace: { path,id,edit in
                try await connection.replaceVaultBlock(at:path,blockID:id,edit:edit)
            },load:connection.vaultNote)
            return
        }
        await store.saveVaultNote(save:{ path, sha, text in
            try await connection.saveVaultNote(at:path,baseSha256:sha,text:text)
        },load:connection.vaultNote)
    }

    private func excerptVaultBlock() async {
        store.setNoteConnection(address:relayAddress,token:relayToken)
        let connection = relay
        let id = await store.excerptSelectedVaultBlock(save: { path,sha,text in
            try await connection.saveVaultNote(at:path,baseSha256:sha,text:text)
        },load:connection.vaultNote)
        if id != nil && !store.vaultDirty && store.closeVaultEditor() { vaultOpen = false }
    }

    private func sceneBytes() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(store.scene)
    }

    private static func canvasVaultCheckpointURL() throws -> URL {
        try CanvasRuntime.stateURL(.checkpoint)
    }

    private func saveCanvasVaultCheckpoint() throws {
        guard canvasVaultBlocked || (syncedSceneSha != nil && canvasNoteSha != nil) || pendingSceneSha != nil else {
            throw CanvasSendError.outboxUnavailable
        }
        let data = try JSONEncoder().encode(CanvasVaultCheckpoint(
            sceneID:store.scene.id,address:relayAddress,sceneSha:syncedSceneSha,
            noteSha:canvasNoteSha,pendingSceneSha:pendingSceneSha,saveConflict:canvasSaveConflict,localSceneSha:syncedLocalSceneSha))
        try CanvasLocalFile.write(data,to:Self.canvasVaultCheckpointURL())
    }

    private func remoteCanvasIsPrefix(_ remote: CanvasRelay.VaultCanvas,
                                      of local: CanvasScene, drawing: PKDrawing) -> Bool {
        guard let bytes = Data(base64Encoded:remote.sceneJSONBase64),
              let prior = try? JSONDecoder().decode(CanvasScene.self,from:bytes),
              let priorDrawingData = Data(base64Encoded:prior.drawingBase64),
              let priorDrawing = try? PKDrawing(data:priorDrawingData),
              prior.id == local.id, prior.schemaVersion == local.schemaVersion,
              prior.width == local.width, prior.height == local.height,
              prior.effectivePenSettings == local.effectivePenSettings,
              prior.revision < local.revision,
              prior.strokes.count < local.strokes.count,
              priorDrawing.strokes.count == prior.strokes.count,
              drawing.strokes.count == local.strokes.count,
              Array(local.strokes.prefix(prior.strokes.count)) == prior.strokes,
              prior.nodes == local.nodes, prior.links == local.links,
              prior.annotations == local.annotations,
              drawing.strokes.count >= priorDrawing.strokes.count else { return false }
        return zip(drawing.strokes,priorDrawing.strokes).allSatisfy { current, saved in
            guard current.id == saved.id, current.randomSeed == saved.randomSeed,
                  current.renderGroupID == saved.renderGroupID,
                  current.renderState == nil, saved.renderState == nil,
                  current.ink.inkType == saved.ink.inkType,
                  current.ink.color.isEqual(saved.ink.color),
                  current.transform == saved.transform,
                  current.mask == nil, saved.mask == nil,
                  current.path.creationDate == saved.path.creationDate,
                  current.path.count == saved.path.count else { return false }
            return zip(current.path,saved.path).allSatisfy { a,b in
                a.location == b.location && a.timeOffset == b.timeOffset &&
                a.size == b.size && a.opacity == b.opacity &&
                a.force == b.force && a.azimuth == b.azimuth &&
                a.altitude == b.altitude && a.secondaryScale == b.secondaryScale &&
                a.threshold == b.threshold && a.lateralJitter == b.lateralJitter
            }
        }
    }

    private func synchronizeCanvasToVault() async {
        if store.isDocumentSource { await store.synchronizeDocumentToVault(relay); return }
        store.refreshFileWorkspace()
        guard store.fileWorkspaceCanSync, !canvasSyncBusy, !Task.isCancelled, !store.inkHistory.usingTool else { return }
        if vaultSceneID != store.scene.id || vaultSyncAddress != relayAddress {
            vaultSceneID = store.scene.id
            vaultSyncAddress = relayAddress
            syncedSceneSha = nil
            syncedLocalSceneSha = nil
            canvasNoteSha = nil
            pendingSceneSha = nil
            canvasVaultBlocked = false
            canvasSaveConflict = nil
        }
        guard !canvasVaultBlocked else { return }
        if pendingSceneSha != nil && canvasSaveConflict != .acknowledgementLost {
            canvasVaultBlocked = true
            try? saveCanvasVaultCheckpoint()
            store.status = VaultBlockRecoveryError.publicationConflict.localizedDescription
        }
        guard !canvasVaultBlocked else { return }
        canvasSyncBusy = true
        defer { canvasSyncBusy = false }
        let scene = store.scene
        let connection = relay
        let address = relayAddress
        let token = relayToken
        func current() -> Bool {
            !Task.isCancelled && store.fileWorkspaceCanSync && canvasVaultEnabled && !canvasVaultBlocked &&
                !store.inkHistory.usingTool &&
                store.scene.id == scene.id && relayAddress == address && relayToken == token &&
                vaultSceneID == scene.id && vaultSyncAddress == address
        }
        do {
            let drawing = store.drawing
            let localSha = CanvasPacket.sha(try sceneBytes())
            let remote = try await connection.vaultCanvas(id:scene.id)
            guard current() else { return }
            if let remote {
                if remote.reconciliationRequired == true {
                    canvasSaveConflict = .reconciliationRequired; canvasVaultBlocked = true
                    try saveCanvasVaultCheckpoint()
                    store.status = VaultBlockRecoveryError.publicationConflict.localizedDescription
                    return
                }
                if syncedSceneSha == nil {
                    guard remote.sceneSha256 == localSha else {
                        canvasVaultBlocked = true
                        store.status = "Obsidian 그림과 iPad 원본이 다릅니다. 자동 덮어쓰기를 중단했습니다."
                        return
                    }
                    syncedSceneSha = remote.sceneSha256
                    syncedLocalSceneSha = remote.sceneSha256 == localSha ? localSha : nil
                    canvasNoteSha = remote.noteSha256
                    pendingSceneSha = nil
                    try saveCanvasVaultCheckpoint()
                }
                if remote.noteSha256 != canvasNoteSha || remote.sceneSha256 != syncedSceneSha {
                    guard remote.sceneSha256 == localSha ||
                          remoteCanvasIsPrefix(remote,of:scene,drawing:drawing) else {
                        canvasVaultBlocked = true
                        store.status = "Obsidian 그림이 다른 곳에서 수정됐습니다. iPad 원본을 보존했습니다."
                        return
                    }
                    syncedSceneSha = remote.sceneSha256
                    syncedLocalSceneSha = remote.sceneSha256 == localSha ? localSha : nil
                    canvasNoteSha = remote.noteSha256
                    pendingSceneSha = nil
                    try saveCanvasVaultCheckpoint()
                }
            } else if canvasNoteSha != nil {
                canvasVaultBlocked = true
                store.status = "Obsidian 그림 파일이 없어졌습니다. 자동 재생성을 중단했습니다."
                return
            }
            guard localSha != (syncedLocalSceneSha ?? syncedSceneSha) else { return }
            let baseSha = canvasNoteSha
            guard let image = await SceneRenderer.png(scene:scene), current(),
                  canvasNoteSha == baseSha else { return }
            pendingSceneSha = localSha
            canvasSaveConflict = nil
            try saveCanvasVaultCheckpoint()
            let saved = try await connection.saveVaultCanvas(scene:scene,imagePNG:image,
                                                             baseSha256:baseSha)
            guard current(), canvasNoteSha == baseSha else { return }
            syncedSceneSha = saved.sceneSha256
            syncedLocalSceneSha = localSha
            canvasNoteSha = saved.noteSha256
            pendingSceneSha = nil
            try saveCanvasVaultCheckpoint()
            store.status = "Pencil 그림과 구조 데이터가 Obsidian에 저장됐습니다."
        } catch {
            guard current() else { return }
            let conflict = VaultSaveConflict.classified(error)
            if conflict?.requiresExplicitReconciliation == true {
                canvasSaveConflict = conflict; canvasVaultBlocked = true
                do { try saveCanvasVaultCheckpoint() }
                catch { store.status = "충돌 상태 보존 실패 · 미확인 입력은 유지하며 자동 저장을 중단합니다."; return }
                store.status = VaultBlockRecoveryError.publicationConflict.localizedDescription
            } else {
                if conflict == .prepublication { pendingSceneSha = nil; canvasSaveConflict = nil }
                else if pendingSceneSha != nil { canvasSaveConflict = .acknowledgementLost }
                try? saveCanvasVaultCheckpoint()
                store.status = "Obsidian 그림 동기화 대기: \(error.localizedDescription)"
            }
        }
    }

    private enum CanvasEditorSheet: String, Identifiable {
        case shape, math, spacing, glyph, conflict, pages, documentConflict
        var id: String { rawValue }
    }
    private var requestedCanvasEditors: [CanvasEditorSheet] {
        var result: [CanvasEditorSheet] = []
        if store.inkShapeProposal != nil { result.append(.shape) }
        if store.inkMathProposal != nil { result.append(.math) }
        if inkSpacingOpen { result.append(.spacing) }
        if inkTextDeleteOpen { result.append(.glyph) }
        if canvasConflictOpen && !store.isDocumentSource { result.append(.conflict) }
        if pageManagerOpen { result.append(.pages) }
        if documentConflictOpen { result.append(.documentConflict) }
        return result
    }
    private var canvasEditorBinding: Binding<CanvasEditorSheet?> {
        Binding(get:{ canvasEditorSheet },set:{ if $0 == nil { dismissCanvasEditorSheet() } })
    }
    private func synchronizeCanvasEditorSheet() {
        if let active = canvasEditorSheet {
            if !requestedCanvasEditors.contains(active) { dismissCanvasEditorSheet() }
            return // A later candidate never replaces the sheet that already owns presentation.
        }
        canvasEditorSheet = requestedCanvasEditors.first
    }
    private func dismissCanvasEditorSheet() {
        let active = canvasEditorSheet
        canvasEditorSheet = nil
        switch active {
        case .spacing: inkSpacingTask?.cancel(); inkSpacing.invalidatePending(); inkSpacingOpen = false
        case .glyph: inkTextEditing.invalidatePending(); inkTextDeleteOpen = false
        case .shape: store.cancelInkShape()
        case .math: store.cancelInkMath()
        case .conflict: cancelCanvasConflictRead()
        case .pages: pageManagerOpen = false
        case .documentConflict: documentConflictOpen = false; documentDecision = nil
        case nil: break
        }
    }
    @ViewBuilder private func canvasEditorContent(_ sheet: CanvasEditorSheet) -> some View {
        switch sheet {
        case .spacing: spacingEditorSheet
        case .glyph: glyphEditorSheet
        case .math: inkMathSheet
        case .conflict: canvasConflictSheet
        case .pages: documentPagesSheet
        case .documentConflict: documentConflictSheet
        case .shape:
            if let proposal = store.inkShapeProposal {
                CanvasInkShapePreview(proposal:proposal,current:store.inkShapeIsCurrent,
                    confirm:{ _ = store.confirmInkShape() },cancel:{ store.cancelInkShape() })
            }
        }
    }
    private var spacingEditorSheet: some View {
            VStack {
                CanvasInkSpacingSheet(editing:inkSpacing,text:store.inkTextDeletionTarget?.text ?? "선택한 문구 없음",
                    propose:{ left,right,action,amount in
                        inkSpacingTask?.cancel()
                        inkSpacingTask = Task {
                            guard !Task.isCancelled, inkSpacingOpen else { return }
                            await store.proposeInkSpacing(left:left,right:right,action:action,amount:amount,editing:inkSpacing)
                        }
                    },
                    confirm:{ if store.confirmInkSpacing(inkSpacing) { inkSpacingOpen = false } },
                    cancel:{ inkSpacingTask?.cancel(); inkSpacing.invalidatePending(); inkSpacingOpen = false })
                Text(store.status).font(.footnote).padding()
            }
    }
    @ViewBuilder private var glyphEditorSheet: some View {
            if let target = store.inkTextDeletionTarget {
                VStack {
                    CanvasInkTextDeleteSheet(editing: inkTextEditing, text: target.text,
                        propose: { range in Task { await store.proposeInkTextDeletion(range: range, editing: inkTextEditing) } },
                        confirm: { if store.confirmInkTextDeletion(inkTextEditing) { inkTextDeleteOpen = false } },
                        cancel: { inkTextEditing.invalidatePending(); inkTextDeleteOpen = false })
                    Text(store.status).font(.footnote).padding()
                }
            } else {
                VStack {
                    Text("원본 획 선택이 바뀌었습니다. 인식된 문장의 획만 다시 선택하세요.")
                    Button("닫기") { inkTextEditing.invalidatePending(); inkTextDeleteOpen = false }
                }.padding()
            }
    }
    private var canPresentCanvasConflict: Bool {
        !store.isDocumentSource &&         !store.hasPendingInkProposal && !inkSpacingOpen && !inkTextDeleteOpen && !proposalInputBusy &&
        !inspectorOpen && !commentEditorOpen && !vaultOpen && !dictationOpen && !connectionOpen &&
        !workspaceDocumentsOpen && !workspacePickerOpen && !importOpen && !exportOpen && !renderedExport.isBusy && expandedCard == nil &&
        (canvasEditorSheet == nil || canvasEditorSheet == .conflict)
    }
    private func advanceCanvasConflictEpoch() {
        canvasConflictEpoch &+= 1; canvasConflictReadToken = nil
    }
    private func cancelCanvasConflictRead() {
        advanceCanvasConflictEpoch(); canvasConflictOpen = false
    }

    private static func recoveryCheckpointWhenMissing(address: String) -> CanvasVaultCheckpoint? {
        guard let url = try? CanvasRuntime.conflictRecoveryURL("CanvasConflictChoice.json"),
              let bytes = try? CanvasLocalFile.read(url), bytes.count <= 65*1024*1024,
              let choice = try? JSONDecoder().decode(CanvasConflictChoice.self,from:bytes),
              choice.address == address, CanvasRelay.ConflictMaterial.hash(choice.localSHA) else { return nil }
        return CanvasVaultCheckpoint(sceneID:choice.conflict.id,address:address,sceneSha:nil,noteSha:nil,
            pendingSceneSha:choice.localSHA,saveConflict:.unclassified)
    }
    private func conflictChoiceURL() throws -> URL {
        try CanvasRuntime.conflictRecoveryURL("CanvasConflictChoice.json")
    }
    private func restoreCanvasConflictChoice(_ prior: CanvasConflictChoice, local: String,
                                            address: String, token: String, epoch: UInt64) throws {
        guard prior.address == address, prior.conflict.id == store.scene.id else { throw VaultBlockRecoveryError.context }
        _ = try prior.conflict.validated(id:store.scene.id)
        let selected = try prior.conflict.selected(prior.decision)?.scene(id:store.scene.id)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let selectedSHA = try selected.map { CanvasPacket.sha(try encoder.encode($0)) }
        var retained = prior
        if retained.disposition == .resolved { retained.disposition = .pending }
        if local != prior.localSHA && local != selectedSHA { retained.disposition = .refreshRequired }
        canvasConflictSnapshotAddress = address; canvasConflictSnapshotToken = token; canvasConflictSnapshotEpoch = epoch
        canvasConflict = prior.conflict; canvasConflictPending = retained; canvasConflictLocalSHA = local
        canvasConflictStatus = retained.disposition == .refreshRequired ?
            "서버의 보존 자료 또는 iPad 입력이 바뀌었습니다. 이전 선택 요청은 보존하며 새 자료를 읽고 대조해야 합니다." :
            "이전 선택의 로컬 완료가 미확인입니다. 같은 선택만 명시적으로 확인할 수 있습니다. 다른 선택은 새 자료를 읽고 대조해야 합니다."
        canvasConflictOpen = true
    }
    private func readCanvasConflictNote() async {
        guard canvasVaultBlocked, !canvasSyncBusy, !Task.isCancelled, canPresentCanvasConflict,
              !store.inkBusy, !store.vaultInputBusy else { return }
        let id = store.scene.id, address = relayAddress, token = relayToken, epoch = canvasConflictEpoch
        let request = UUID(); canvasConflictReadToken = request; canvasSyncBusy = true
        defer { canvasSyncBusy = false; if canvasConflictReadToken == request { canvasConflictReadToken = nil } }
        func current() -> Bool {
            !Task.isCancelled && canvasConflictReadToken == request && canvasConflictEpoch == epoch &&
            canPresentCanvasConflict && store.scene.id == id && relayAddress == address && relayToken == token && canvasVaultBlocked
        }
        do {
            let local = CanvasPacket.sha(try sceneBytes())
            var resolvedChoice: CanvasConflictChoice?
            if let data = try? CanvasLocalFile.read(conflictChoiceURL()) {
                guard data.count <= 65*1024*1024 else { throw URLError(.dataLengthExceedsMaximum) }
                let prior = try JSONDecoder().decode(CanvasConflictChoice.self,from:data)
                if prior.disposition == .pending || prior.disposition == .refreshRequired {
                    try restoreCanvasConflictChoice(prior,local:local,address:address,token:token,epoch:epoch)
                    return
                }
                if prior.disposition == .resolved, prior.address == address, prior.conflict.id == id { resolvedChoice = prior }
            }
            let snapshot: CanvasRelay.VaultConflict
            do { snapshot = try await relay.vaultCanvasConflict(id:id) }
            catch let error as NSError where error.domain == "CanvasRelay" && error.code == 404 && resolvedChoice != nil {
                guard current(), CanvasPacket.sha(try sceneBytes()) == local else { return }
                try restoreCanvasConflictChoice(resolvedChoice!,local:local,address:address,token:token,epoch:epoch)
                return
            }
            guard current(), CanvasPacket.sha(try sceneBytes()) == local else { return }
            canvasConflictSnapshotAddress = address; canvasConflictSnapshotToken = token; canvasConflictSnapshotEpoch = epoch
            canvasConflict = snapshot; canvasConflictPending = nil; canvasConflictLocalSHA = local
            canvasConflictStatus = "현재·기준·외부 변경·제안본을 대조한 뒤 유효한 후보를 선택하세요. 이 조회는 저장하지 않습니다."
            canvasConflictOpen = true
        } catch {
            guard current() else { return }
            store.status = "충돌 자료 읽기 실패 · 원본과 차단 상태 유지: \(error.localizedDescription)"
        }
    }
    private func resolveCanvasConflict(_ decision: CanvasRelay.ConflictDecision) async {
        guard canvasVaultBlocked, !canvasSyncBusy, !Task.isCancelled, canPresentCanvasConflict,
              canvasConflictSnapshotAddress == relayAddress, canvasConflictSnapshotToken == relayToken,
              canvasConflictSnapshotEpoch == canvasConflictEpoch, store.canApplyReconciledCanvas, !proposalInputBusy,
              let snapshot = canvasConflict, let localSHA = canvasConflictLocalSHA else { return }
        let id = store.scene.id, address = relayAddress, token = relayToken, epoch = canvasConflictEpoch
        canvasSyncBusy = true; defer { canvasSyncBusy = false }
        do {
            guard snapshot.id == id, CanvasPacket.sha(try sceneBytes()) == localSHA,
                  let chosen = snapshot.selected(decision) else { throw VaultBlockRecoveryError.changed }
            let selectedScene = try chosen.scene(id:id)
            let choice: CanvasConflictChoice
            if let pending = canvasConflictPending {
                let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
                let selectedSHA = CanvasPacket.sha(try encoder.encode(selectedScene))
                guard pending.disposition == .pending, pending.decision == decision, pending.address == address,
                      (pending.localSHA == localSHA || selectedSHA == localSHA), pending.conflict.recoveryID == snapshot.recoveryID,
                      pending.conflict.expected == snapshot.expected else { throw VaultBlockRecoveryError.context }
                choice = pending
            } else {
                let filename = "CanvasConflictLocal-\(UUID().uuidString.lowercased()).json"
                let backup = try CanvasRuntime.conflictRecoveryURL(filename)
                let bytes = try sceneBytes()
                try CanvasLocalFile.write(bytes,to:backup)
                guard CanvasPacket.sha(try CanvasLocalFile.read(backup)) == localSHA else { throw VaultBlockRecoveryError.changed }
                choice = CanvasConflictChoice(address:address,localSHA:localSHA,backupFilename:filename,conflict:snapshot,decision:decision)
                let journal = try JSONEncoder().encode(choice)
                guard journal.count <= 65*1024*1024 else { throw URLError(.dataLengthExceedsMaximum) }
                try CanvasLocalFile.write(journal,to:conflictChoiceURL())
                canvasConflictPending = choice
            }
            guard choice.backupFilename.hasPrefix("CanvasConflictLocal-"), choice.backupFilename.hasSuffix(".json"),
                  UUID(uuidString:String(choice.backupFilename.dropFirst("CanvasConflictLocal-".count).dropLast(5))) != nil else { throw VaultBlockRecoveryError.corrupt }
            let backup = try CanvasRuntime.conflictRecoveryURL(choice.backupFilename)
            guard CanvasPacket.sha(try CanvasLocalFile.read(backup)) == choice.localSHA else { throw VaultBlockRecoveryError.corrupt }
            let (resolved,_) = try await relay.resolveVaultCanvasConflict(snapshot,decision:decision)
            guard !Task.isCancelled, canvasConflictEpoch == epoch, canPresentCanvasConflict,
                  canvasVaultBlocked, store.scene.id == id, relayAddress == address, relayToken == token,
                  store.canApplyReconciledCanvas, !proposalInputBusy, CanvasPacket.sha(try sceneBytes()) == localSHA else { throw VaultBlockRecoveryError.changed }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
            if CanvasPacket.sha(try encoder.encode(selectedScene)) != localSHA {
                try store.applyReconciledCanvas(selectedScene,expectedLocalSHA:localSHA,preservedAt:backup)
            }
            let canonicalSHA = CanvasPacket.sha(try sceneBytes())
            let checkpoint = CanvasVaultCheckpoint(sceneID:id,address:address,sceneSha:resolved.sceneSha256,
                noteSha:resolved.noteSha256,pendingSceneSha:nil,saveConflict:nil,localSceneSha:canonicalSHA)
            var complete = choice; complete.disposition = .resolved
            try CanvasLocalFile.write(JSONEncoder().encode(complete),to:conflictChoiceURL())
            try CanvasLocalFile.write(JSONEncoder().encode(checkpoint),to:Self.canvasVaultCheckpointURL())
            syncedSceneSha = resolved.sceneSha256; syncedLocalSceneSha = canonicalSHA; canvasNoteSha = resolved.noteSha256
            pendingSceneSha = nil; canvasSaveConflict = nil; canvasVaultBlocked = false
            canvasConflictPending = nil; canvasConflict = nil; canvasConflictOpen = false
            store.status = "서버의 명시 조정·원문 재조회·선택본 적용을 확인했습니다. 이전 iPad 입력과 서버 보존본은 유지하며 Files 저장은 별도 상태입니다."
        } catch {
            guard canvasConflictEpoch == epoch, store.scene.id == id,
                  relayAddress == address, relayToken == token else { return }
            // Typed409 may point to a new child journal. Preserve this request and require a fresh GET, never retry it.
            if VaultSaveConflict.classified(error) != nil, var prior = canvasConflictPending {
                prior.disposition = .refreshRequired; canvasConflictPending = prior
                try? CanvasLocalFile.write(JSONEncoder().encode(prior),to:conflictChoiceURL())
            }
            canvasConflictStatus = "조정 미확인 · 입력·보존본과 차단 상태를 유지합니다. 같은 선택의 결과 확인 또는 새 자료 대조가 필요합니다. \(error.localizedDescription)"
            store.status = canvasConflictStatus
        }
    }
    private func readNewConflictMaterials() async {
        guard canvasVaultBlocked, !canvasSyncBusy, !Task.isCancelled, canPresentCanvasConflict,
              !store.inkBusy, !store.vaultInputBusy else { return }
        let id = store.scene.id, address = relayAddress, token = relayToken, epoch = canvasConflictEpoch
        let request = UUID(); canvasConflictReadToken = request
        canvasSyncBusy = true
        defer { canvasSyncBusy = false; if canvasConflictReadToken == request { canvasConflictReadToken = nil } }
        do {
            let local = CanvasPacket.sha(try sceneBytes())
            let next = try await relay.vaultCanvasConflict(id:id)
            guard !Task.isCancelled, canvasConflictReadToken == request, canvasConflictEpoch == epoch,
                  canPresentCanvasConflict, store.scene.id == id, relayAddress == address, relayToken == token,
                  CanvasPacket.sha(try sceneBytes()) == local else { throw VaultBlockRecoveryError.changed }
            if let bytes = try? CanvasLocalFile.read(conflictChoiceURL()) {
                let archive = try CanvasRuntime.conflictRecoveryURL("CanvasConflictAttempt-\(UUID().uuidString.lowercased()).json")
                try CanvasLocalFile.write(bytes,to:archive)
                var prior = try JSONDecoder().decode(CanvasConflictChoice.self,from:bytes); prior.disposition = .superseded
                try CanvasLocalFile.write(JSONEncoder().encode(prior),to:conflictChoiceURL())
            }
            canvasConflictSnapshotAddress = address; canvasConflictSnapshotToken = token; canvasConflictSnapshotEpoch = epoch
            canvasConflictPending = nil; canvasConflict = next; canvasConflictLocalSHA = local
            canvasConflictStatus = "이전 요청을 보존하고 현재 자료를 다시 읽었습니다. 변경 내용을 다시 대조한 뒤 선택하세요."
        } catch {
            guard canvasConflictReadToken == request, canvasConflictEpoch == epoch,
                  store.scene.id == id, relayAddress == address, relayToken == token else { return }
            canvasConflictStatus = "새 자료 읽기 실패 · 이전 선택 요청과 차단 상태를 유지합니다. \(error.localizedDescription)"
        }
    }
    private var canvasConflictSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    Text(canvasConflictStatus).font(.footnote).foregroundStyle(.orange)
                    if !store.canApplyReconciledCanvas || proposalInputBusy {
                        Text("입력·미확정 초안·Files 저장을 마친 뒤 후보를 선택하세요. 원문 대조는 계속할 수 있습니다.").font(.footnote)
                    }
                    if let snapshot = canvasConflict {
                        Text("보존 조정 시도 \(snapshot.history.count)개 · 자료는 자동 삭제하지 않습니다.").font(.caption)
                        Text(snapshot.materials.active?.sha256 == snapshot.materials.displaced?.sha256 ?
                            "현재 원문과 외부 변경본의 바이트가 같습니다." : "현재 원문과 외부 변경본의 바이트가 다릅니다. 아래 원문과 미리보기를 대조하세요.")
                        conflictMaterial("현재 서버 원문",snapshot.materials.active)
                        conflictMaterial("저장 전 기준 원문",snapshot.materials.base)
                        conflictMaterial("보존된 외부 변경본",snapshot.materials.displaced)
                        conflictMaterial("제안본",snapshot.materials.proposal)
                        ForEach(CanvasRelay.ConflictDecision.allCases) { decision in
                            Button(canvasConflictPending == nil ? decision.title : "같은 선택 결과 확인 · " + decision.title) {
                                canvasConflictDecision = decision; canvasConflictConfirmOpen = true
                            }.frame(minHeight:44)
                                .disabled(canvasSyncBusy || !store.canApplyReconciledCanvas || proposalInputBusy || snapshot.selected(decision)?.validCanvas != true ||
                                    canvasConflictPending?.disposition == .refreshRequired ||
                                    (canvasConflictPending != nil && canvasConflictPending?.decision != decision))
                                .accessibilityIdentifier("canvasConflict-" + decision.rawValue)
                        }
                        Button("이전 요청을 보존하고 새 자료 다시 읽기") { Task { await readNewConflictMaterials() } }
                            .disabled(canvasSyncBusy)
                    }
                }.padding()
            }.navigationTitle("Obsidian 충돌 자료 비교")
                .toolbar { Button("닫기") { canvasConflictOpen = false }.disabled(canvasSyncBusy) }
        }.interactiveDismissDisabled(canvasSyncBusy)
        .alert("선택한 서버 원본으로 조정할까요?",isPresented:$canvasConflictConfirmOpen) {
            Button("이 선택으로 명시 조정") { if let decision = canvasConflictDecision { Task { await resolveCanvasConflict(decision) } } }
            Button("취소",role:.cancel) {}
        } message: {
            Text("선택한 원문을 서버에 적용하고 다시 읽어 확인합니다. 이전 iPad 입력은 별도 복구본에 보존합니다. 원본 보존 자료는 삭제하지 않으며, 도중에 입력이나 서버 상태가 바뀌면 자동으로 다시 보내지 않습니다.")
        }
    }
    @ViewBuilder private func conflictMaterial(_ title: String,_ material: CanvasRelay.ConflictMaterial?) -> some View {
        DisclosureGroup(title) {
            if let material {
                Text(material.sha256).font(.caption2).textSelection(.enabled)
                Text(material.validCanvas ? "그림·원문·원본 SHA 검증됨" : "Canvas로 열 수 없는 자료 · 원문 대조만 가능").font(.caption)
                if let encoded = material.imagePNGBase64, let data = Data(base64Encoded:encoded),
                   let source = CGImageSourceCreateWithData(data as CFData,nil),
                   let image = CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceThumbnailMaxPixelSize:1024] as CFDictionary) {
                    Image(decorative:image,scale:1).resizable().scaledToFit().frame(maxHeight:220)
                }
                ScrollView([.horizontal,.vertical]) { Text(material.markdown).font(.system(.caption,design:.monospaced)).textSelection(.enabled) }.frame(height:180)
            } else { Text("보존 자료 없음").font(.caption) }
        }
    }

    private func reconcileCanvasConflict() async {
        guard canvasVaultBlocked, !canvasSyncBusy, !store.inkBusy, !store.vaultInputBusy else { return }
        let id = store.scene.id, address = relayAddress, token = relayToken
        do {
            let localSha = CanvasPacket.sha(try sceneBytes())
            canvasSyncBusy = true
            defer { canvasSyncBusy = false }
            guard let remote = try await relay.vaultCanvas(id:id),
                  let bytes = Data(base64Encoded:remote.sceneJSONBase64),
                  CanvasPacket.sha(bytes) == remote.sceneSha256,
                  remote.noteSha256.count == 64, remote.noteSha256.allSatisfy({ "0123456789abcdef".contains($0) }),
                  canvasVaultBlocked, store.scene.id == id, relayAddress == address, relayToken == token,
                  !store.inkBusy, !store.vaultInputBusy, CanvasPacket.sha(try sceneBytes()) == localSha else { return }
            let existing = CanvasVaultCheckpoint(sceneID:id,address:address,sceneSha:syncedSceneSha,
                noteSha:canvasNoteSha,pendingSceneSha:pendingSceneSha,saveConflict:canvasSaveConflict)
            guard let accepted = existing.acceptingReadMatch(remoteSceneSha:remote.sceneSha256,
                remoteNoteSha:remote.noteSha256,localSceneSha:localSha,explicitlyConfirmed:true,remoteReconciliationRequired:remote.reconciliationRequired) else {
                store.status = "원문과 iPad 그림이 다릅니다. 입력을 보존합니다. Files 안전 내보내기와 기존 원문 편집기로 명시적으로 조정하세요."
                return
            }
            let data = try JSONEncoder().encode(accepted)
            try CanvasLocalFile.write(data,to:Self.canvasVaultCheckpointURL())
            syncedSceneSha = accepted.sceneSha; canvasNoteSha = accepted.noteSha
            pendingSceneSha = nil; canvasVaultBlocked = false; canvasSaveConflict = nil
            store.status = "사용자가 같은 원문 내용을 확인해 동기화 기준을 조정했습니다. 저장·자동 되돌리기는 보내지 않았습니다."
        } catch { store.status = "기준 조정 실패 · 원본과 미확인 입력을 유지합니다. \(error.localizedDescription)" }
    }

    private func refreshCanvasFromVault() async {
        if store.isDocumentSource { await store.refreshDocumentFromVault(relay); return }
        store.refreshFileWorkspace()
        guard store.fileWorkspaceCanSync, !store.inkHistory.usingTool, !canvasVaultBlocked, (pendingSceneSha == nil || canvasSaveConflict == .acknowledgementLost), !canvasSyncBusy, let syncedSceneSha, let canvasNoteSha,
              vaultSceneID == store.scene.id, vaultSyncAddress == relayAddress else { return }
        let id = store.scene.id, address = relayAddress, token = relayToken
        do {
            guard let remote = try await relay.vaultCanvas(id:id),
                  store.scene.id == id, relayAddress == address, relayToken == token,
                  !canvasVaultBlocked, !store.inkHistory.usingTool,
                  remote.noteSha256 != canvasNoteSha else { return }
            if remote.reconciliationRequired == true {
                canvasSaveConflict = .reconciliationRequired; canvasVaultBlocked = true
                try saveCanvasVaultCheckpoint()
                store.status = VaultBlockRecoveryError.publicationConflict.localizedDescription
                return
            }
            let localSha = CanvasPacket.sha(try sceneBytes())
            if remote.sceneSha256 == localSha {
                self.syncedSceneSha = remote.sceneSha256
                self.syncedLocalSceneSha = remote.sceneSha256 == localSha ? localSha : nil
                self.canvasNoteSha = remote.noteSha256
                pendingSceneSha = nil
                try saveCanvasVaultCheckpoint()
                return
            }
            if localSha != (syncedLocalSceneSha ?? syncedSceneSha),
               remoteCanvasIsPrefix(remote,of:store.scene,drawing:store.drawing) {
                self.syncedSceneSha = remote.sceneSha256
                self.syncedLocalSceneSha = remote.sceneSha256 == localSha ? localSha : nil
                self.canvasNoteSha = remote.noteSha256
                try saveCanvasVaultCheckpoint()
                return
            }
            guard localSha == (syncedLocalSceneSha ?? syncedSceneSha), remote.sceneSha256 != syncedSceneSha,
                  let bytes = Data(base64Encoded:remote.sceneJSONBase64) else {
                canvasVaultBlocked = true
                store.status = "Obsidian에서 그림이 바뀌었습니다. iPad 원본을 보존했습니다."
                return
            }
            let imported = try JSONDecoder().decode(CanvasScene.self,from:bytes)
            try store.importScene(imported)
            store.saveNow()
            self.syncedSceneSha = remote.sceneSha256
            self.syncedLocalSceneSha = CanvasPacket.sha(try sceneBytes())
            self.canvasNoteSha = remote.noteSha256
            pendingSceneSha = nil
            try saveCanvasVaultCheckpoint()
            store.status = "Obsidian 그림의 최신 내용을 iPad에 반영했습니다."
        } catch {
            guard store.scene.id == id, relayAddress == address, relayToken == token else { return }
            if let conflict = VaultSaveConflict.classified(error), conflict.requiresExplicitReconciliation {
                canvasSaveConflict = conflict; canvasVaultBlocked = true
                try? saveCanvasVaultCheckpoint()
                store.status = VaultBlockRecoveryError.publicationConflict.localizedDescription
            } else { store.status = "Obsidian 그림 변경 확인 대기: \(error.localizedDescription)" }
        }
    }

    private func voicePIP(in size: CGSize) -> some View {
        let origin = pipPlacement.origin(in:size)
        let cardSize = VoicePIPPlacement.cardSize(in:size)
        let drag = DragGesture(minimumDistance:8,coordinateSpace:.named("voicePIPContainer"))
            .onChanged { value in
                if pipDragOrigin == nil { pipDragOrigin = origin }
                pipPlacement.move(from:pipDragOrigin ?? origin,by:value.translation,in:size)
            }
            .onEnded { _ in pipDragOrigin = nil }
        return CurrentVoicePIP(projection:readProjection,message:projectionMessage,
                               expand:{
                                   if let card = readProjection?.availableVoiceCard {
                                       expandedCard = .voice(threadId:card.id)
                                   }
                               },drag:AnyGesture(drag))
            .frame(width:cardSize.width,height:cardSize.height)
            .contentShape(RoundedRectangle(cornerRadius:16))
            .offset(x:origin.x,y:origin.y)
    }

    private func handwritingSearchSurface(in size: CGSize) -> CGSize? {
        guard scenePhase == .active, diagramMode != .diagram,
              store.hierarchyFocusRootID == nil, !store.hierarchyOutlineVisible,
              !otherDocumentUIBusy else { return nil }
        return CGSize(width:diagramMode == .split ? max(0,(size.width - 1) / 2) : size.width,height:size.height)
    }

    private var canvas: some View {
        let groupOwner = store.groupCommandOwner
        let visible = store.cardTagVisibility
        let displayed = store.displayedScene
        let annotationFrames = displayed.annotationFrames
        return GeometryReader { _ in
            ZStack(alignment:.topLeading) {
                Color(uiColor:CanvasPalette.background)
                CanvasPaperBackground(pattern:(try? CanvasPagePaper.pattern(in:store.scene)) ?? .plain,
                    width:store.scene.width,height:store.scene.height).equatable()
                if store.hierarchyFocusRootID == nil {
                    PencilCanvas(store:store,isVisible:diagramMode != .diagram)
                        .id("ink-focus:\(store.hierarchyFocusOwner.view)")
                    if store.scene.drawingBase64.isEmpty {
                        ForEach(store.scene.strokes) { stroke in strokeView(stroke) }
                    }

                }
                ForEach(displayed.links.filter { visible.linkIDs.contains($0.id) }) { link in linkView(link,in:displayed) }
                ForEach(displayed.nodes.filter { visible.nodeIDs.contains($0.id) }) { node in
                    nodeView(node).accessibilityHidden(diagramMode == .diagram)
                }
                ForEach(store.scene.annotations.filter { visible.annotationIDs.contains($0.id) }) { note in
                    annotationView(note,frame:annotationFrames[note.id]).accessibilityHidden(diagramMode == .diagram)
                }
                if store.mode == .select, let id = store.selectedNode, visible.nodeIDs.contains(id),
                   !store.groups.contains(where:{ $0.node.id == id }),
                   let node = store.scene.nodes.first(where:{ $0.id == id }),
                   let shown = displayed.nodes.first(where:{ $0.id == id }),
                   let corner = shown.scenePoint(.init(x:shown.frame.x + shown.frame.width,y:shown.frame.y + shown.frame.height)),
                   let rotationHandle = shown.scenePoint(.init(x:shown.frame.center.x,y:shown.frame.y + shown.frame.height + 44 / store.zoom)) {
                    CanvasNodeResizeHandle(store:store,node:node,sceneID:store.scene.id)
                        .position(x:corner.x,y:corner.y)
                        .allowsHitTesting(diagramMode != .diagram)
                        .accessibilityHidden(diagramMode == .diagram)
                    CanvasNodeRotationHandle(store:store,node:node,sceneID:store.scene.id)
                        .position(x:rotationHandle.x,y:rotationHandle.y)
                        .allowsHitTesting(diagramMode != .diagram)
                        .accessibilityHidden(diagramMode == .diagram)
                }
                if store.mode == .select, let id = store.selectedLink,
                   visible.linkIDs.contains(id),
                   let link = store.scene.links.first(where:{ $0.id == id }),
                   let endpoints = store.scene.linkEndpoints(store.displayedLink(link)) {
                    ForEach(CanvasLink.Endpoint.allCases,id:\.self) { endpoint in
                        CanvasEndpointHandle(store:store,linkID:id,endpoint:endpoint)
                            .position(x:endpoint == .from ? endpoints.from.x : endpoints.to.x,
                                      y:endpoint == .from ? endpoints.from.y : endpoints.to.y)
                    }
                }
            }
            .frame(width:store.scene.width,height:store.scene.height)
            .coordinateSpace(name:"canvasScene")
            .scaleEffect(store.zoom,anchor:.topLeading)
            .offset(store.pan)
        }
        .clipped()
        .overlay(alignment:.topLeading) {
            if let id = store.hierarchyFocusRootID, let node = store.scene.nodes.first(where:{ $0.id == id }) {
                CanvasHierarchyFocusMenu(store:store)
                    .padding(8).background(.regularMaterial)
                    .accessibilityLabel("가지 초점 · \(node.text.isEmpty ? "이름 없는 카드" : node.text) · 원본 획은 전체 보기에서 표시")
            } else if !store.hierarchyFocusNotice.isEmpty {
                Text(store.hierarchyFocusNotice).padding(8).background(.regularMaterial)
            } else if let id = store.openedGroupID, let group = store.groups.first(where:{ $0.node.id == id }) {
                HStack {
                    Button("전체 지도로 돌아가기") { store.leaveGroup(owner:groupOwner) }
                    Text("하위 지도 · \(group.node.text) · 같은 원본 획 바탕").font(.caption)
                }.padding(8).background(.regularMaterial)
            } else if let error = store.groupReadError { Text(error).padding(8).background(.regularMaterial) }
        }
        .contentShape(Rectangle())
        .allowsHitTesting(!store.documentEditingBlocked)
        .background(Color(uiColor:.secondarySystemBackground))
    }

    private var diagram: some View {
        let owner = try? store.document.pageSnapshot()
        let focusOwner = store.hierarchyFocusOwner
        return VStack(alignment:.leading,spacing:8) {
            Text("같은 구조 데이터의 자동 배치 · 원본 획 위치는 유지됩니다.").font(.caption)
            Text("자유그림의 자동 의미 해석은 미지원입니다. 요소를 누르면 기존 편집기로 연결됩니다.")
                .font(.caption).foregroundStyle(.secondary)
            CanvasPeleView(scene:store.cardTagDisplayScene,selectedNode:store.selectedNode,onSelect:{ id in
                guard !store.documentEditingBlocked, owner.map(store.document.accepts) == true,
                      focusOwner == store.hierarchyFocusOwner else { return }
                store.selectedNode = id
                inspectorOpen = true
            },onError:{ if owner.map(store.document.accepts) == true && focusOwner == store.hierarchyFocusOwner { store.status = $0 } })
            .id((store.isDocumentSource ? "\(store.document.id):\(store.document.pageEpoch)" : store.scene.id.uuidString) + ":group:\(store.groupCommandOwner.view)")
        }.padding(8)
    }

    private func strokeView(_ stroke: InkStroke) -> some View {
        Path { path in
            guard stroke.style == nil else { return }
            for points in stroke.visiblePointSegments {
                guard let first = points.first else { continue }
                path.move(to:CGPoint(x:first.x,y:first.y))
                for point in points.dropFirst() {
                    path.addLine(to:CGPoint(x:point.x,y:point.y))
                }
            }
        }
        .stroke(Color(uiColor:CanvasPalette.ink),
                style:StrokeStyle(lineWidth:4,lineCap:.round,lineJoin:.round))
        .allowsHitTesting(false)
    }

    private func linkView(_ link: CanvasLink, in displayed: CanvasScene) -> some View {
        let endpoints = displayed.linkEndpoints(store.displayedLink(link))
        let line = Path { path in
            guard let endpoints else { return }
            let from = endpoints.from, to = endpoints.to
            path.move(to:CGPoint(x:from.x,y:from.y))
            path.addLine(to:CGPoint(x:to.x,y:to.y))
        }
        let arrow = Path { path in
            guard let endpoints else { return }
            let from = endpoints.from, to = endpoints.to
            let angle = atan2(to.y-from.y,to.x-from.x)
            for sign in [-1.0,1.0] {
                path.move(to:CGPoint(x:to.x,y:to.y))
                path.addLine(to:CGPoint(x:to.x-20*cos(angle+sign*0.45),
                                        y:to.y-20*sin(angle+sign*0.45)))
            }
        }
        return ZStack {
            line.stroke(Color(uiColor:CanvasPalette.link),style:StrokeStyle(
                lineWidth:store.selectedLink == link.id ? 5 : 3,lineCap:.round))
            arrow.stroke(Color(uiColor:CanvasPalette.link),style:StrokeStyle(lineWidth:3,lineCap:.round))
        }
        .contentShape(line.strokedPath(StrokeStyle(lineWidth:24 / store.zoom,lineCap:.round)))
        .onTapGesture { store.selectLink(link.id) }
        .allowsHitTesting(store.mode == .select)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(CanvasGroup.accessibilityLabel(link,in:store.scene))
        .accessibilityValue(store.selectedLink == link.id ? "선택됨. 시작점과 끝점을 끌어 연결 위치 변경" : "선택 안 됨")
        .accessibilityIdentifier("canvasLink-\(link.id.uuidString)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { store.selectLink(link.id) }
    }

    private func nodeView(_ node: CanvasNode) -> some View {
        NodeTile(node:node,store:store)
            .position(x:node.frame.center.x,y:node.frame.center.y)
            .allowsHitTesting(store.mode == .select)
    }

    private func annotationView(_ note: CanvasAnnotation, frame: CanvasRect?) -> some View {
        Group {
            if let frame {
                Text(note.text).font(.callout).foregroundStyle(.black).lineLimit(3)
                    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).padding(8)
                    .frame(width:frame.width,height:frame.height).clipped()
                    .background(.yellow.opacity(0.9),in:RoundedRectangle(cornerRadius:8))
                    .position(x:frame.center.x,y:frame.center.y)
            }
        }.allowsHitTesting(false)
    }

    private var inspector: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("구조 데이터").font(.headline)
            Text("획 \(store.scene.strokes.count) · 요소 \(store.scene.nodes.count) · 연결 \(store.scene.links.count)")
            Text("장면 \(store.scene.id.uuidString.prefix(8)) · 수정 \(store.scene.revision)")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            if let id = store.selectedNode,
               let node = store.scene.nodes.first(where:{$0.id == id}) {
                Text(node.kind == .box ? "선택한 상자" : node.kind == .ellipse ? "선택한 타원" : node.kind == .line ? "선택한 직선" : "선택한 메모")
                Text(node.confidence == .proposal ? "확인 전 제안" : "확정된 요소")
                    .foregroundStyle(node.confidence == .proposal ? .orange : .green)
                TextField("내용",text:Binding(get:{node.text},set:{ _ in }))
                    .disabled(true)
                Button(store.commentSession == nil ? "카드 댓글 추가·수정" : "카드 댓글 입력 계속") {
                    pendingCommentEdit = store.beginCommentEdit()
                    if pendingCommentEdit != nil { inspectorOpen = false }
                }.frame(minHeight:44).accessibilityIdentifier("canvasEditComment")
                Text("출처 획 \(node.sourceStrokeIds.count)개")
                let parentLink = store.scene.links.first(where:{ $0.kind == .parentChild && $0.to == id })
                if let parent = store.scene.nodes.first(where:{ $0.id == parentLink?.from }) {
                    Text("상위 요소 · \(parent.text.isEmpty ? "이름 없는 요소" : parent.text)")
                        .accessibilityIdentifier("canvasHierarchyParent")
                    Button("상위 연결 해제") { store.unlinkFromParent() }.frame(minHeight:44)
                }
                let childIDs = Set(store.scene.links.filter { $0.kind == .parentChild && $0.from == id }.map(\.to))
                let children = store.scene.nodes.filter { childIDs.contains($0.id) }
                Text("하위 요소 \(children.count)개").accessibilityIdentifier("canvasHierarchyChildren")
                foldButton
                ForEach(children) { child in
                    let owner = store.hierarchyFocusOwner
                    Button("\(child.text.isEmpty ? "이름 없는 요소" : child.text) · 이 가지로 초점") {
                        _ = store.focusHierarchy(child.id,owner:owner)
                    }.font(.caption).frame(minHeight:44).disabled(!store.canFocusHierarchy(child.id))
                }
                if let reference = node.vaultNote {
                    Text(reference.cacheTruncated == true ? "원본 일부 미리보기 · \(reference.path)" :
                        "저장된 원본의 표시 캐시 · \(reference.path)").font(.caption)
                    if let id = reference.blockID { Text("블록 ^\(id)").font(.caption).textSelection(.enabled) }
                    Text(reference.sourceStateLabel).font(.caption)
                    Button("원본 노트 편집") {
                        inspectorOpen = false
                        Task {
                            await openVaultNote(reference.path,nodeID:id)
                            vaultOpen = true
                        }
                    }.frame(minHeight:44)
                } else {
                    Button("내용 수정") {
                        pendingNodeEdit = (sceneID:store.scene.id,node:node)
                        inspectorOpen = false
                    }
                }
            } else {
                Text("요소를 탭하면 텍스트와 출처를 볼 수 있습니다.").foregroundStyle(.secondary)
            }
            Divider()
            Text("주석 \(store.scene.annotations.count)개")
            ForEach(store.scene.annotations.filter {
                $0.nodeId == nil || store.scene.visibility.annotationIDs.contains($0.id)
            }) { note in
                if CanvasPagePaper.isMetadata(note) {
                    Text("용지: " + ((try? CanvasPagePaper.pattern(in:store.scene))?.label ?? "설정 확인 필요")).font(.body)
                } else {
                    let author = note.author.utf8.elementsEqual(CanvasCardTags.author.utf8) ? "카드 태그" : CanvasGroup.displayAuthor(note)
                    Text("\(author): \(note.text)").font(.body).textSelection(.enabled)
                }
            }
            if let voice = store.displayedVoice {
                Text("현재 음성 대화 \(voice.threadId.uuidString)").font(.caption)
                Text("세션 \(voice.sessionId)").font(.caption)
            } else {
                Text("열린 음성 세션 미확인").font(.caption)
            }
            if let pending = store.outbox.unresolved {
                Text("미확인 패킷 \(pending.id.uuidString.prefix(8))").font(.caption)
                Button("접수 영수증 확인") { Task { await reconcile(pending) } }
                    .disabled(store.sendBusy)
            }
            if let packet = store.packet {
                Text("전송 \(packet.packetId.uuidString.prefix(8))")
                    .font(.caption)
                Text(packet.state.rawValue).font(.caption).foregroundStyle(.secondary)
                Button("주석 다시 확인") { Task { await refreshRevision() } }
            }
        }
        .padding(16).frame(maxWidth:.infinity,alignment:.topLeading)
        .background(Color(uiColor:.secondarySystemBackground))
    }

    private var commentSheet: some View {
        let sessionID = store.commentSession?.id
        return NavigationStack {
            Form {
                Text("선택한 카드의 사용자 댓글입니다. 손글씨나 키보드로 입력하세요. 닫아도 저장 전 입력은 이 편집기에 남습니다.")
                VaultMarkdownEditor(text:Binding(get:{ store.commentSession?.id == sessionID ? store.commentText : "" },
                    set:{ if store.commentSession?.id == sessionID { store.commentText = $0 } }),selection:$commentSelection,
                    identifier:"canvasCommentTextEditor",label:"카드 댓글 편집기",
                    inputBusy:Binding(get:{ store.commentInputBusy },
                        set:{ if store.commentSession?.id == sessionID { store.commentInputBusy = $0 } }),
                    editSession:{ store.commentSession?.id })
                    .id(sessionID).frame(minHeight:240)
                if !store.commentIsCurrent {
                    Text("요소나 장면이 바뀌었습니다. 초안을 복사해 보관하거나 버린 뒤 원하는 카드를 선택해 다시 편집하세요. 기존 댓글은 덮어쓰지 않습니다.")
                        .foregroundStyle(.orange)
                }
                Button("초안 전체 복사") {
                    guard store.commentSession?.id == sessionID else { return }
                    UIPasteboard.general.string = store.commentText
                }.disabled(store.commentInputBusy)
                    .accessibilityIdentifier("canvasCopyCommentDraft")
                Button("초안 버리기",role:.destructive) {
                    guard !store.commentInputBusy, store.commentSession?.id == sessionID else { return }
                    commentDiscardSession = sessionID
                }.disabled(store.commentInputBusy)
                    .accessibilityIdentifier("canvasDiscardCommentDraft")
                Text(store.status).font(.footnote)
            }
            .navigationTitle("카드 댓글")
            .toolbar {
                ToolbarItem(placement:.confirmationAction) {
                    Button("저장") {
                        if let sessionID, store.confirmComment(sessionID:sessionID) {
                            commentEditorOpen = false
                        }
                    }.disabled(!store.commentIsCurrent || store.commentInputBusy)
                }
                ToolbarItem(placement:.cancellationAction) {
                    Button("나중에") {
                        guard !store.commentInputBusy, store.commentSession?.id == sessionID else { return }
                        commentEditorOpen = false
                    }.disabled(store.commentInputBusy)
                }
            }
        }
        .interactiveDismissDisabled(store.commentInputBusy)
        .alert("댓글 초안을 버릴까요?",isPresented:Binding(
            get:{ commentDiscardSession != nil },
            set:{ if !$0 { commentDiscardSession = nil } }),presenting:commentDiscardSession) { id in
            Button("초안 버리기",role:.destructive) {
                if store.discardComment(sessionID:id) { commentEditorOpen = false }
            }.disabled(store.commentInputBusy)
            Button("계속 편집",role:.cancel) { }
        } message: { _ in
            Text("저장 전 입력은 복구할 수 없습니다. 필요하면 취소하고 초안을 먼저 복사하세요. 저장된 댓글은 바뀌지 않습니다.")
        }
    }

    private var inkMathSheet: some View {
        NavigationStack {
            Form {
                if let proposal = store.inkMathProposal {
                    CanvasInkMathOriginalPreview(drawing:proposal.original).frame(height:180)
                    Text("원문 인식 후보: \(proposal.recognizedText ?? "없음 · 직접 교정이 필요합니다")")
                    Text("원본을 보며 식만 입력하세요. 예: (1+2)÷2. Apple Pencil 손글씨 입력이나 키보드로 교정할 수 있습니다.")
                    VaultMarkdownEditor(text:$store.inkMathDraft,selection:$mathSelection,
                        identifier:"canvasInkMathEditor",label:"수식 교정 편집기",
                        inputBusy:$store.inkMathInputBusy,editSession:{ store.inkMathProposal?.id })
                        .id(proposal.id).frame(minHeight:180)
                    if let calculation = try? CanvasInkMathProposal.calculate(store.inkMathDraft) {
                        Text("계산 미리보기: \(calculation.expression) = \(calculation.result)")
                            .accessibilityIdentifier("canvasInkMathResult")
                    } else {
                        Text(inkMathFailure).foregroundStyle(.orange)
                    }
                    if !store.inkMathIsCurrent { Text("원본이나 선택이 바뀌었습니다. 초안은 유지하며 확정하지 않습니다.").foregroundStyle(.red) }
                    Text(store.status)
                }
            }
            .navigationTitle("수식 교정과 계산 확인")
            .toolbar {
                ToolbarItem(placement:.confirmationAction) {
                    Button("원본을 보존하고 확정") { _ = store.confirmInkMath() }
                        .disabled(!store.inkMathIsCurrent || store.inkMathInputBusy || (try? CanvasInkMathProposal.calculate(store.inkMathDraft)) == nil)
                        .accessibilityIdentifier("canvasConfirmInkMath")
                }
                ToolbarItem(placement:.cancellationAction) {
                    Button("취소") { store.cancelInkMath() }.disabled(store.inkMathInputBusy)
                }
            }
        }.interactiveDismissDisabled(store.inkMathInputBusy)
         .onAppear { mathSelection = NSRange(location:0,length:0) }
    }
    private var inkMathFailure: String {
        do { _ = try CanvasInkMathProposal.calculate(store.inkMathDraft); return "" }
        catch { return error.localizedDescription }
    }

    private var proposalSheet: some View {
        NavigationStack {
            Form {
                Text("손글씨로 입력하거나 글자를 선택해 ‘선택 글자 교정’에서 바꿀 글자를 입력하고 적용하세요. ‘펜 교정’을 켜면 지그재그는 삭제, 위로 긋기는 같은 줄의 공백 합치기, 아래로 긋기는 나누기입니다. 원본 획과 출처는 유지됩니다.")
                VaultMarkdownEditor(text:$store.proposalText,selection:$proposalSelection,
                                    identifier:"canvasNodeTextEditor",label:"요소 글자 편집기",
                                    inputBusy:$proposalInputBusy,
                                    editSession:{ store.proposalInputSessionID })
                    .id(store.proposalInputSessionID)
                    .frame(minHeight:240)
                if !store.proposalIsCurrent {
                    Text("다른 곳에서 요소나 장면이 바뀌었습니다. 입력은 유지하며 덮어쓰지 않습니다. 닫고 최신 요소를 다시 열어 주세요.")
                        .foregroundStyle(.orange)
                }
            }
            .navigationTitle("구조 요소 확인")
            .toolbar {
                ToolbarItem(placement:.confirmationAction) {
                    Button("확정") { store.confirmProposal() }
                        .disabled(!store.proposalIsCurrent || proposalInputBusy)
                }
                ToolbarItem(placement:.cancellationAction) {
                    Button("나중에") { store.proposedNode = nil }
                }
            }
        }
        .onAppear {
            proposalSelection = NSRange(location:0,length:0)
            proposalInputBusy = false
        }
        .onChange(of:store.proposedNode) { _,_ in
            proposalSelection = NSRange(location:0,length:0)
            proposalInputBusy = false
        }
        .onDisappear { proposalInputBusy = false }
    }

    private var dictationSheet: some View {
        NavigationStack {
            Form {
                Text("iPad 마이크로 설명을 받아씁니다. 문구를 확인해 캔버스에 저장하기 전까지 그림이나 대화로 전송되지 않습니다.")
                    .font(.footnote)
                Text(dictation.status).font(.footnote).foregroundStyle(.secondary)
                TextEditor(text:$dictation.draft)
                    .frame(minHeight:150)
                    .accessibilityIdentifier("canvasDictationDraft")
                Button(dictation.isListening ? "받아쓰기 멈추기" : "받아쓰기 시작하기",
                       systemImage:dictation.isListening ? "stop.fill" : "mic.fill") {
                    if dictation.isListening { dictation.stop() }
                    else { Task { await dictation.start() } }
                }
                .disabled(dictation.isStarting || dictation.isFinalizing)
            }
            .navigationTitle("음성 설명")
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("취소") { dictation.cancel(); dictationOpen = false }
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button("캔버스에 저장") {
                        dictation.stop()
                        store.addSpokenNote(dictation.draft)
                        dictationOpen = false
                    }
                    .disabled(dictation.isStarting || dictation.isListening || dictation.isFinalizing ||
                              dictation.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var connectionSheet: some View {
        NavigationStack {
            Form {
                TextField("Mac 수신 주소",text:$relayAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("일회용 연결 토큰",text:$relayToken)
                Text("그림은 Mac의 고정 수신함으로 보냅니다. 음성 대화가 없어도 같은 곳에서 받습니다. 접수 결과가 불명확하면 같은 패킷의 영수증만 조회합니다.")
            }
            .navigationTitle("Mac 연결")
            .toolbar { ToolbarItem(placement:.confirmationAction) {
                Button("닫기") { connectionOpen = false }
            }}
        }
    }

    @MainActor
    private func send() async {
        guard !store.isDocumentSource else { store.status = "여러 페이지 문서는 전체 문서 동기화를 사용하세요. 한 장 패킷으로 보내지 않습니다."; return }
        guard !store.sendBusy else { return }
        store.sendBusy = true
        defer { store.sendBusy = false }
        let frozen = store.scene
        let connection = relay
        let address = relayAddress
        do {
            if let pending = try store.unresolvedPacket() {
                await reconcile(pending)
                return
            }
            guard let image = await SceneRenderer.png(scene:frozen) else {
                throw CanvasSendError.invalidPacket
            }
            let target = try await connection.inboxTarget()
            let session = try target.session()
            let targetMode = target.targetMode
            if let existing = try store.existingPacket(for:frozen,session:session) {
                await reconcile(existing)
                return
            }
            let readiness = try await connection.deliveryReadiness(threadId:session.threadId,
                targetMode:targetMode)
            guard readiness.available else {
                store.status = "전송 대기 · 고정 수신 대화 연결 미준비. 그림은 캔버스에 남아 있습니다."
                return
            }
            let packet = try store.preparePacket(scene:frozen,imagePNG:image,session:session,
                targetMode:targetMode,relayAddress:address)
            try store.beginSubmission(packet.packetId)
            do {
                try store.acceptReceipt(await connection.send(packet))
            } catch {
                if let entry = store.outbox.entries.first(where: { $0.id == packet.packetId }) {
                    await reconcile(entry)
                }
            }
        } catch { store.status = "전송 중단: \(error.localizedDescription)" }
    }

    @MainActor
    private func reconcile(_ entry: CanvasOutboxEntry) async {
        guard entry.relayAddress == relayAddress else {
            store.status = "원래 Mac 수신 주소에서 패킷 영수증을 확인하세요. 재전송하지 않았습니다."
            return
        }
        do {
            try store.acceptReceipt(await relay.receipt(for:entry.id))
        } catch {
            store.status = "접수 결과 미확인 · \(entry.id.uuidString.prefix(8)) · 영수증 조회 실패. 재전송하지 않습니다."
        }
    }

    @MainActor
    private func checkConnection() async {
        guard !relayToken.isEmpty else { return }
        do {
            _ = try await relay.inboxTarget().session()
            store.displayedVoice = try? await relay.projection().activeVoiceSession
            if let pending = store.outbox.unresolved { await reconcile(pending) }
            else {
                store.status = "Mac 그림 수신함 연결됨"
            }
        } catch {
            store.displayedVoice = nil
            store.status = "연결 대기 · 칠판과 미확인 전송은 기기에 보존됩니다."
        }
    }

    private func refreshRevision() async {
        guard !store.isDocumentSource else { store.status = "문서 수정은 전체 문서 API에서만 받습니다."; return }
        guard let packet = store.packet else { return }
        do {
            if let revision = try await relay.revision(for:packet.packetId) {
                store.applyAgentRevision(revision)
            } else { store.status = "에이전트 주석을 기다리고 있습니다." }
        } catch let error as CanvasPenSettingsError {
            store.status = "\(error.rawValue) · \(error.localizedDescription)"
        } catch { store.status = "주석 확인 실패: \(error.localizedDescription)" }
    }
}

private struct CanvasNodeRotationHandle: View {
    @ObservedObject var store: CanvasStore
    let node: CanvasNode
    let sceneID: UUID
    @State private var dragOwner: UUID?
    @GestureState private var gestureActive = false

    private var degrees: Double {
        store.displayedScene.nodes.first(where:{ $0.id == node.id })?.rotationDegrees ?? 0
    }

    var body: some View {
        Image(systemName:"arrow.clockwise")
            .font(.system(size:16 / store.zoom,weight:.bold))
            .foregroundStyle(Color(uiColor:CanvasPalette.link))
            .frame(width:24 / store.zoom,height:24 / store.zoom)
            .background(Color(uiColor:CanvasPalette.background),in:Circle())
            .frame(width:44 / store.zoom,height:44 / store.zoom)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0,coordinateSpace:.named("canvasScene"))
                .updating($gestureActive) { _, active, _ in active = true }
                .onChanged { value in
                    if dragOwner == nil {
                        let owner = UUID()
                        dragOwner = owner
                        store.beginNodeRotation(node,sceneID:sceneID,owner:owner)
                    }
                    guard let owner = dragOwner else { return }
                    store.updateNodeRotation(owner:owner,
                        from:.init(x:value.startLocation.x,y:value.startLocation.y),
                        to:.init(x:value.location.x,y:value.location.y))
                }.onEnded { value in
                    guard let owner = dragOwner else { return }
                    defer { dragOwner = nil }
                    guard store.updateNodeRotation(owner:owner,
                        from:.init(x:value.startLocation.x,y:value.startLocation.y),
                        to:.init(x:value.location.x,y:value.location.y)) else {
                        store.cancelNodeRotation(owner:owner)
                        return
                    }
                    store.finishNodeRotation(owner:owner)
                })
            .onChange(of:gestureActive) { _, active in
                if !active, let owner = dragOwner {
                    store.cancelNodeRotation(owner:owner)
                    dragOwner = nil
                }
            }
            .onDisappear {
                if let owner = dragOwner { store.cancelNodeRotation(owner:owner) }
                dragOwner = nil
            }
            .accessibilityLabel("선택한 요소 회전")
            .accessibilityHint("손잡이를 요소 중심 둘레로 끌어 회전합니다.")
            .accessibilityValue(Text("회전 \(degrees,specifier:"%.0f")도"))
            .accessibilityAction(named:Text("시계 방향으로 15도 회전")) {
                store.rotateNode(node,sceneID:sceneID,to:(node.rotationDegrees ?? 0) + 15)
            }
            .accessibilityAction(named:Text("반시계 방향으로 15도 회전")) {
                store.rotateNode(node,sceneID:sceneID,to:(node.rotationDegrees ?? 0) - 15)
            }
            .accessibilityAction(named:Text("회전 원위치")) {
                store.rotateNode(node,sceneID:sceneID,to:0)
            }
            .accessibilityIdentifier("canvasNodeRotate-\(node.id.uuidString)")
    }
}

private struct CanvasNodeResizeHandle: View {
    @ObservedObject var store: CanvasStore
    let node: CanvasNode
    let sceneID: UUID
    @State private var dragOwner: UUID?
    @GestureState private var gestureActive = false

    var body: some View {
        Image(systemName:"arrow.up.left.and.arrow.down.right")
            .font(.system(size:16 / store.zoom,weight:.bold))
            .foregroundStyle(Color(uiColor:CanvasPalette.link))
            .frame(width:24 / store.zoom,height:24 / store.zoom)
            .background(Color(uiColor:CanvasPalette.background),in:RoundedRectangle(cornerRadius:4 / store.zoom))
            .frame(width:44 / store.zoom,height:44 / store.zoom)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0,coordinateSpace:.named("canvasScene"))
                .updating($gestureActive) { _, active, _ in active = true }
                .onChanged { value in
                    if dragOwner == nil {
                        let owner = UUID()
                        dragOwner = owner
                        store.beginNodeResize(node,sceneID:sceneID,owner:owner)
                    }
                    guard let owner = dragOwner else { return }
                    store.updateNodeResize(owner:owner,translation:CanvasPoint(
                        x:value.translation.width,y:value.translation.height))
                }.onEnded { value in
                    guard let owner = dragOwner else { return }
                    defer { dragOwner = nil }
                    guard store.updateNodeResize(owner:owner,translation:CanvasPoint(
                        x:value.translation.width,y:value.translation.height)) else {
                        store.cancelNodeResize(owner:owner)
                        return
                    }
                    store.finishNodeResize(owner:owner)
                })
            .onChange(of:gestureActive) { _, active in
                if !active, let owner = dragOwner {
                    store.cancelNodeResize(owner:owner)
                    dragOwner = nil
                }
            }
            .onDisappear {
                if let owner = dragOwner { store.cancelNodeResize(owner:owner) }
                dragOwner = nil
            }
            .accessibilityLabel("선택한 요소 크기 조절")
            .accessibilityHint("우하단 손잡이를 Pencil이나 손가락으로 끌어 너비와 높이를 바꿉니다.")
            .accessibilityValue(Text("너비 \(node.frame.width,specifier:"%.0f"), 높이 \(node.frame.height,specifier:"%.0f")"))
            .accessibilityAction(named:Text("너비 늘리기")) {
                store.adjustNodeSize(node,sceneID:sceneID,by:.init(x:20,y:0))
            }
            .accessibilityAction(named:Text("너비 줄이기")) {
                store.adjustNodeSize(node,sceneID:sceneID,by:.init(x:-20,y:0))
            }
            .accessibilityAction(named:Text("높이 늘리기")) {
                store.adjustNodeSize(node,sceneID:sceneID,by:.init(x:0,y:20))
            }
            .accessibilityAction(named:Text("높이 줄이기")) {
                store.adjustNodeSize(node,sceneID:sceneID,by:.init(x:0,y:-20))
            }
            .accessibilityIdentifier("canvasNodeResize-\(node.id.uuidString)")
    }
}

private struct CanvasHierarchyPresentationPicker: View {
    @ObservedObject var store: CanvasStore
    var body: some View {
        let owner = store.hierarchyFocusOwner
        HStack {
            Button("지도 보기",systemImage:"point.3.connected.trianglepath.dotted") {
                _ = store.setHierarchyOutlineVisible(false,owner:owner)
            }.disabled(!store.hierarchyOutlineVisible || !store.hierarchyViewInputAllowed)
            Button("개요 보기",systemImage:"list.bullet.indent") {
                _ = store.setHierarchyOutlineVisible(true,owner:owner)
            }.disabled(store.hierarchyOutlineVisible || !store.hierarchyViewInputAllowed)
            Text(store.hierarchyOutlineVisible ? "같은 카드의 개요" : "같은 카드의 지도").font(.caption)
        }.buttonStyle(.bordered).controlSize(.large)
            .accessibilityIdentifier("canvasHierarchyPresentation")
    }
}

private struct CanvasHierarchyOutlineView: View {
    @ObservedObject var store: CanvasStore
    var body: some View {
        let owner = store.hierarchyFocusOwner
        VStack(alignment:.leading,spacing:8) {
            Text("개요 · 현재 초점·태그·열린 그룹 범위").font(.headline)
            if !store.hierarchyPresentationNotice.isEmpty { Text(store.hierarchyPresentationNotice).font(.footnote) }
            if let error = store.hierarchyOutlineError {
                Text(error)
                Button("원문을 유지하고 지도 보기로 돌아가기") { _ = store.setHierarchyOutlineVisible(false,owner:owner) }
                    .frame(minHeight:44).disabled(!store.hierarchyViewInputAllowed)
            } else {
                if store.hierarchyOutlineRows.isEmpty { Text("현재 범위에 표시할 카드가 없습니다. 원문과 잉크는 지도에 보존됩니다.").font(.footnote) }
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:4) {
                        ForEach(store.hierarchyOutlineRows) { row in
                            if let node = store.scene.nodes.first(where:{ $0.id == row.id }) {
                                HStack(spacing:6) {
                                    if row.canFold {
                                        Button { _ = store.toggleHierarchyOutlineRow(row.id,owner:owner) } label: {
                                            Image(systemName:row.collapsed ? "chevron.right" : "chevron.down").frame(width:44,height:44)
                                        }.accessibilityLabel((row.isGroup ? "그룹" : "하위 요소") + (row.collapsed ? " 펼치기" : " 접기"))
                                    } else { Color.clear.frame(width:44,height:44).accessibilityHidden(true) }
                                    Button { _ = store.selectHierarchyOutlineRow(row.id,owner:owner) } label: {
                                        VStack(alignment:.leading) {
                                            if row.isGroup { Text("그룹 · 기존 순서").font(.caption).foregroundStyle(.secondary) }
                                            Text(node.text.isEmpty ? "이름 없는 요소" : node.text).lineLimit(2)
                                            if let reference = node.vaultNote { Text(reference.path).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                        }.frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                                    }.accessibilityAddTraits(store.selectedNode == row.id ? .isSelected : [])
                                }
                                .padding(.leading,CGFloat(min(row.depth,12))*18)
                                .padding(.trailing,8)
                                .background(store.selectedNode == row.id ? Color.accentColor.opacity(0.12) : Color.clear)
                                .accessibilityValue("계층 \(row.depth), " + (row.collapsed ? "접힘" : "펼침"))
                                .accessibilityIdentifier("canvasOutlineRow-\(row.id.uuidString.lowercased())")
                                .disabled(!store.hierarchyViewInputAllowed)
                            }
                        }
                    }
                }
                Text("보기와 선택은 같은 카드 ID를 사용합니다. 접기·펼치기만 기존 원문의 접힘 상태와 Undo에 기록됩니다. 자유 잉크는 지도 보기에서 표시합니다.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.padding().frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    }
}

private struct CanvasHierarchyFocusMenu: View {
    @ObservedObject var store: CanvasStore
    var body: some View {
        let owner = store.hierarchyFocusOwner
        let name = store.hierarchyFocusRootID.flatMap { root in store.scene.nodes.first { $0.id == root }?.text }
        Menu(name.map { "가지 초점 · " + ($0.isEmpty ? "이름 없는 카드" : $0) } ?? "가지 초점 · 전체") {
            if let id = store.selectedNode {
                Button("선택 카드와 자손만 보기") { _ = store.focusHierarchy(id,owner:owner) }
                    .disabled(!store.canFocusHierarchy(id))
            }
            Button("상위 가지로 초점") { _ = store.focusHierarchyParent(owner:owner) }
                .disabled(store.hierarchyFocusRootID == nil || !store.hierarchyFocusInputAllowed)
            Button("전체 가지 보기로 돌아가기") { _ = store.leaveHierarchyFocus(owner:owner) }
                .disabled((store.hierarchyFocusRootID == nil && store.hierarchyFocusNotice.isEmpty) || !store.hierarchyFocusInputAllowed)
            Text("보기 범위만 바뀝니다. 숨은 원문·연결·주석·원본 획은 저장과 AI 전달에 그대로 포함됩니다.")
        }
        .accessibilityIdentifier("canvasHierarchyFocusMenu")
    }
}

private struct CanvasEndpointHandle: View {
    @ObservedObject var store: CanvasStore
    let linkID: UUID
    let endpoint: CanvasLink.Endpoint
    @State private var dragOwner: UUID?
    @GestureState private var gestureActive = false

    var body: some View {
        Circle().fill(Color(uiColor:CanvasPalette.background))
            .overlay(Circle().stroke(Color(uiColor:CanvasPalette.link),lineWidth:3 / store.zoom))
            .frame(width:20 / store.zoom,height:20 / store.zoom)
            .frame(width:44 / store.zoom,height:44 / store.zoom)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0,coordinateSpace:.named("canvasScene"))
                .updating($gestureActive) { _, active, _ in active = true }
                .onChanged { value in
                    if dragOwner == nil {
                        let owner = UUID()
                        dragOwner = owner
                        store.beginEndpointDrag(endpoint,linkID:linkID,owner:owner)
                    }
                    guard let owner = dragOwner else { return }
                    store.updateEndpointDrag(owner:owner,to:CanvasPoint(x:value.location.x,y:value.location.y))
                }.onEnded { value in
                    guard let owner = dragOwner else { return }
                    defer { dragOwner = nil }
                    guard store.updateEndpointDrag(owner:owner,to:CanvasPoint(x:value.location.x,y:value.location.y)) else {
                        store.cancelEndpointDrag(owner:owner)
                        return
                    }
                    store.finishEndpointDrag(owner:owner)
                })
            .onChange(of:gestureActive) { _, active in
                if !active, let owner = dragOwner {
                    store.cancelEndpointDrag(owner:owner)
                    dragOwner = nil
                }
            }
            .onDisappear {
                if let owner = dragOwner { store.cancelEndpointDrag(owner:owner) }
                dragOwner = nil
            }
            .accessibilityLabel(endpoint == .from ? "연결선 시작점" : "연결선 끝점")
            .accessibilityHint("끌어서 이 요소 경계의 연결 위치를 바꿉니다.")
            .accessibilityIdentifier("canvasLinkEndpoint-\(endpoint.rawValue)-\(linkID.uuidString)")
    }
}

// Small Store UI adapter around the module's native view; no second EPUB parser/reader.
private struct VaultEPUBConflictControls: View {
    @ObservedObject var store: CanvasStore
    let onCompare: () -> Void
    let onResolve: (CanvasRelay.ConflictDecision) -> Void
    let onAdopt: () -> Void
    private var busy: Bool { store.epubBusy || store.vaultSaving || store.vaultLoading }
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Button("EPUB 발췌 충돌 원문 비교") { onCompare() }
                .frame(minHeight:44).disabled(busy)
            if let choice = store.epubConflictChoice, !choice.closed {
                ScrollView {
                    VStack(alignment:.leading,spacing:10) {
                        Text("보존된 발췌 의도\n" + choice.original.draft).textSelection(.enabled)
                        ForEach(["현재","기준","외부","제안"],id:\.self) { label in
                            let material = label == "현재" ? choice.conflict.materials.active : label == "기준" ? choice.conflict.materials.base : label == "외부" ? choice.conflict.materials.displaced : choice.conflict.materials.proposal
                            Text(label + "\n" + (material?.markdown ?? "보존된 UTF-8 후보가 없습니다.")).textSelection(.enabled)
                        }
                        Button("현재 원문 유지 · 이전 발췌 의도 보존") { onResolve(.keepCurrent) }
                            .disabled(busy || !matches(choice.conflict.materials.active,original:choice.original))
                        Button("보존된 외부 원문 복원 · 이전 발췌 의도 보존") { onResolve(.useDisplaced) }
                            .disabled(busy || !matches(choice.conflict.materials.displaced,original:choice.original))
                        Text("동일 발췌 ID와 원문 출처가 검증되는 후보만 선택할 수 있습니다. 선택 뒤 저장 결과 확인으로 카드를 연결합니다.")
                            .font(.footnote)
                    }.padding()
                }.frame(maxHeight:320)
            }
            if let choice = store.epubCurrentChoice, !choice.closed {
                ScrollView {
                    VStack(alignment:.leading,spacing:10) {
                        Text("보존된 발췌 의도\n" + choice.original.draft).textSelection(.enabled)
                        Text("현재 원문\n" + choice.current.text).textSelection(.enabled)
                        Button("현재 원문 채택 · 이전 발췌 의도 보존") { onAdopt() }
                            .frame(minHeight:44).disabled(busy)
                    }.padding()
                }.frame(maxHeight:320)
            }
        }.padding(.horizontal)
    }
    private func matches(_ material: CanvasRelay.NoteConflictMaterial?, original: VaultPDFCreateRecovery) -> Bool {
        guard let material, material.validNote, let text = material.markdown else { return false }
        do {
            try original.requireMatchingEPUBNote(.init(path:original.path,text:text,sha256:material.sha256,modifiedAt:""))
            return true
        } catch { return false }
    }
}
private struct VaultEPUBStoreText: UIViewRepresentable {
    let reader: VaultEPUBReader
    func makeUIView(context: Context) -> UITextView { reader.view }
    func updateUIView(_ view: UITextView, context: Context) {}
}
private struct VaultEPUBStoreReader: View {
    @ObservedObject var reader: VaultEPUBReader
    let canAct: Bool
    let searchIsCurrent: @MainActor () -> Bool
    let capture: () -> Void
    var body: some View {
        VStack {
            HStack {
                Menu("목차·장") {
                    ForEach(reader.book.toc) { entry in
                        Button(entry.title) { edit { try reader.openChapter(entry.chapter,fragment:entry.fragment) } }
                    }
                    ForEach(reader.book.chapters.indices,id:\.self) { i in
                        Button("장 \(i+1)") { edit { try reader.openChapter(i) } }
                    }
                }
                Button("글꼴 축소") { edit { try reader.setFontSize(max(10,reader.fontSize-2)) } }
                Button("글꼴 확대") { edit { try reader.setFontSize(min(48,reader.fontSize+2)) } }
                Button("선택 텍스트를 EPUB 발췌 노트로 저장") { capture() }
            }.disabled(!canAct).buttonStyle(.bordered).controlSize(.large)
            VaultEPUBSearchControls(reader:reader,isCurrent:searchIsCurrent)
            VaultEPUBStoreText(reader:reader).frame(maxWidth:.infinity,maxHeight:.infinity)
                .accessibilityLabel("EPUB 원문 텍스트 · 읽기 전용")
            Text(reader.status).font(.footnote)
            Text("장 \(reader.chapterIndex+1)/\(reader.book.chapters.count) · 원문 SHA \(reader.book.snapshot.sha256)")
                .font(.caption).textSelection(.enabled)
        }.padding()
    }
    private func edit(_ action: () throws -> Void) {
        do { try action() } catch { reader.status = error.localizedDescription }
    }
}

// Observe the Reader itself so a metadata edit persists even before another Store publish.
private struct VaultPDFViewEditingControls: View {
    @ObservedObject var store: CanvasStore
    @ObservedObject var reader: VaultPDFReader
    let onSave: (VaultPDFViewState.SaveRequest) -> Void
    let onReload: () -> Void
    var body: some View {
        VaultPDFViewStateControls(reader:reader,base:store.pdfViewBase,
            canEdit:store.pdfViewCanEdit,canPersist:store.pdfViewCanPersist,onSave:onSave,onReload:onReload)
            .onChange(of:reader.viewState) { _,_ in _ = store.preservePDFViewDraft(reader) }
    }
}

private struct VaultPDFFields: View {
    @ObservedObject var store: CanvasStore
    let session: CanvasStore.VaultPDFEditSession
    @State private var titleSelection = NSRange(location:0,length:0)
    @State private var memoSelection = NSRange(location:0,length:0)
    @State private var titleBusy = false
    @State private var memoBusy = false

    private func inputBusy(_ field: VaultPDFCard.Field) -> Binding<Bool> {
        Binding(get:{ field == .title ? titleBusy : memoBusy },set:{ busy in
            guard store.vaultPDFEditIsCurrent(session) else { return }
            if field == .title { titleBusy = busy } else { memoBusy = busy }
            store.vaultInputBusy = titleBusy || memoBusy
        })
    }

    private func text(_ field: VaultPDFCard.Field) -> Binding<String> {
        Binding(get:{ (try? VaultPDFCard.parse(store.vaultDraft))?.text(for:field) ?? "" },set:{ value in
            _ = store.editVaultPDF(field,text:value,session:session)
        })
    }

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Text("제목").font(.headline)
            VaultMarkdownEditor(text:text(.title),selection:$titleSelection,
                identifier:"obsidianPDFTitle",label:"PDF 발췌 제목 · 한 줄",
                inputBusy:inputBusy(.title),editSession:{ store.vaultPDFEditIsCurrent(session) ? session.inputSessionID : nil })
                .frame(minHeight:60)
            if let card = try? VaultPDFCard.parse(store.vaultDraft) {
                Text("원문 인용 · 읽기 전용").font(.headline)
                Text(card.source.quote).textSelection(.enabled)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .accessibilityIdentifier("obsidianPDFQuote")
                Text("출처: \(card.source.pdfPath) · \(card.source.pageIndex + 1)쪽").font(.caption)
                Text("PDF SHA-256: \(card.source.pdfSha256)").font(.caption2).textSelection(.enabled)
                if !card.additionalMarkdown.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                    Text("출처 뒤의 추가 Markdown · 원문 편집에서 수정").font(.caption)
                    Text(card.additionalMarkdown).textSelection(.enabled)
                }
            }
            Text("메모·댓글").font(.headline)
            VaultMarkdownEditor(text:text(.memo),selection:$memoSelection,
                identifier:"obsidianPDFMemo",label:"PDF 발췌 메모·댓글",
                inputBusy:inputBusy(.memo),editSession:{ store.vaultPDFEditIsCurrent(session) ? session.inputSessionID : nil })
                .frame(minHeight:150)
        }.padding(.horizontal)
            .disabled(store.vaultSaving || store.vaultLoading || store.vaultBlocked)
            .onAppear {
                if store.vaultPDFEditIsCurrent(session), !titleBusy, !memoBusy { store.vaultInputBusy = false }
            }
    }
}

private struct VaultReviewFields: View {
    @ObservedObject var store: CanvasStore
    let session: CanvasStore.VaultReviewEditSession
    let showRawMarkdown: () -> Void
    @State private var frontSelection = NSRange(location:0,length:0)
    @State private var backSelection = NSRange(location:0,length:0)
    @State private var frontBusy = false
    @State private var backBusy = false

    private func inputBusy(_ field: VaultReviewCard.Field) -> Binding<Bool> {
        Binding(get:{ field == .front ? frontBusy : backBusy },set:{ busy in
            guard store.vaultReviewEditIsCurrent(session) else { return }
            if field == .front { frontBusy = busy } else { backBusy = busy }
            store.vaultInputBusy = frontBusy || backBusy
        })
    }

    private func text(_ field: VaultReviewCard.Field) -> Binding<String> {
        Binding(get:{ (try? VaultReviewCard.parse(store.vaultDraft))?.text(for:field) ?? "" },set:{ value in
            if store.editVaultReview(field,text:value,session:session), store.vaultReviewEditSession == nil {
                showRawMarkdown()
            }
        })
    }

    private var questionSelection: Binding<NSRange> {
        Binding(get:{ frontSelection },set:{ value in
            if store.selectVaultReview(.front,selection:value,session:session) { frontSelection = value }
        })
    }

    private var answerSelection: Binding<NSRange> {
        Binding(get:{ backSelection },set:{ value in
            if store.selectVaultReview(.back,selection:value,session:session) { backSelection = value }
        })
    }

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Text("질문").font(.headline)
            VaultMarkdownEditor(text:text(.front),selection:questionSelection,
                identifier:"obsidianReviewQuestion",label:"복습 카드 질문",
                inputBusy:inputBusy(.front),editSession:{ store.vaultReviewEditIsCurrent(session) ? session.inputSessionID : nil })
                .frame(minHeight:150)
            let captured = store.captureVaultReviewCloze(frontSelection,session:session)
            HStack {
                Button("선택 글자를 빈칸으로") { if let captured { _ = store.setVaultReviewCloze(removing:false,captured:captured) } }
                    .accessibilityIdentifier("obsidianClozeAdd")
                Button("선택 빈칸 해제") { if let captured { _ = store.setVaultReviewCloze(removing:true,captured:captured) } }
                    .accessibilityIdentifier("obsidianClozeRemove")
            }.buttonStyle(.bordered).disabled(captured == nil || frontSelection.length == 0 || frontBusy || backBusy)
            Text("질문에서 글자를 선택해 빈칸으로 지정합니다. 해제하려면 표식 전체 또는 안의 원문 전체를 선택하세요. 저장 전까지 초안이며 원문 편집에서도 수정할 수 있습니다.").font(.caption)
            if let card = try? VaultReviewCard.parse(store.vaultDraft), (try? card.reviewQuestion(revealed:false)) == nil {
                Text(VaultReviewError.cloze.localizedDescription).font(.footnote).foregroundStyle(.orange)
            }
            Text("답").font(.headline)
            VaultMarkdownEditor(text:text(.back),selection:answerSelection,
                identifier:"obsidianReviewAnswer",label:"복습 카드 답",
                inputBusy:inputBusy(.back),editSession:{ store.vaultReviewEditIsCurrent(session) ? session.inputSessionID : nil })
                .frame(minHeight:150)
        }.padding(.horizontal)
            .disabled(store.vaultSaving || store.vaultLoading || store.vaultBlocked)
            .onAppear {
                if store.vaultReviewEditIsCurrent(session), !frontBusy, !backBusy { store.vaultInputBusy = false }
            }
    }
}

private struct VaultReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: CanvasStore
    let session: CanvasStore.VaultReviewSession
    let rate: (VaultReviewCard.Grade) async -> Bool
    @State private var showingBack = false
    @State private var attempted = false
    @State private var confirmed = false
    @State private var selectedGrade: VaultReviewCard.Grade?

    private var displayedDue: Int64? {
        if confirmed, let text = store.vaultNote?.text,
           let card = try? VaultReviewCard.parse(text), card.metadata.eventID == session.id.uuidString.lowercased() {
            return card.metadata.dueAt
        }
        return session.card.metadata.dueAt
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:20) {
                    Text(session.path).font(.caption).textSelection(.enabled)
                    Text(showingBack ? "뒷면 · 답" : "앞면 · 질문").font(.headline)
                    Text(showingBack ? session.card.back : (try? session.card.reviewQuestion(revealed:false)) ?? VaultReviewError.cloze.localizedDescription)
                        .font(.body).textSelection(.enabled)
                        .frame(maxWidth:.infinity,alignment:.leading)
                        .accessibilityIdentifier("obsidianReviewContent")
                    if showingBack && session.card.hasCloze {
                        Text("빈칸 원문").font(.headline)
                        Text((try? session.card.reviewQuestion(revealed:true)) ?? VaultReviewError.cloze.localizedDescription)
                            .textSelection(.enabled).accessibilityIdentifier("obsidianClozeRevealed")
                    }
                    if let due = displayedDue {
                        Text("다음 복습: \(Date(timeIntervalSince1970:Double(due)).formatted(date:.abbreviated,time:.shortened))")
                            .font(.footnote)
                    }
                    Button(showingBack ? "앞면 보기" : "뒤집어 답 보기") { showingBack.toggle() }
                        .frame(maxWidth:.infinity,minHeight:44).buttonStyle(.bordered)
                        .accessibilityIdentifier("obsidianReviewFlip")
                    Text("다음 복습은 선택한 간격을 평가한 시각부터 계산합니다.")
                        .font(.footnote)
                    ForEach(VaultReviewCard.Grade.allCases,id:\.self) { grade in
                        Button("\(grade.title) · \(grade.intervalLabel) 후") {
                            guard !attempted else { return }
                            selectedGrade = grade
                            attempted = true
                            Task { confirmed = await rate(grade) }
                        }.frame(maxWidth:.infinity,minHeight:44).buttonStyle(.borderedProminent)
                            .disabled(!showingBack || attempted || !store.vaultReviewIsCurrent(session))
                            .accessibilityIdentifier(reviewIdentifier(grade))
                    }
                    if confirmed, let grade = selectedGrade {
                        Text("평가 저장 확인 · \(grade.intervalLabel) 뒤 복습").accessibilityIdentifier("obsidianReviewSaved")
                    } else if store.vaultSaving {
                        ProgressView("원본 저장과 재조회를 확인하고 있습니다.")
                    } else if attempted || !store.vaultReviewIsCurrent(session) {
                        Text(store.vaultStatus.isEmpty ? VaultReviewError.changed.localizedDescription : store.vaultStatus)
                        Text("닫은 뒤 원문과 보존된 입력을 확인하세요. 같은 평가는 다시 보내지 않습니다.").font(.footnote)
                    }
                }.padding()
            }
            .navigationTitle("복습 카드")
            .toolbar {
                ToolbarItem(placement:.confirmationAction) {
                    Button("닫기") { dismiss() }.frame(minWidth:44,minHeight:44).disabled(store.vaultSaving)
                }
            }
            .interactiveDismissDisabled(store.vaultSaving)
        }
    }

    private func reviewIdentifier(_ grade: VaultReviewCard.Grade) -> String {
        switch grade {
        case .again: return "obsidianReviewAgain"
        case .hard: return "obsidianReviewHard"
        case .good: return "obsidianReviewGood"
        case .easy: return "obsidianReviewEasy"
        }
    }
}

struct VaultMarkdownEditor: UIViewRepresentable {
    @Binding var text: String
    @Binding var selection: NSRange
    var identifier = "obsidianMarkdownEditor"
    var label = "Obsidian Markdown 원본 편집기"
    var inputBusy: Binding<Bool> = .constant(false)
    var editSession: () -> UUID?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = NodeTextView()
        view.delegate = context.coordinator
        view.font = UIFontMetrics.default.scaledFont(for:.monospacedSystemFont(ofSize:17,weight:.regular))
        view.adjustsFontForContentSizeCategory = true
        view.autocorrectionType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.accessibilityLabel = label
        view.accessibilityIdentifier = identifier
        context.coordinator.configure(view)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.invalidateSelectionCorrection()
        // Not isEditable: turned off under the keyboard (a save), iPadOS 27 answered with SwiftUI updates
        // without end and the app froze. The delegate refuses input instead, and the keyboard stays.
        context.coordinator.accepting = context.environment.isEnabled && context.coordinator.isCurrent
        guard context.coordinator.isCurrent, view.markedTextRange == nil,
              !context.coordinator.scribbling, !context.coordinator.correcting,
              context.coordinator.pendingCorrection == nil else { return }
        context.coordinator.updating = true
        defer { context.coordinator.updating = false }
        if !view.text.utf8.elementsEqual(text.utf8) {
            view.text = text
            view.undoManager?.removeAllActions()
        }
        let start = max(0,min(selection.location,text.utf16.count))
        let range = NSRange(location:start,length:max(0,min(selection.length,text.utf16.count - start)))
        if view.selectedRange != range {
            view.selectedRange = range
            view.scrollRangeToVisible(range)
        }
        context.coordinator.refreshControls(view)
    }

    static func dismantleUIView(_ view: UITextView, coordinator: Coordinator) {
        guard let view = view as? NodeTextView else { return }
        coordinator.retire(view)
        view.inputStateChanged = nil
        view.delegate = nil
        view.undoManager?.removeAllActions()
    }

    final class NodeTextView: UITextView {
        var inputStateChanged: (() -> Void)?
        let correctionTrace = CAShapeLayer()
        override func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
            super.setMarkedText(markedText,selectedRange:selectedRange)
            inputStateChanged?()
        }
        override func unmarkText() {
            super.unmarkText()
            inputStateChanged?()
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: VaultMarkdownEditor
        var updating = false
        var scribbling = false
        /// The editor takes input now (not while a save or a load runs).
        var accepting = true
        private let session: UUID?
        private var active = true
        fileprivate weak var editor: UITextView?
        private var erase: UIBarButtonItem?
        private var undo: UIBarButtonItem?
        private var redo: UIBarButtonItem?
        private var correction: UIBarButtonItem?
        private var selectionCorrection: UIBarButtonItem?
        private(set) var pendingCorrection: CanvasPencilTextSnapshot?
        private weak var correctionAlert: UIAlertController?
        private var correctionGesture: PencilTextGestureRecognizer?
        fileprivate var correcting = false
        fileprivate var correctionEnabled = false
        private var gestureSnapshot: CanvasPencilTextSnapshot?
        init(_ parent: VaultMarkdownEditor) {
            self.parent = parent
            session = parent.editSession()
        }
        fileprivate var isCurrent: Bool {
            active && session != nil && session == parent.editSession()
        }
        func retire(_ view: UITextView) {
            cancelSelectionCorrection()
            if isCurrent { parent.inputBusy.wrappedValue = false }
            active = false
            view.isEditable = false
            correctionGesture?.isEnabled = false
            correctionGesture?.onTracking = nil
            correctionGesture?.onStroke = nil
            correctionGesture?.onPoints = nil
            (view as? NodeTextView)?.correctionTrace.removeFromSuperlayer()
            editor = nil
            #if !os(visionOS)
            for interaction in view.interactions where interaction is UIScribbleInteraction {
                view.removeInteraction(interaction)
            }
            #endif
        }
        func configure(_ view: NodeTextView) {
            editor = view
            view.undoManager?.removeAllActions()
            let gesture = PencilTextGestureRecognizer(target: nil, action: nil)
            gesture.isEnabled = false
            gesture.onTracking = { [weak self, weak view] active in
                guard let self, let view, self.isCurrent else { return }
                self.correcting = active
                if active, let session = self.session {
                    self.gestureSnapshot = CanvasPencilTextSnapshot(text:view.text,session:session,selection:view.selectedRange)
                }
                self.publishInputState(view)
            }
            gesture.onPoints = { [weak self, weak view] points in
                guard let self, let view, self.isCurrent else { return }
                let path = UIBezierPath()
                if let first = points.first {
                    path.move(to:first)
                    for point in points.dropFirst() { path.addLine(to:point) }
                }
                view.correctionTrace.path = path.cgPath
            }
            gesture.onStroke = { [weak self] points in
                guard let self, let snapshot = self.gestureSnapshot else { return }
                self.gestureSnapshot = nil
                self.applyCorrection(points,snapshot:snapshot)
            }
            view.addGestureRecognizer(gesture)
            correctionGesture = gesture
            view.correctionTrace.strokeColor = UIColor.systemBlue.cgColor
            view.correctionTrace.fillColor = UIColor.clear.cgColor
            view.correctionTrace.lineWidth = 2
            view.layer.addSublayer(view.correctionTrace)
            view.inputStateChanged = { [weak self, weak view] in
                guard let self, let view else { return }
                self.textViewDidChange(view)
            }
            #if !os(visionOS)
            view.addInteraction(UIScribbleInteraction(delegate:self))
            #endif
            let toolbar = UIToolbar()
            let erase = UIBarButtonItem(title:"선택 글자 지우기",style:.plain,target:self,action:#selector(eraseSelection))
            let undo = UIBarButtonItem(title:"실행 취소",style:.plain,target:self,action:#selector(undoEdit))
            let redo = UIBarButtonItem(title:"다시 실행",style:.plain,target:self,action:#selector(redoEdit))
            let correction = UIBarButtonItem(title:"펜 교정 켜기",style:.plain,target:self,action:#selector(toggleCorrection))
            let selectionCorrection = UIBarButtonItem(title:"선택 글자 교정",style:.plain,target:self,action:#selector(showSelectionCorrection))
            selectionCorrection.accessibilityIdentifier = "canvasSelectedTextCorrection"
            self.selectionCorrection = selectionCorrection
            correction.accessibilityIdentifier = "canvasPencilCorrectionMode"
            self.correction = correction
            self.erase = erase
            self.undo = undo
            self.redo = redo
            toolbar.items = [undo,redo,UIBarButtonItem(systemItem:.flexibleSpace),correction,selectionCorrection,erase]
            toolbar.sizeToFit()
            view.inputAccessoryView = toolbar
            refreshControls(view)
        }
        func refreshControls(_ view: UITextView) {
            let ready = isCurrent && accepting && view.markedTextRange == nil && !scribbling && !correcting && pendingCorrection == nil
            correction?.isEnabled = ready
            selectionCorrection?.isEnabled = ready &&
                canvasSelectedCharacterRange(in:view.text,selection:view.selectedRange) == view.selectedRange && view.selectedRange.length > 0
            erase?.isEnabled = ready && canvasSelectedCharacterRange(in:view.text,selection:view.selectedRange) != nil
            undo?.isEnabled = ready && view.undoManager?.canUndo == true
            redo?.isEnabled = ready && view.undoManager?.canRedo == true
        }
        private func publishInputState(_ view: UITextView) {
            guard isCurrent else { return }
            let busy = view.markedTextRange != nil || scribbling || correcting || pendingCorrection != nil
            if parent.inputBusy.wrappedValue != busy { parent.inputBusy.wrappedValue = busy }
            refreshControls(view)
        }
        @objc private func toggleCorrection() {
            guard isCurrent, let editor, editor.markedTextRange == nil, !scribbling, !correcting, pendingCorrection == nil else { return }
            correctionEnabled.toggle()
            correctionGesture?.isEnabled = correctionEnabled
            correction?.title = correctionEnabled ? "손글씨 입력으로" : "펜 교정 켜기"
            correction?.accessibilityValue = correctionEnabled ? "펜 교정" : "손글씨 입력"
            (editor as? NodeTextView)?.correctionTrace.path = nil
        }
        func applyCorrection(_ points: [CGPoint], expectedText: String) {
            guard isCurrent, correctionEnabled, let editor, accepting,
                  editor.markedTextRange == nil, !scribbling, pendingCorrection == nil,
                  editor.text.utf8.elementsEqual(expectedText.utf8),
                  parent.text.utf8.elementsEqual(expectedText.utf8),
                  let gesture = correctionGesture(points,in:editor),
                  let range = correctionRange(points,gesture:gesture,in:editor),
                  let edit = CanvasPencilTextCorrection.edit(in:editor.text,gesture:gesture,range:range) else { return }
            applyTextChange(edit,in:editor)
        }
        func applyCorrection(_ points: [CGPoint], snapshot: CanvasPencilTextSnapshot) {
            guard let editor, snapshot.matches(text:editor.text,session:parent.editSession(),selection:editor.selectedRange) else { return }
            applyCorrection(points,expectedText:snapshot.text)
        }
        @discardableResult
        private func applyTextChange(_ edit: CanvasPencilTextChange, in editor: UITextView) -> Bool {
            guard let start = editor.position(from:editor.beginningOfDocument,offset:edit.range.location),
                  let end = editor.position(from:start,offset:edit.range.length),
                  let textRange = editor.textRange(from:start,to:end) else { return false }
            editor.replace(textRange,withText:edit.replacement)
            textViewDidChange(editor)
            return true
        }
        private func correctionGesture(_ points: [CGPoint], in view: UITextView) -> CanvasPencilTextGesture? {
            guard let first = points.first, let last = points.last,
                  let position = view.closestPosition(to:CGPoint(x:(first.x+last.x)/2,y:(first.y+last.y)/2)) else { return nil }
            let offset = view.offset(from:view.beginningOfDocument,to:position)
            var widths: [CGFloat] = []
            for location in [offset-1,offset] {
                guard let range = canvasSelectedCharacterRange(in:view.text,selection:NSRange(location:location,length:1)),
                      let start = view.position(from:view.beginningOfDocument,offset:range.location),
                      let end = view.position(from:start,offset:range.length),
                      let textRange = view.textRange(from:start,to:end) else { continue }
                widths += view.selectionRects(for:textRange).map(\.rect.width).filter { $0 > 0 && $0.isFinite }
            }
            guard let width = widths.min() else { return nil }
            return CanvasPencilTextCorrection.gesture(for:points,minimumEraseWidth:max(1,min(24,width*0.8)))
        }
        func correctionRange(_ points: [CGPoint], gesture: CanvasPencilTextGesture,
                                     in view: UITextView) -> NSRange? {
            guard !points.isEmpty, points.count <= 4096,
                  points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }),
                  let first = points.first, let last = points.last else { return nil }
            let center = CGPoint(x:(first.x + last.x)/2,y:(first.y + last.y)/2)
            if gesture != .erase {
                guard let position = view.closestPosition(to:center) else { return nil }
                let caret = NSRange(location:view.offset(from:view.beginningOfDocument,to:position),length:0)
                if gesture == .join {
                    guard let edit = CanvasPencilTextCorrection.edit(in:view.text,gesture:.join,range:caret),
                          let start = view.position(from:view.beginningOfDocument,offset:edit.range.location),
                          let end = view.position(from:start,offset:edit.range.length),
                          let range = view.textRange(from:start,to:end),
                          view.selectionRects(for:range).contains(where:{ $0.rect.width > 0 && $0.rect.insetBy(dx:-3,dy:0).contains(center) }) else { return nil }
                } else if !view.caretRect(for:position).insetBy(dx:-3,dy:0).contains(center) { return nil }
                return caret
            }
            let minX = points.map(\.x).min()!, maxX = points.map(\.x).max()!
            let minY = points.map(\.y).min()!, maxY = points.map(\.y).max()!
            let bounds = CGRect(x:minX,y:minY,width:maxX-minX,height:maxY-minY)
            guard bounds.height <= 80, bounds.width <= 500 else { return nil }
            var hits: [(range: NSRange, rect: CGRect)] = [], offset = 0
            var firstHitY: CGFloat?
            for character in view.text {
                let length = String(character).utf16.count
                defer { offset += length }
                guard let start = view.position(from:view.beginningOfDocument,offset:offset),
                      let end = view.position(from:start,offset:length),
                      let range = view.textRange(from:start,to:end) else { return nil }
                let hitRects = view.selectionRects(for:range).map(\.rect).filter {
                    $0.width > 0 && bounds.contains(CGPoint(x:$0.midX,y:$0.midY))
                }
                if let hit = hitRects.first {
                    if let firstHitY, abs(hit.midY-firstHitY) > max(3,hit.height/2) { return nil }
                    firstHitY = firstHitY ?? hit.midY
                    if let previous = hits.last, NSMaxRange(previous.range) != offset { return nil }
                    hits.append((NSRange(location:offset,length:length),hit))
                }
            }
            // A physical scratch can cross neighbouring glyphs at this font size.
            // Its centre selects one complete Character; wider deletion stays explicit selection.
            let targets = hits.filter { hit in
                let edge = max(1,min(3,hit.rect.width * 0.15))
                return hit.rect.insetBy(dx:edge,dy:-4).contains(CGPoint(x:bounds.midX,y:bounds.midY))
            }
            guard targets.count == 1 else { return nil }
            return targets[0].range
        }
        func beginSelectionCorrection() -> CanvasPencilTextSnapshot? {
            guard isCurrent, let session, let editor, accepting,
                  editor.markedTextRange == nil, !scribbling, !correcting, pendingCorrection == nil,
                  editor.text.utf8.elementsEqual(parent.text.utf8), editor.selectedRange.length > 0,
                  canvasSelectedCharacterRange(in:editor.text,selection:editor.selectedRange) == editor.selectedRange else { return nil }
            let snapshot = CanvasPencilTextSnapshot(text:editor.text,session:session,selection:editor.selectedRange)
            pendingCorrection = snapshot
            publishInputState(editor)
            return snapshot
        }
        @discardableResult
        func confirmSelectionCorrection(_ snapshot: CanvasPencilTextSnapshot, replacement: String) -> Bool {
            guard pendingCorrection?.id == snapshot.id else { return false }
            guard selectionCorrectionIsCurrent(snapshot), let editor,
                  let edit = CanvasPencilTextCorrection.replacement(in:snapshot.text,selection:snapshot.selection,with:replacement) else {
                cancelSelectionCorrection(snapshot)
                return false
            }
            pendingCorrection = nil
            let applied = applyTextChange(edit,in:editor)
            correctionAlert?.dismiss(animated:false)
            correctionAlert = nil
            publishInputState(editor)
            return applied
        }
        func cancelSelectionCorrection(_ snapshot: CanvasPencilTextSnapshot? = nil) {
            if let snapshot, pendingCorrection?.id != snapshot.id { return }
            pendingCorrection = nil
            correctionAlert?.dismiss(animated:false)
            correctionAlert = nil
            if let editor { publishInputState(editor) }
        }
        private func selectionCorrectionIsCurrent(_ snapshot: CanvasPencilTextSnapshot) -> Bool {
            guard isCurrent, let editor, accepting, editor.markedTextRange == nil, !scribbling, !correcting else { return false }
            return snapshot.matches(text:editor.text,session:parent.editSession(),selection:editor.selectedRange) &&
                parent.text.utf8.elementsEqual(snapshot.text.utf8)
        }
        fileprivate func invalidateSelectionCorrection() {
            if let snapshot = pendingCorrection, !selectionCorrectionIsCurrent(snapshot) {
                cancelSelectionCorrection(snapshot)
            }
        }
        @objc private func showSelectionCorrection() {
            guard let editor else { return }
            var responder: UIResponder? = editor
            while responder != nil && !(responder is UIViewController) { responder = responder?.next }
            guard let presenter = responder as? UIViewController, presenter.presentedViewController == nil,
                  let snapshot = beginSelectionCorrection(),
                  let range = Range(snapshot.selection,in:snapshot.text) else { return }
            let alert = UIAlertController(title:"선택 글자 교정",
                message:"적용 결과: \(String(snapshot.text[range]).debugDescription)\n직접 입력하거나 iOS 손글씨 입력을 사용하세요.",preferredStyle:.alert)
            alert.addTextField { field in
                field.text = String(snapshot.text[range])
                field.placeholder = "바꿀 글자 직접 입력"
                field.accessibilityIdentifier = "canvasSelectedTextCorrectionInput"
                field.autocorrectionType = .no
                field.smartQuotesType = .no
                field.smartDashesType = .no
                field.smartInsertDeleteType = .no
            }
            let field = alert.textFields?.first
            var input = CanvasPencilTextCorrectionInput(text:snapshot.text,selection:snapshot.selection,raw:field?.text ?? "")
            let apply = UIAlertAction(title:"적용",style:.default) { [weak self, weak field] _ in
                guard let self else { return }
                guard let field, field.markedTextRange == nil,
                      input.raw.utf8.elementsEqual((field.text ?? "").utf8) else { self.cancelSelectionCorrection(snapshot); return }
                self.confirmSelectionCorrection(snapshot,replacement:input.preferred)
            }
            let rawApply = UIAlertAction(title:"입력 그대로 적용",style:.default) { [weak self, weak field] _ in
                guard let self else { return }
                guard let field, field.markedTextRange == nil,
                      input.raw.utf8.elementsEqual((field.text ?? "").utf8) else { self.cancelSelectionCorrection(snapshot); return }
                self.confirmSelectionCorrection(snapshot,replacement:input.raw)
            }
            apply.isEnabled = false
            rawApply.isEnabled = false
            field?.addAction(UIAction { [weak field, weak alert, weak apply, weak rawApply] _ in
                guard let field, let alert, let apply, let rawApply else { return }
                input = CanvasPencilTextCorrectionInput(text:snapshot.text,selection:snapshot.selection,raw:field.text ?? "")
                var message = "적용 결과: \(input.preferred.debugDescription)"
                if input.word != nil {
                    message += "\n단어 적용은 바깥 공백과 분리된 마침표를 정리합니다.\n입력 그대로 적용: \(input.raw.debugDescription)"
                }
                alert.message = message
                apply.isEnabled = field.markedTextRange == nil &&
                    CanvasPencilTextCorrection.replacement(in:snapshot.text,selection:snapshot.selection,with:input.preferred) != nil
                rawApply.isEnabled = input.word != nil && field.markedTextRange == nil &&
                    CanvasPencilTextCorrection.replacement(in:snapshot.text,selection:snapshot.selection,with:input.raw) != nil
            },for:.editingChanged)
            alert.addAction(UIAlertAction(title:"취소",style:.cancel) { [weak self] _ in self?.cancelSelectionCorrection(snapshot) })
            alert.addAction(rawApply)
            alert.addAction(apply)
            alert.preferredAction = apply
            correctionAlert = alert
            presenter.present(alert,animated:true)
        }
        @available(iOS 16.0, *)
        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange,
                      suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard textView === editor, isCurrent, accepting, textView.markedTextRange == nil,
                  !scribbling, !correcting, pendingCorrection == nil,
                  range == textView.selectedRange, range.length > 0,
                  canvasSelectedCharacterRange(in:textView.text,selection:range) == range else {
                return UIMenu(children:suggestedActions)
            }
            let source = textView.text ?? ""
            let action = UIAction(title:"선택 글자 교정…") { [weak self, weak textView] _ in
                guard let textView, textView.selectedRange == range,
                      textView.text.utf8.elementsEqual(source.utf8) else { return }
                self?.showSelectionCorrection()
            }
            return UIMenu(children:suggestedActions + [action])
        }
        @objc private func eraseSelection() {
            guard isCurrent, let editor, accepting, editor.markedTextRange == nil, !scribbling, !correcting, pendingCorrection == nil,
                  let range = canvasSelectedCharacterRange(in:editor.text,selection:editor.selectedRange),
                  let start = editor.position(from:editor.beginningOfDocument,offset:range.location),
                  let end = editor.position(from:start,offset:range.length),
                  let selected = editor.textRange(from:start,to:end) else { return }
            editor.selectedTextRange = selected
            editor.deleteBackward()
            textViewDidChange(editor)
        }
        @objc private func undoEdit() {
            guard isCurrent, let editor, accepting, editor.markedTextRange == nil, !scribbling, !correcting, pendingCorrection == nil else { return }
            editor.undoManager?.undo()
            textViewDidChange(editor)
        }
        @objc private func redoEdit() {
            guard isCurrent, let editor, accepting, editor.markedTextRange == nil, !scribbling, !correcting, pendingCorrection == nil else { return }
            editor.undoManager?.redo()
            textViewDidChange(editor)
        }
        func textViewShouldBeginEditing(_ view: UITextView) -> Bool { isCurrent && accepting }
        func textView(_ view: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            isCurrent && accepting
        }
        func textViewDidChange(_ view: UITextView) {
            guard !updating, isCurrent, view === editor else { return }
            invalidateSelectionCorrection()
            parent.text = view.text
            parent.selection = view.selectedRange
            publishInputState(view)
        }
        func textViewDidChangeSelection(_ view: UITextView) {
            guard !updating, isCurrent, view === editor else { return }
            invalidateSelectionCorrection()
            parent.selection = view.selectedRange
            publishInputState(view)
        }
    }
}

#if !os(visionOS)
extension VaultMarkdownEditor.Coordinator: UIScribbleInteractionDelegate {
    func scribbleInteraction(_ interaction: UIScribbleInteraction, shouldBeginAt location: CGPoint) -> Bool {
        isCurrent && !correctionEnabled && pendingCorrection == nil && accepting && editor != nil
    }
    func scribbleInteractionWillBeginWriting(_ interaction: UIScribbleInteraction) {
        guard isCurrent else { return }
        cancelSelectionCorrection()
        scribbling = true
        if let editor { publishInputState(editor) }
    }
    func scribbleInteractionDidFinishWriting(_ interaction: UIScribbleInteraction) {
        guard isCurrent else { return }
        scribbling = false
        if let editor { textViewDidChange(editor) }
    }
}
#endif


private final class PencilTextGestureRecognizer: UIGestureRecognizer {
    var onTracking: ((Bool) -> Void)?
    var onPoints: (([CGPoint]) -> Void)?
    var onStroke: (([CGPoint]) -> Void)?
    private var points: [CGPoint] = []
    private var started: TimeInterval = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touches.count == 1, let touch = touches.first, touch.type == .pencil else {
            state = .failed; return
        }
        started = touch.timestamp
        points = [touch.location(in:view)]
        state = .began
        onTracking?(true)
        onPoints?(points)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .began || state == .changed, let touch = touches.first,
              touch.type == .pencil else { return }
        guard touch.timestamp - started <= 2, points.count < 500 else { state = .cancelled; return }
        points.append(contentsOf:(event.coalescedTouches(for:touch) ?? [touch]).map { $0.location(in:view) })
        state = .changed
        onPoints?(points)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard state == .began || state == .changed, let touch = touches.first,
              touch.type == .pencil else { return }
        points.append(touch.location(in:view))
        state = .ended
        onTracking?(false)
        if touch.timestamp - started <= 2, points.count <= 500 { onStroke?(points) }
        onPoints?([])
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .cancelled }
    override func reset() {
        super.reset()
        points = []
        onTracking?(false)
        onPoints?([])
    }
}

private struct CanvasInkHistoryButtons: View {
    @ObservedObject var history: CanvasInkHistory

    var body: some View {
        Group {
            Button { history.undo() } label: {
                Label("실행 취소", systemImage: "arrow.uturn.backward")
                    .frame(minWidth: 44, minHeight: 44)
            }
                .disabled(!history.availability.canUndo)
                .accessibilityLabel("잉크 실행 취소")
                .accessibilityIdentifier("canvasInkUndo")
            Button { history.redo() } label: {
                Label("다시 실행", systemImage: "arrow.uturn.forward")
                    .frame(minWidth: 44, minHeight: 44)
            }
                .disabled(!history.availability.canRedo)
                .accessibilityLabel("잉크 다시 실행")
                .accessibilityIdentifier("canvasInkRedo")
        }
    }
}

private struct ProjectionConnection: Hashable {
    let address: String
    let token: String
    let active: Bool
}

private struct IdentifiedUUID: Identifiable {
    let id: UUID
    init(_ id: UUID) { self.id = id }
}

private struct NodeTile: View {
    let node: CanvasNode
    @ObservedObject var store: CanvasStore
    @State private var dragOrigin: CanvasPoint?

    var body: some View {
        VStack(spacing:4) {
            if node.vaultNote != nil, let lines = VaultPDFCard.previewLines(node.text) {
                VStack(alignment:.leading,spacing:3) {
                    Text(lines[0]).font(.headline).lineLimit(1)
                    Text(lines[1]).font(.caption).lineLimit(2)
                    Text(lines[2]).font(.caption).lineLimit(2)
                }.frame(maxWidth:.infinity,alignment:.leading)
            } else {
                Text(node.text.isEmpty ? (node.kind == .note ? "내용 입력" : "") : node.text).font(.title3)
                    .lineLimit(node.vaultNote == nil ? nil : 3)
            }
            if let reference = node.vaultNote {
                Text(reference.blockID.map { "^\($0)" } ?? reference.path).font(.caption).lineLimit(1)
                Text(reference.sourceStateLabel).font(.caption2).lineLimit(2)
            }
        }
            .frame(width:node.frame.width,height:node.frame.height)
            .foregroundStyle(Color(uiColor:CanvasPalette.nodeText))
            .background(node.kind == .note ? Color(uiColor:CanvasPalette.nodeFill) : .clear,
                        in:RoundedRectangle(cornerRadius:14))
            .overlay(CanvasInkShapeOutline(kind:node.kind)
                .stroke(node.confidence == .proposal ? .orange :
                    store.selectedNode == node.id ? Color(uiColor:CanvasPalette.link) : .gray,
                    lineWidth:3))
            .frame(width:max(node.frame.width, node.kind == .line ? 44 / store.zoom : node.frame.width),
                   height:max(node.frame.height, node.kind == .line ? 44 / store.zoom : node.frame.height))
            .contentShape(.interaction, Rectangle())
            .rotationEffect(.radians(node.rotationRadians))
            .onTapGesture { store.select(node.id) }
            .accessibilityElement(children:.combine)
            .accessibilityIdentifier("canvasNode-\(node.id.uuidString)")
            .accessibilityValue(node.isCollapsed == true ? "하위 요소 접힘" : "하위 요소 펼침")
            .gesture(DragGesture(coordinateSpace:.named("canvasScene")).onChanged { value in
                guard store.nodeResizeDrag == nil, store.nodeRotationDrag == nil, store.endpointDrag == nil,
                      store.scene.visibility.nodeIDs.contains(node.id) else { return }
                if dragOrigin == nil { dragOrigin = CanvasPoint(x:node.frame.x,y:node.frame.y) }
                guard let dragOrigin else { return }
                store.selectedNode = node.id
                store.moveSelected(to:CGPoint(
                    x:dragOrigin.x+value.translation.width,
                    y:dragOrigin.y+value.translation.height))
            }.onEnded { _ in dragOrigin = nil })
    }
}

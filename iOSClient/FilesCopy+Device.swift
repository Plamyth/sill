import Foundation
import UniformTypeIdentifiers
import StreamProtocol

/// The device's own words for files and photos (docs/files-plan.md §10): the Files rows of This ‹device›,
/// their footnote, and the chip over the stream that follows a transfer either way. The reasons' words both
/// ends share are FilesCopy's (StreamProtocol). Pure (Foundation, UniformTypeIdentifiers and StreamProtocol):
/// Tests/checks/files reads every line, and which rows and which chip show when (`rows`, `chip`).
enum DeviceFilesCopy {
    /// A stopped transfer's reason that never goes on the wire: the person picked a folder, which this
    /// version does not send (docs/files-plan.md §8.3).
    static let folderReason = "folder"

    // MARK: The rows

    static func sendFiles(mac: String) -> String { "\(mac)에 파일 보내기…" }
    static func sendPhotos(mac: String) -> String { "\(mac)에 사진 보내기…" }

    /// How the Files rows show for what FilePolicy.deviceOffers says: hidden (nothing to show: the CLI,
    /// a locked Mac, whose header already says why), shown and enabled only at `yes`, shown disabled with
    /// the footnote's reason otherwise.
    struct Rows: Equatable {
        let shown: Bool
        let enabled: Bool
    }

    static func rows(_ offering: FilePolicy.Offering) -> Rows {
        switch offering {
        case .hidden: return Rows(shown: false, enabled: false)
        case .yes: return Rows(shown: true, enabled: true)
        case .older, .off, .notPaired, .busy: return Rows(shown: true, enabled: false)
        }
    }

    /// Under the rows: where the files go, or why the rows are disabled. Nil while they are hidden.
    static func footnote(_ offering: FilePolicy.Offering, mac: String, device: String) -> String? {
        switch offering {
        case .hidden: return nil
        case .yes, .busy:
            return "파일과 사진은 \(mac)의 다운로드 › Sill 또는 Sill 설정에서 지정한 폴더에 저장됩니다. 사진과 비디오는 원본으로 보냅니다."
        case .notPaired:
            return "파일을 보내려면 이 \(device)와 \(mac)을 페어링하세요."
        case .off:
            return "\(mac)의 Sill 설정에서 ‘기기와 파일 공유’를 켜야 파일을 보낼 수 있습니다."
        case .older:
            return "파일을 보내려면 \(mac)에서 Sill을 업데이트하세요."
        }
    }

    // MARK: The chip

    /// "“IMG_1204.heic”", or "3 files".
    static func what(_ names: [String]) -> String {
        names.count == 1 ? "‘\(names[0])’" : "파일 \(names.count)개"
    }

    /// The chip's first line for a transfer in each phase.
    static func title(_ s: OutgoingFiles, mac: String, device: String) -> String {
        switch s.phase {
        case .preparing: return "\(what(s.names)) 준비 중…"
        case .offering, .sending, .finishing: return "\(mac)에 \(what(s.names)) 보내는 중"
        case .done(let t): return saved(t, count: s.names.count, mac: mac)
        case .stopped(let reason, let message, let byPeer, let name):
            return stopped(reason, message: message, byPeer: byPeer, name: name, mac: mac, device: device)
        }
    }

    /// The chip's second line while it runs: what it waits for, or how far it is. Nil once it is over.
    static func detail(_ s: OutgoingFiles, mac: String) -> String? {
        switch s.phase {
        case .preparing: return "파일 읽는 중…"
        case .offering: return "\(mac)의 응답 대기 중…"
        case .sending, .finishing: return percent(s.fraction)
        case .done, .stopped: return nil
        }
    }

    /// "42%": rounded down, so it says 100% only once the Mac has written every byte.
    static func percent(_ fraction: Double) -> String {
        let f = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        return "\(Int((f * 100).rounded(.down)))%"
    }

    /// The Mac's `done`: "Saved in Downloads › Sill on Mac mini.", in the Mac's own words for where.
    static func saved(_ t: FileTransfer, count: Int, mac: String) -> String {
        let place = SafeText.label(t.place ?? "", limit: 120)
        let where_ = place.isEmpty || place == FilesCopy.defaultPlace ? "다운로드 › Sill" : place
        return count == 1 ? "\(mac)의 \(where_)에 저장했습니다." : "\(mac)의 \(where_)에 파일 \(count)개를 저장했습니다."
    }

    /// A stopped transfer's line: the person's own Cancel, a folder, or the reason both ends share
    /// (FilesCopy.reasonLine; one this build does not know by the Mac's own words).
    static func stopped(_ reason: String, message: String?, byPeer: Bool, name: String?, mac: String, device: String) -> String {
        if reason == folderReason {
            return "\(name.map { "‘\($0)’" } ?? "선택한 항목")은 폴더입니다. 파일만 보낼 수 있습니다."
        }
        if reason == FileReason.cancelled.rawValue {
            return byPeer ? "\(mac)에서 전송을 중단했습니다." : "보내기를 중단했습니다."
        }
        return FilesCopy.reasonLine(reason, mac: mac, device: device, name: name, message: message)
    }

    /// Whether the chip's line is a warning (the triangle): anything stopped but the person's own Cancel.
    static func warns(_ s: OutgoingFiles) -> Bool {
        if case .stopped(let reason, _, let byPeer, _) = s.phase {
            return !(reason == FileReason.cancelled.rawValue && !byPeer)
        }
        return false
    }

    /// VoiceOver's label for the running chip, its value the percentage.
    static func spoken(_ s: OutgoingFiles, mac: String, device: String) -> String {
        let title = title(s, mac: mac, device: device)
        guard let detail = detail(s, mac: mac) else { return title }
        return title + ", " + detail
    }

    /// What VoiceOver is told as a transfer starts, ends or stops: nil for the phases in between.
    static func announcement(_ s: OutgoingFiles, mac: String, device: String) -> String? {
        switch s.phase {
        case .offering: return "\(mac)에 \(what(s.names)) 전송을 시작합니다."
        case .done, .stopped: return title(s, mac: mac, device: device)
        case .preparing, .sending, .finishing: return nil
        }
    }

    static let cancel = "취소"
    static let cancelSpoken = "보내기 취소"
    static let send = "보내기"
    /// The Files rows' row while a transfer runs.
    static let stopSending = "보내기 중단"

    /// The Settings panel's line under the Files rows while a transfer runs or just ended: the chip's words
    /// on one line ("Sending “a.pdf” to Mac mini · 42%").
    static func panelLine(_ s: OutgoingFiles, mac: String, device: String) -> String {
        title(s, mac: mac, device: device) + (detail(s, mac: mac).map { " · " + $0 } ?? "")
    }

    // MARK: A file shared into Sill

    /// The chip's question while a session takes files.
    static func sendShared(_ names: [String], mac: String) -> String { "\(mac)에 \(what(names)) 보내시겠습니까?" }
    /// The connect screen's line while none does.
    static func sharedWaits(_ names: [String]) -> String { "\(what(names)) 전송을 위해 Mac에 연결하세요." }

    /// How long a transfer's end stays on the chip.
    static let resultLifetime = 6.0

    // MARK: Files from the Mac (docs/files-plan.md §8.4, §9 and §10)

    static func getFiles(mac: String) -> String { "\(mac)에서 파일 가져오기…" }
    static let askBeforeTitle = "파일을 받기 전에 묻기"
    static let photosTitle = "사진과 비디오를 사진 앱에 저장"

    /// Under the receiving rows: where files from the Mac are, whether Sill asks first, and where photos go.
    static func receiveFootnote(askBefore: Bool, photos: Bool, mac: String, device: String) -> String {
        var out = "\(mac)에서 받은 파일은 파일 앱의 나의 \(device) › Sill에 저장됩니다."
        out += askBefore ? " 직접 가져온 파일은 바로 저장하고 \(mac)에서 보낸 파일은 저장 전에 묻습니다."
                         : " \(mac)에서 보낸 파일을 묻지 않고 저장합니다."
        if photos { out += " 사진과 비디오는 파일 앱에 원본을 남기고 사진 앱에도 저장합니다." }
        return out
    }

    /// The folder in Documents (On My ‹iPad› › Sill) where files from `mac` go: "From Mac mini", the Mac's name
    /// cleaned as a file's name is (FileNames: one component, never hidden).
    static func folderName(mac: String) -> String {
        let name = FileNames.clean(mac)
        return "From " + (name == FileNames.fallback && mac.isEmpty ? "Mac" : name)
    }

    /// Where they are, in this device's words, which `done` tells the Mac (`FileTransfer.place`).
    static func place(mac: String) -> String { "Files › Sill › " + folderName(mac: mac) }

    /// A photo or a video, by its cleaned name's extension (never the sender's `type`): what Save to Photos
    /// takes.
    static func isPhotoOrVideo(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .movie)
    }

    /// The chip's first line for a transfer from the Mac.
    static func incomingTitle(_ i: IncomingFiles, mac: String, device: String) -> String {
        switch i.phase {
        case .picking: return "\(mac)에서 파일을 선택하세요"
        case .asking: return "\(mac)에서 \(what(i.names))(\(i.total < 1000 ? "\(i.total)바이트" : FilesCopy.size(i.total)))를 받으시겠습니까?"
        case .receiving: return "\(mac)에서 \(what(i.names)) 받는 중"
        case .done(let kept):
            return "\(mac)에서 받은 \(what(kept)) 항목을 파일 앱의 Sill 폴더에 저장했습니다."
        case .stopped(let reason, let message, let byPeer, let name):
            return incomingStopped(reason, message: message, byPeer: byPeer, name: name, names: i.names, mac: mac, device: device)
        }
    }

    /// The chip's second line while it runs; nil otherwise.
    static func incomingDetail(_ i: IncomingFiles) -> String? {
        if case .receiving = i.phase { return percent(i.fraction) }
        return nil
    }

    /// A transfer from the Mac that stopped, in the receiver's words; a reason this end has none of its own
    /// for, in the words both ends share (FilesCopy.reasonLine).
    static func incomingStopped(_ reason: String, message: String?, byPeer: Bool, name: String?, names: [String],
                                mac: String, device: String) -> String {
        let file = name.map { "‘\($0)’" } ?? what(names)
        switch FileReason(rawValue: reason) {
        case .cancelled?: return byPeer ? "\(mac)에서 전송을 중단했습니다." : "받기를 중단했습니다."
        case .noRoom? where !byPeer: return "\(file) 저장에 필요한 공간이 이 \(device)에 부족합니다."
        case .cantSave? where !byPeer: return "이 \(device)에 \(file) 저장을 완료하지 못했습니다."
        case .lost?: return "\(file) 수신 중 \(mac) 연결이 끊겼습니다."
        case .stalled?: return "\(mac)에서 파일 전송이 멈췄습니다."
        case .damaged?: return "\(file) 수신 중 일부 데이터가 손상되었습니다."
        case .background?: return "Sill이 백그라운드로 전환되어 받기를 중단했습니다."
        case .locked?: return "\(mac) 잠금으로 전송을 중단했습니다."
        case .off?: return "\(mac)에서 파일 공유를 껐습니다."
        default: return FilesCopy.reasonLine(reason, mac: mac, device: device, name: name, message: message)
        }
    }

    /// Whether a transfer from the Mac's end shows on the chip: not this device's own Decline, nor a question
    /// nobody here answered (nobody looked); every other end does.
    static func incomingEndShown(_ i: IncomingFiles) -> Bool {
        if case .stopped(let reason, _, let byPeer, _) = i.phase, !byPeer,
           reason == FileReason.declined.rawValue || reason == FileReason.noAnswer.rawValue { return false }
        return true
    }

    /// Whether its end is a warning: anything stopped but this device's own Cancel.
    static func incomingWarns(_ i: IncomingFiles) -> Bool {
        if case .stopped(let reason, _, let byPeer, _) = i.phase { return !(reason == FileReason.cancelled.rawValue && !byPeer) }
        return false
    }

    /// What VoiceOver is told as a transfer from the Mac is offered, starts, ends or stops.
    static func incomingAnnouncement(_ i: IncomingFiles, mac: String, device: String) -> String? {
        switch i.phase {
        case .picking: return "\(mac)에서 파일을 선택하세요."
        case .asking: return "\(mac)에서 \(what(i.names)) 전송을 요청했습니다."
        case .receiving: return "\(mac)에서 \(what(i.names)) 받는 중입니다."
        case .done, .stopped: return incomingEndShown(i) ? incomingTitle(i, mac: mac, device: device) : nil
        }
    }

    /// How long the end of a transfer from the Mac stays on the chip: longer than one to it, for Show and Save to
    /// Photos.
    static let incomingResultLifetime = 12.0

    static let accept = "수락"
    static let decline = "거절"
    static let show = "보기"
    static let cancelReceivingSpoken = "받기 취소"
    static let cancelPickSpoken = "파일 요청 취소"

    /// Save to Photos, for the kept files that are photos or videos: "Save to Photos", "Save 3 to Photos".
    static func saveToPhotos(count: Int) -> String { count == 1 ? "사진 앱에 저장" : "사진 앱에 \(count)개 저장" }

    /// What became of Save to Photos, on the chip.
    enum PhotosResult: Equatable {
        case saving
        case saved(Int)
        /// Add-only access refused (or restricted).
        case denied
        /// Photos refused the file (a format it does not take), named.
        case failed(String)
    }

    static func photosLine(_ r: PhotosResult) -> String {
        switch r {
        case .saving: return "사진 앱에 저장 중…"
        case .saved(let n): return n == 1 ? "사진 앱에 저장했습니다." : "사진 앱에 \(n)개를 저장했습니다."
        case .denied: return "사진을 추가하려면 설정 › 개인정보 보호 및 보안 › 사진에서 Sill의 접근을 허용하세요."
        case .failed(let name): return "사진 앱에 ‘\(name)’ 항목을 저장하지 못했습니다."
        }
    }

    /// Which transfer the chip shows when both directions have one: a question from the Mac first (it waits for
    /// the person), then one going to the Mac, then one coming from it, then whichever ended last.
    enum Chip: Equatable { case none, outgoing, incoming }

    static func chip(out: OutgoingFiles?, incoming: IncomingFiles?) -> Chip {
        if let i = incoming, i.phase == .asking || i.phase == .picking { return .incoming }
        if let o = out, !o.isOver { return .outgoing }
        if let i = incoming, !i.isOver { return .incoming }
        let shownIn = incoming.flatMap { incomingEndShown($0) ? $0 : nil }
        switch (out, shownIn) {
        case (let o?, let i?): return i.since > o.since ? .incoming : .outgoing
        case (.some, nil): return .outgoing
        case (nil, .some): return .incoming
        case (nil, nil): return .none
        }
    }

    /// Whether the session's own moves wait: while a transfer either way runs, since it belongs to the
    /// connection it began on (docs/files-plan.md §8.5).
    static func movesWait(out: OutgoingFiles?, incoming: IncomingFiles?) -> Bool {
        OutgoingFiles.holdsMoves(out) || IncomingFiles.holdsMoves(incoming)
    }
}

/// A transfer from the Mac to this device as the chip and the rows show it (DeviceFiles publishes it at each
/// change). Pure, so the words above are checked with it.
struct IncomingFiles: Equatable {
    enum Phase: Equatable {
        /// This device's Get Files asked the Mac, whose Open panel is up: its answer (files, or nothing chosen)
        /// is awaited.
        case picking
        /// Offered by the Mac's person, not asked for here, and Ask Before Receiving Files is on: Accept or
        /// Decline (the Mac's minute runs).
        case asking
        case receiving
        /// Every file kept, by its name as kept, in order.
        case done([String])
        /// Stopped, by this device or the Mac (`byPeer`), with its reason, and the file it was about.
        case stopped(reason: String, message: String?, byPeer: Bool, name: String?)
    }

    /// Unique across offers and picks on this DeviceFiles instance, including reconnects.
    let serial: Int
    var phase: Phase
    /// The offer's names, cleaned as they will be kept (FileNames), in order.
    let names: [String]
    let total: UInt64
    /// What has been written here.
    var written: UInt64
    /// When the phase last changed (systemUptime).
    var since: Double
    /// The files answer this device's own Get Files.
    let asked: Bool
    /// Where kept files go: Documents › From ‹Mac› (SillDocuments), for Show and Save to Photos.
    var folder: URL?

    var isOver: Bool {
        switch phase {
        case .done, .stopped: return true
        case .picking, .asking, .receiving: return false
        }
    }

    /// The share written so far, 0 to 1 (1 once done).
    var fraction: Double {
        if case .done = phase { return 1 }
        return total == 0 ? 0 : min(1, Double(written) / Double(total))
    }

    /// The kept files that are photos or videos (Save to Photos).
    var photos: [String] {
        if case .done(let kept) = phase { return kept.filter(DeviceFilesCopy.isPhotoOrVideo) }
        return []
    }

    /// Whether the session's own moves wait for it: while it runs (asked about, or coming).
    static func holdsMoves(_ i: IncomingFiles?) -> Bool { i.map { !$0.isOver } ?? false }
}

/// This device's outgoing transfer as the chip and the rows show it (DeviceFiles publishes it at each
/// change). Pure, so the words below are checked with it.
struct OutgoingFiles: Equatable {
    enum Phase: Equatable {
        /// Reading the files' sizes (an iCloud file downloads first).
        case preparing
        /// Offered: waiting for the Mac's answer.
        case offering
        case sending
        /// Every byte went: waiting for the Mac's word that it kept them.
        case finishing
        /// The Mac kept every file: its `done` (where, in its words).
        case done(FileTransfer)
        /// Stopped, by this device or the Mac (`byPeer`), with its reason (a string: one from the Mac
        /// this build may not know, shown by `message`), and the file it was about, if one.
        case stopped(reason: String, message: String?, byPeer: Bool, name: String?)
    }

    /// Positive serials belong to DeviceFiles. A negative picker token distinguishes each
    /// local preparation before the selected items are ready for the files queue.
    let serial: Int
    var isLocal: Bool { serial < 0 }
    var phase: Phase
    /// The files' names as sent, in order.
    let names: [String]
    var total: UInt64
    /// What the Mac has written (its acknowledgements).
    var acked: UInt64
    /// When the phase last changed (systemUptime).
    var since: Double

    var isOver: Bool {
        switch phase {
        case .done, .stopped: return true
        case .preparing, .offering, .sending, .finishing: return false
        }
    }

    /// The share written so far, 0 to 1 (1 for a transfer of no bytes once done).
    var fraction: Double {
        if case .done = phase { return 1 }
        return total == 0 ? 0 : min(1, Double(acked) / Double(total))
    }

    /// Whether the session's own moves wait (from Direct Wireless to the network, up to the cable, home from
    /// away; docs/files-plan.md §8.5): while a transfer runs, since it belongs to the connection it was
    /// offered on and a move would end it. A move off a path that is gone never waits.
    static func holdsMoves(_ out: OutgoingFiles?) -> Bool { out.map { !$0.isOver } ?? false }
}

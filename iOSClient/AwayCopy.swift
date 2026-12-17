import Foundation
// In the app StreamProtocol is its own module; the away-copy check compiles this file together with
// Sources/StreamProtocol/HostSettings.swift as one module, where there is nothing to import.
#if canImport(StreamProtocol)
import StreamProtocol
#endif

extension QualityPreset {
    var localizedName: String {
        switch self {
        case .low: "낮음"
        case .efficient: "데이터 절약"
        case .balanced: "균형"
        case .high: "높음"
        case .pro: "전문가"
        case .ultra: "초고화질"
        case .extreme: "최고화질"
        }
    }

    var localizedTitle: String { "\(localizedName) · \(rawValue / 1_000_000) Mbps" }

    static func localizedName(forBitrate bitrate: Int) -> String {
        QualityPreset(rawValue: bitrate)?.localizedName ?? "\(mbps(bitrate)) Mbps"
    }

    static func localizedTitle(forBitrate bitrate: Int) -> String {
        QualityPreset(rawValue: bitrate)?.localizedTitle ?? "사용자 설정 · \(mbps(bitrate)) Mbps"
    }

    static func localizedShortTitle(bitrate: Int, captureScale: Double) -> String {
        "\(localizedName(forBitrate: bitrate)) · \(captureScale >= 1.5 ? "레티나" : "표준")"
    }

    static var localizedFastLinkNote: String {
        "초고화질과 최고화질은 USB 케이블이나 매우 빠른 Wi-Fi가 필요합니다. 화면이 지연되면 화질을 낮추세요."
    }
}

/// Away from home and the link, on the device (docs/remote-bundle-plan.md §5.8, §6.7 and §8): every
/// string the Settings panel and the stream screen show for them, which callout shows, and when the
/// stream screen's line comes and goes (`LinkLine`). Values only ever from the Mac's own state on this
/// connection (`away` and `link` in its kind 16), never a pending pick. Pure (Foundation and
/// StreamProtocol's HostSettings.swift), checked with swiftc (Tests/checks/away-copy).
enum AwayCopy {
    /// "Low · Standard", from the Mac's word.
    static func title(_ bitrate: Int, _ captureScale: Double) -> String {
        QualityPreset.localizedShortTitle(bitrate: bitrate, captureScale: captureScale)
    }

    /// The same for VoiceOver: "Low, Standard", "12 megabits per second, Retina".
    static func spoken(_ bitrate: Int, _ captureScale: Double) -> String {
        let name = QualityPreset(rawValue: bitrate)?.localizedName ?? "\(QualityPreset.mbps(bitrate))메가비트/초"
        return "\(name), \(captureScale >= 1.5 ? "레티나" : "표준")"
    }

    /// A title kept whole on its line ("Low · Standard", "12 Mbps · Retina"): no-break spaces.
    static func whole(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "\u{00A0}")
    }

    // MARK: The panel's header

    /// The header's line under the route line, while the Mac counts this connection as away:
    /// "Away: Low · Standard" while the away quality runs, "Home quality: Pro · Retina (a device at
    /// home is connected)" while it does not; and what VoiceOver adds to the header for it. Nil at
    /// home, and from a Mac that sends no `away` (an older one, SillHost without --remote or --pairing).
    static func headerLine(_ away: AwayQuality?) -> (text: String, spoken: String)? {
        guard let a = away, a.thisConnectionAway else { return nil }
        if a.awayRunning {
            return ("외부 화질: \(whole(title(a.awayBitrate, a.awayCaptureScale)))",
                    ", 외부 화질, \(spoken(a.awayBitrate, a.awayCaptureScale))")
        }
        return ("내부 화질: \(whole(title(a.homeBitrate, a.homeCaptureScale))) (내부 기기 연결 중)",
                ", 내부 기기가 연결되어 내부 화질 \(spoken(a.homeBitrate, a.homeCaptureScale)) 사용 중")
    }

    // MARK: The panel's footnote

    /// Under the stream rows' footer, one of three: away and running; away while a device at home is
    /// connected; at home, from a Mac that sent `away` and whose kind 18 says Remote Access is on. The
    /// qualities kept whole, as in the header, so a wrap never starts a line with "· Standard".
    static func footnote(_ away: AwayQuality?, mac: String, remoteAccessOn: Bool) -> String? {
        guard let a = away else { return nil }
        let home = whole(title(a.homeBitrate, a.homeCaptureScale))
        if a.thisConnectionAway, a.awayRunning {
            return "외부에서는 여기서 선택한 화질로 \(mac)이 스트리밍하며 다음 연결에도 유지됩니다. 같은 네트워크에서는 \(home) 화질로 돌아갑니다."
        }
        if a.thisConnectionAway {
            return "내부 기기가 연결되어 \(mac)이 내부 화질인 \(home)로 스트리밍합니다. 여기서 선택한 화질은 모든 기기가 외부에 있을 때 적용됩니다."
        }
        guard remoteAccessOn else { return nil }
        return "외부에서는 \(mac)이 \(whole(title(a.awayBitrate, a.awayCaptureScale))) 화질로 스트리밍합니다."
    }

    // MARK: The link

    /// A suggestion as the device names it: "Low · Standard" when it changes the resolution, else the
    /// preset's name alone ("Balanced"); and spoken ("Low, Standard", "Balanced").
    static func suggestion(_ link: LinkReport) -> (title: String, spoken: String, change: HostSettingsChange)? {
        guard let bitrate = link.suggestedBitrate else { return nil }
        let change = HostSettingsChange(bitrate: bitrate, captureScale: link.suggestedCaptureScale)
        if let scale = link.suggestedCaptureScale {
            return (title(bitrate, scale), spoken(bitrate, scale), change)
        }
        let name = QualityPreset.localizedName(forBitrate: bitrate)
        return (name, QualityPreset(rawValue: bitrate)?.localizedName ?? "\(QualityPreset.mbps(bitrate))메가비트/초", change)
    }

    /// The callout while the link is behind, and its button. First match wins: away while a device at
    /// home is connected (the Mac keeps the home quality: nothing here would change it); a suggestion;
    /// nothing lower. Nil while the link keeps up, and for "stalled", which is the Mac's alone: a
    /// report of it queues behind the backlog it describes, so it can only arrive once the path is
    /// back, when it is no longer true.
    struct Callout: Equatable {
        let text: String
        /// "Use Low · Standard", spoken "Use Low, Standard", and the change it sends; nil for none.
        let button: Button?
        struct Button: Equatable {
            let title: String
            let spoken: String
            let change: HostSettingsChange
        }
    }

    static func callout(link: LinkReport?, away: AwayQuality?, mac: String) -> Callout? {
        guard let link, link.isBehind else { return nil }
        let quality = QualityPreset.localizedName(forBitrate: link.bitrate)
        if let a = away, a.thisConnectionAway, !a.awayRunning {
            return Callout(text: "현재 연결로는 \(quality) 화질을 전송하기 어렵습니다. 내부 기기가 연결된 동안 \(mac)은 이 화질을 유지합니다.", button: nil)
        }
        if let s = suggestion(link) {
            return Callout(text: "현재 연결로는 \(quality) 화질을 전송하기 어렵습니다. \(whole(s.title)) 화질을 권장합니다.",
                           button: Callout.Button(title: "\(whole(s.title)) 사용", spoken: "\(s.spoken) 사용", change: s.change))
        }
        return Callout(text: "\(mac) 연결 속도가 느려 ‘낮음’ 화질에서도 화면을 원활하게 표시하기 어렵습니다.", button: nil)
    }

    /// The old slow-link callout (the round trip over 250 ms away from home) shows only for a Mac that
    /// sent no `away`, an older one: a Mac that judges the link itself says when it cannot keep up,
    /// and a high round trip with nothing withheld is no reason to lower the quality.
    static func showsRttCallout(away: AwayQuality?, remote: Bool, slowLink: Bool) -> Bool {
        away == nil && remote && slowLink
    }

    /// The stream screen's line while the link is behind: "The link can’t keep up with Pro. Lower it in
    /// Settings." when the panel offers something to pick, else "The link to Mac mini can’t keep up."
    /// `onIPad`: Sill's buttons are away there until asked for, so the line says how to ask (⌃⌥⌘S, two fingers down from the top).
    static func streamLine(link: LinkReport?, away: AwayQuality?, mac: String, onIPad: Bool = false) -> String? {
        guard let c = callout(link: link, away: away, mac: mac), let link else { return nil }
        if c.button != nil {
            let line = "현재 연결로는 \(QualityPreset.localizedName(forBitrate: link.bitrate)) 화질을 유지하기 어렵습니다. 설정에서 화질을 낮추세요."
            return onIPad ? line + " ⌃⌥⌘S나 두 손가락으로 위에서 아래로 쓸어내려 설정을 열 수 있습니다." : line
        }
        return "\(mac) 연결 속도가 스트리밍을 따라가지 못합니다."
    }
}

/// The stream screen's line over time (docs/remote-bundle-plan.md §6.7): it shows as soon as a
/// report of behind arrives, while the Settings panel, the drawer and the pairing overlay are closed
/// (`allowed`); it goes 2 s after the report clears, so a quick flip back does not flicker; and
/// VoiceOver hears it once a spell, as it first shows (a spell ends when the line goes). The linger
/// is for a line on screen only: a report that clears while something is open over the stream, or a
/// lingering line that something covers, ends its spell at once, so closing the panel right after
/// its callout's button never brings up, or speaks, a report that has gone (the review of
/// 2026-09-27).
struct LinkLine: Equatable {
    static let linger = 2.0
    /// The line's text through its spell, the linger included; nil once it has gone.
    private(set) var text: String?
    /// On screen: a text, and nothing open over the stream.
    private(set) var visible = false
    /// When the report cleared, while the line lingers.
    private var clearedAt: Double?
    private var announced = false

    /// A report's line now (nil: none, or not behind), whether nothing is open over the stream, and the
    /// time. Returns the text to announce, once a spell.
    mutating func update(report: String?, allowed: Bool, now: Double) -> String? {
        if let report {
            text = report
            clearedAt = nil
        } else if text != nil {
            let since = clearedAt ?? now
            clearedAt = since
            // Gone at the linger's end, or at once while nothing shows it: the linger keeps a line on
            // screen from flickering, and a line off screen has nothing to keep.
            if now >= since + Self.linger || !allowed {
                text = nil
                clearedAt = nil
                announced = false
            }
        }
        visible = text != nil && allowed
        guard visible, !announced, let t = text else { return nil }
        announced = true
        return t
    }

    /// When to look again: the linger's end, while the line lingers.
    var recheckAt: Double? { clearedAt.map { $0 + Self.linger } }
}

#if os(iOS)
import UIKit

/// H7: the Mac's screenshot on this iPad, through the system share sheet (Save Image, Files, AirDrop, Markup). It asks for
/// no permission and needs no Info.plist key, where saving into Photos asks for add-only access the first time.
enum ScreenshotShare {
    static func present(_ file: URL) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        guard let window = scene?.windows.first(where: \.isKeyWindow), var top = window.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
        sheet.popoverPresentationController?.permittedArrowDirections = []
        top.present(sheet, animated: true)
    }
}
#endif

// Test only: count UIKit idle/PiP notifications without creating an app or media session.
// Input eligibility, binding, debt and presentation permits remain production code.
final class DeviceIdleTimer {
    static let shared = DeviceIdleTimer()
    private(set) var uses = 0
    func used() { uses += 1 }
}

final class PictureInPictureHub {
    static let shared = PictureInPictureHub()
    private(set) var uses = 0
    func used(_ client: AnyObject) { uses += 1 }
}

import Foundation

let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
let small = CGRect(x: 250, y: 100, width: 900, height: 640)
var situation = FullScreenPolicy.Situation()
for window in [screen, small] {
    situation.coversScreen = FullScreenPolicy.offered(window: window, screen: screen)
    precondition(ExternalPictureFit.option(external: false, situation: situation) == nil)
    let expected: ExternalPictureFit = window == screen ? .screen : .window
    precondition(ExternalPictureFit.option(external: true, situation: situation) == expected)
    for key in [\FullScreenPolicy.Situation.tour, \.pairing, \.lockCover, \.offConsoleView, \.linkLine, \.somethingOpen] {
        var busy = situation
        busy[keyPath: key] = true
        precondition(ExternalPictureFit.option(external: true, situation: busy) == nil)
    }
    var stopped = situation
    stopped.streaming = false
    precondition(ExternalPictureFit.option(external: true, situation: stopped) == nil)
}

let fourK = CGSize(width: 3840, height: 2160)
let retina = CGSize(width: 1512, height: 982)
let panes = [screen.size, CGSize(width: 900, height: 596), CGSize(width: 540, height: 820)]
for size in panes {
    let pane = CGRect(origin: .zero, size: size)
    for video in [retina, fourK] {
        let picture = PictureFit.rect(in: pane, videoSize: video, screenScale: 1)
        precondition(pane.insetBy(dx: -0.001, dy: -0.001).contains(picture))
        precondition(abs(picture.midX - pane.midX) < 0.001 && abs(picture.midY - pane.midY) < 0.001)
        precondition(abs(picture.width - pane.width) < 0.001 || abs(picture.height - pane.height) < 0.001)
        precondition(abs(picture.width / picture.height - video.width / video.height) < 0.00001)
        var zoom = StreamZoom()
        zoom.pinch(factor: 2, from: .zero, to: .zero, in: screen.size)
        zoom.reset()
        zoom.resized(to: size)
        for point in [picture.origin, CGPoint(x: picture.midX, y: picture.midY), CGPoint(x: picture.maxX, y: picture.maxY)] {
            precondition(zoom.unzoomedPoint(point, in: size) == point)
        }
        for factor: CGFloat in [2, 1.25, 1.5, 2] {
            for x: CGFloat in [0, 0.5, 1] {
                for y: CGFloat in [0, 0.5, 1] {
                    let anchor = CGPoint(x: x, y: y)
                    zoom.setPictureScale(factor, alignment: anchor, videoRect: picture)
                    precondition(zoom.scale == factor)
                    let edge = CGPoint(x: picture.minX + x * picture.width, y: picture.minY + y * picture.height)
                    let visible = zoom.zoomedPoint(edge, in: size)
                    precondition(pane.insetBy(dx: -0.001, dy: -0.001).contains(visible))
                    let expectedX = size.width / 2 + (x - 0.5) * min(size.width, picture.width * factor)
                    let expectedY = size.height / 2 + (y - 0.5) * min(size.height, picture.height * factor)
                    precondition(abs(visible.x - expectedX) < 0.001 && abs(visible.y - expectedY) < 0.001)
                    let tap = zoom.unzoomedPoint(visible, in: size)
                    precondition(abs((tap.x - picture.minX) / picture.width - x) < 0.00001)
                    precondition(abs((tap.y - picture.minY) / picture.height - y) < 0.00001)
                    precondition(zoom.unzoomedDelta(CGPoint(x: 30, y: -15)) == CGPoint(x: 30 / factor, y: -15 / factor))
                }
            }
            zoom.followTrackpadPointer(.zero, videoRect: picture)
            let topLeft = zoom.zoomedPoint(picture.origin, in: size)
            precondition(pane.insetBy(dx: -0.001, dy: -0.001).contains(topLeft))
        }
        zoom.setPictureScale(1, alignment: .zero, videoRect: .zero)
        precondition(!zoom.isZoomed && zoom.offset == .zero && zoom.pane == size)
    }
}
precondition(PictureFit.rect(in: screen, videoSize: fourK, screenScale: 1) == screen)
print("PASS external fit: display eligibility, protected states, 1512x982 / 3840x2160, resize, 125/150/200%, 9 positions, inverse pointer, scrolling, follow and reset")

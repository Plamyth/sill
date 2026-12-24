import SwiftUI
import PencilKit

enum CanvasPalette {
    static let background = UIColor.black
    static let ink = UIColor.white
    static let link = UIColor.cyan
    static let nodeFill = UIColor.darkGray
    static let nodeText = UIColor.white
}

enum SceneRenderer {
    @MainActor
    static func png(scene: CanvasScene) async -> Data? {
        guard (try? scene.validateNativeInkProjection()) != nil else { return nil }
        guard scene.nodes.allSatisfy(\.hasValidRotation) else { return nil }
        guard let paper = try? CanvasPagePaper.pattern(in:scene) else { return nil }
        let visible = CanvasGroup.visibility(in:scene)
        let drawing: PKDrawing?
        if scene.drawingBase64.isEmpty {
            drawing = nil
        } else {
            guard let data = Data(base64Encoded: scene.drawingBase64),
                  let decoded = try? PKDrawing(data: data) else { return nil }
            drawing = decoded
        }
        let size = CGSize(width: scene.width, height: scene.height)
        let bounds = CGRect(origin: .zero, size: size)
        let scale = UIScreen.main.scale
        let inkImage: UIImage?
        guard drawing != nil || scene.strokes.allSatisfy({ $0.style == nil }) else { return nil }
        if let drawing {
            guard let bitmap = CGContext(data: nil, width: Int(ceil(size.width * scale)),
                height: Int(ceil(size.height * scale)), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            bitmap.scaleBy(x: scale, y: scale)
            await drawing.draw(in: bitmap, frame: bounds, from: bounds, darkUserInterfaceStyle: false)
            guard let rendered = bitmap.makeImage() else { return nil }
            inkImage = UIImage(cgImage: rendered, scale: scale, orientation: .up)
        } else { inkImage = nil }
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { context in
            CanvasPalette.background.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let cg = context.cgContext
            if paper == .grid {
                cg.setStrokeColor(UIColor.white.withAlphaComponent(0.15).cgColor)
                cg.setLineWidth(1)
                for (a,b) in CanvasPagePaper.gridLines(width:scene.width,height:scene.height) {
                    cg.move(to:CGPoint(x:a.x,y:a.y)); cg.addLine(to:CGPoint(x:b.x,y:b.y))
                }
                cg.strokePath()
            }
            cg.setLineWidth(4)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 1)
            if let inkImage {
                inkImage.draw(in: bounds)
            } else {
                for stroke in scene.strokes {
                    for points in stroke.visiblePointSegments {
                        guard let first = points.first else { continue }
                        cg.move(to: CGPoint(x: first.x, y: first.y))
                        for point in points.dropFirst() {
                            cg.addLine(to: CGPoint(x: point.x, y: point.y))
                        }
                        cg.strokePath()
                    }
                }
            }
            for link in scene.links where visible.linkIDs.contains(link.id) {
                guard let endpoints = scene.linkEndpoints(link) else { continue }
                let from = endpoints.from, to = endpoints.to
                let a = CGPoint(x: from.x, y: from.y)
                let b = CGPoint(x: to.x, y: to.y)
                cg.setStrokeColor(CanvasPalette.link.cgColor)
                cg.setLineWidth(4)
                cg.move(to: a); cg.addLine(to: b); cg.strokePath()
                let angle = atan2(b.y - a.y, b.x - a.x)
                let wing = CGFloat.pi / 7
                for sign in [-1.0,1.0] {
                    let end = CGPoint(x: b.x - 18 * cos(angle + sign * wing),
                                      y: b.y - 18 * sin(angle + sign * wing))
                    cg.move(to: b); cg.addLine(to: end); cg.strokePath()
                }
            }
            for node in scene.nodes where visible.nodeIDs.contains(node.id) {
                let frame = CGRect(x: node.frame.x, y: node.frame.y,
                                   width: node.frame.width, height: node.frame.height)
                cg.saveGState()
                cg.translateBy(x:node.frame.center.x,y:node.frame.center.y)
                cg.rotate(by:node.rotationRadians)
                cg.translateBy(x:-node.frame.center.x,y:-node.frame.center.y)
                CanvasPalette.nodeFill.setFill()
                if node.kind == .note { UIBezierPath(roundedRect: frame, cornerRadius: 14).fill() }
                let color = node.confidence == .proposal ? UIColor.systemOrange : CanvasPalette.link
                color.setStroke()
                let outline: UIBezierPath
                if node.kind == .ellipse { outline = UIBezierPath(ovalIn:frame) }
                else if node.kind == .line {
                    outline = UIBezierPath()
                    outline.move(to:CGPoint(x:frame.minX,y:frame.midY))
                    outline.addLine(to:CGPoint(x:frame.maxX,y:frame.midY))
                } else if node.kind == .note { outline = UIBezierPath(roundedRect:frame,cornerRadius:14) }
                else { outline = UIBezierPath(rect:frame) }
                outline.lineWidth = 3
                outline.stroke()
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 26, weight: .medium),
                    .foregroundColor: CanvasPalette.nodeText
                ]
                (node.text as NSString).draw(in: frame.insetBy(dx: 16, dy: 16), withAttributes: attributes)
                cg.restoreGState()
            }
            let annotationFrames = scene.annotationFrames
            for note in scene.annotations where visible.annotationIDs.contains(note.id) {
                guard let placement = annotationFrames[note.id] else { continue }
                let frame = CGRect(x:placement.x,y:placement.y,width:placement.width,height:placement.height)
                cg.saveGState()
                cg.clip(to:frame)
                UIColor.systemYellow.withAlphaComponent(0.85).setFill()
                UIBezierPath(roundedRect: frame, cornerRadius: 10).fill()
                (note.text as NSString).draw(in: frame.insetBy(dx: 10, dy: 10), withAttributes:
                    [.font: UIFont.systemFont(ofSize: 20), .foregroundColor: UIColor.black])
                cg.restoreGState()
            }
        }
        return image.pngData()
    }
}

/// Launch arguments that only a paired Mac's developer tools can pass: they prove a real save from
/// this iPad without touching its screen. An ordinary launch has none of them.
enum CanvasLaunch {
    static let opensCanvas = ProcessInfo.processInfo.arguments.contains("-CCROpenCanvas")

    /// Saves a throwaway drawing to the vault, reads it back, saves over it, and checks that a stale save is refused.
    @MainActor static func checkSaveWhenAsked() async {
        guard ProcessInfo.processInfo.arguments.contains("-CCRCanvasSaveCheck") else { return }
        func say(_ text: String) { print("CANVASCHECK " + text); fflush(stdout) }
        guard let paired = CanvasRelay.loadConnection() else { say("FAIL no paired relay"); return }
        let relay = CanvasRelay(address:paired.address,token:paired.token)
        var scene = CanvasScene()
        scene.schemaVersion = 3
        scene.revision = 1
        scene.nodes = [CanvasNode(id:UUID(),kind:.ellipse,frame:CanvasRect(x:200,y:200,width:400,height:200),
                                  text:"저장 점검",confidence:.confirmed,sourceStrokeIds:[])]
        say("id \(scene.id.uuidString.lowercased())")
        do {
            guard let image = await SceneRenderer.png(scene:scene) else { say("FAIL picture"); return }
            let first = try await relay.saveVaultCanvas(scene:scene,imagePNG:image,baseSha256:nil)
            let back = try await relay.vaultCanvas(id:scene.id)
            guard back?.noteSha256 == first.noteSha256, back?.sceneSha256 == first.sceneSha256 else { say("FAIL readback"); return }
            say("saved and read back")
            scene.revision = 2
            scene.nodes[0].text = "저장 점검 2"
            let second = try await relay.saveVaultCanvas(scene:scene,imagePNG:image,baseSha256:first.noteSha256)
            guard second.noteSha256 != first.noteSha256 else { say("FAIL second save"); return }
            say("saved again")
            scene.revision = 3
            do {
                _ = try await relay.saveVaultCanvas(scene:scene,imagePNG:image,baseSha256:first.noteSha256)
                say("FAIL stale save accepted")
            } catch { say("stale save refused \((error as NSError).code)") }
            var document = try CanvasDocument(legacy:CanvasScene())
            _ = try document.addBlankPage(after:document.activePageID,expectedRevision:document.revision)
            say("document \(document.id.uuidString.lowercased())")
            var previews: [UUID:Data] = [:]
            for page in document.pages { previews[page.id] = await SceneRenderer.png(scene:page) }
            let bytes = try document.bytes()
            let saved = try await relay.saveVaultDocument(documentJSON:bytes,previews:previews,base:nil,isCurrent:{ true })
            guard saved.documentJSON == bytes, saved.summary.pages.count == 2 else { say("FAIL document readback"); return }
            say("two-page document saved and read back")
            say("PASS")
        } catch { say("FAIL \((error as NSError).domain) \((error as NSError).code) \(error.localizedDescription)") }
    }
}

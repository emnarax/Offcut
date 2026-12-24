#if DEBUG
import SwiftUI
import UIKit

/// Test-only: opens a chosen screen on a drawn sample picture, or renders every look to a contact sheet.
/// Driven by the OFFCUT_SCREEN environment variable in the simulator. Not compiled into the release app.
@MainActor
enum SelfCheck {
    static let screen = ProcessInfo.processInfo.environment["OFFCUT_SCREEN"]
    private static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    static func sample(_ w: Int = 1500, _ h: Int = 2000) -> CGImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1; f.opaque = true; f.preferredRange = .standard
        let W = CGFloat(w), H = CGFloat(h)
        return UIGraphicsImageRenderer(size: CGSize(width: W, height: H), format: f).image { r in
            let c = r.cgContext
            let g = CGGradient(colorsSpace: sRGB, colors: [RGBA(hex: 0x3F7FC4).cg, RGBA(hex: 0xF6C99A).cg] as CFArray, locations: [0, 1])!
            c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: H * 0.7), options: [.drawsAfterEndLocation])
            for (i, hex) in [UInt32(0x6D8BA8), 0x476A55, 0x2C4A33].enumerated() {
                let y = H * (0.5 + 0.13 * CGFloat(i)), p = CGMutablePath()
                p.move(to: CGPoint(x: 0, y: H)); p.addLine(to: CGPoint(x: 0, y: y))
                for k in 0...30 { p.addLine(to: CGPoint(x: W * CGFloat(k) / 30, y: y + sin(CGFloat(k) * 0.55 + CGFloat(i) * 2) * H * 0.035)) }
                p.addLine(to: CGPoint(x: W, y: H)); p.closeSubpath()
                c.setFillColor(RGBA(hex: hex).cg); c.addPath(p); c.fillPath()
            }
            for (s, x, y, z) in [("🌻", 0.2, 0.72, 0.26), ("🏠", 0.62, 0.5, 0.3), ("🦊", 0.5, 0.8, 0.3), ("☀️", 0.72, 0.08, 0.18)] as [(String, CGFloat, CGFloat, CGFloat)] {
                (s as NSString).draw(at: CGPoint(x: x * W - z * W / 2, y: y * H - z * W / 2), withAttributes: [.font: UIFont.systemFont(ofSize: z * W)])
            }
        }.cgImage!
    }

    static func openIfAsked(_ library: ProjectLibrary) -> Editor? {
        guard let s = screen, s != "home", s != "sheet" else { return nil }
        let e = library.open(photo: sample())
        Task {
            try? await Task.sleep(for: .seconds(2))
            switch s {
            case "layers":
                e.addText("Hello there"); e.update { if case .text(var t) = $0.content { t.bend = 0.35; t.strokeWidth = 0.05; t.strokeColor = .black; $0.content = .text(t) } }
                e.addShape(.heart); e.update { $0.center.y += 420; $0.outline = 0.5; $0.shadow = 0.6; $0.rotation = 0.3 }
            case "crop": e.open(.crop); e.angle = 0.12; e.redraw()
            case "retouch", "reshape", "draw", "cutout":
                e.open(Tool(rawValue: s)!)
                stroke(e, s)
            case "effects": e.update { $0.effect = EffectSetting(id: "cmyk") }; e.open(.effects)
            case "filters": e.update { $0.filter = "cine" }; e.open(.filters)
            case "canvas": e.change { $0.crop(to: Rect(200, 500, 1000, 1200)) }; e.open(.canvas); e.change { $0.background = .blur(0.5); $0.resizeCanvas(to: Vec(1500, 1500)) }
            case "stickers": e.sheet = .stickers
            case "export": e.sheet = .export
            default: if let t = Tool(rawValue: s) { e.open(t) }
            }
        }
        return e
    }

    private static func stroke(_ e: Editor, _ s: String) {
        guard let x = e.session else { return }
        let w = Double(x.pixels.width), h = Double(x.pixels.height)
        if s == "cutout" {
            let ring = (0..<60).map { i in Vec(w * (0.5 + 0.2 * cos(Double(i) / 60 * 2 * .pi)), h * (0.8 + 0.12 * sin(Double(i) / 60 * 2 * .pi))) }
            x.down(ring[0], canvas: ring[0], radius: 10); x.up(ring[59], polygon: ring)
        } else {
            if s == "reshape" {
                for (k, p) in [(WarpKind.grow, Vec(0.5, 0.8)), (.shrink, Vec(0.2, 0.72)), (.twist, Vec(0.62, 0.5))] {
                    x.warp = k
                    let q = Vec(p.x * w, p.y * h)
                    x.down(q, canvas: q, radius: w * 0.2); for _ in 0..<25 { x.hold(q, radius: w * 0.2) }; x.up(q, polygon: [])
                }
                e.redraw(); return
            }
            if s == "retouch" {
                for p in [Vec(0.72, 0.08), Vec(0.2, 0.72)] {
                    let q = Vec(p.x * w, p.y * h)
                    x.down(q, canvas: q, radius: w * 0.135); x.up(q, polygon: [])
                }
                e.redraw(); return
            }
            for row in 0..<3 {
                let y = h * (0.3 + 0.2 * Double(row))
                if s == "draw" { x.kind = [.neon, .rainbow, .stars][row] }
                x.down(Vec(w * 0.2, y), canvas: Vec(w * 0.2, y), radius: w * 0.05)
                for i in 1...30 { let p = Vec(w * (0.2 + 0.02 * Double(i)), y); x.move(p, canvas: p, radius: w * 0.05) }
                x.up(Vec(w * 0.8, y), polygon: [])
            }
        }
        e.redraw()
    }

    /// Every effect, filter, blend mode, frame and adjustment, each labelled, plus checks on the results.
    static func contactSheet() {
        var log: [String] = [], tiles: [(String, CGImage)] = []
        let store = ImageStore(folder: docs.appendingPathComponent("check")), photo = sample(), size = Vec(1500, 2000)
        let id = store.add(photo, opaque: true), r = Renderer(store: store)
        var base = Layer(name: "Photo", content: .image(id: id, size: size), center: size * 0.5)
        base.locked = true
        let plainDoc = Document(size: size, layers: [base])
        func shot(_ name: String, _ d: Document) {
            let t = Date()
            guard let cg = r.export(d, scale: 0.12) else { log.append("FAIL \(name): nothing rendered"); return }
            log.append("\(name) \(Int(Date().timeIntervalSince(t) * 1000)) ms")
            tiles.append((name, cg))
        }
        func differs(_ a: CGImage, _ b: CGImage) -> Int {
            let p = PixelBuffer(a), q = PixelBuffer(b); var s = 0
            for i in 0..<min(p.byteCount, q.byteCount) { s += abs(Int(p.data[i]) - Int(q.data[i])) }
            return s * 100 / max(1, p.byteCount)
        }
        func looked(_ name: String, _ f: (inout Layer) -> Void) { var d = plainDoc; f(&d.layers[0]); shot(name, d) }
        shot("plain", plainDoc)
        if let first = tiles.first?.1 {
            let k = PixelBuffer(photo, width: first.width, height: first.height).cgImage!
            log.append("plain vs source difference \(differs(first, k)) (hundredths of a level)")
        }
        let plain = tiles.first?.1
        for e in EffectInfo.all { looked("fx " + e.id) { $0.effect = EffectSetting(id: e.id) }; if let p = plain, let l = tiles.last, differs(p, l.1) < 30 { log.append("FAIL fx \(e.id): no visible change") } }
        for f in FilterPreset.all { looked(f.id) { $0.filter = f.id } }
        for a in AdjustKey.allCases { looked("adj \(a.rawValue)") { $0.adjust[a] = 0.8 }; if let p = plain, let l = tiles.last, differs(p, l.1) < 5 { log.append("FAIL adj \(a.rawValue): no visible change") } }
        for f in FrameKind.allCases { var d = plainDoc; d.frame = FrameStyle(kind: f); shot("frame \(f.rawValue)", d) }
        for b in BlendMode.allCases {
            var d = plainDoc
            var l = Layer(name: "s", content: .shape(ShapeStyle(shape: .star, fill: RGBA(hex: 0xFF4B33), size: Vec(1200, 1200))), center: size * 0.5)
            l.blend = b; d.layers.append(l); shot("blend \(b.rawValue)", d)
        }
        looked("tilt") { $0.tiltX = 0.7; $0.tiltY = -0.4 }
        looked("corners") { $0.radius = 0.4 }
        looked("shrunk outline") { $0.scale = 0.6; $0.radius = 0.3; $0.outline = 0.5; $0.outlineColor = RGBA(hex: 0x3D7BFF); $0.shadow = 0.8 }
        var g = plainDoc; g.background = .gradient(RGBA(hex: 0xFF9F1C), RGBA(hex: 0xFF6FB5), angle: 0.6); g.layers[0].scale = 0.7; shot("gradient", g)

        let cols = 9, tw = 180, th = 262, rows = (tiles.count + cols - 1) / cols
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        let sheet = UIGraphicsImageRenderer(size: CGSize(width: cols * tw, height: rows * th), format: f).image { c in
            UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: cols * tw, height: rows * th))
            for (i, t) in tiles.enumerated() {
                let x = i % cols * tw, y = i / cols * th
                (t.0 as NSString).draw(at: CGPoint(x: x + 2, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
                UIImage(cgImage: t.1).draw(in: CGRect(x: x, y: y + 18, width: t.1.width, height: t.1.height))
            }
        }
        try? sheet.pngData()?.write(to: docs.appendingPathComponent("sheet.png"))
        log.append("DONE \(tiles.count) tiles")
        try? log.joined(separator: "\n").write(to: docs.appendingPathComponent("check.txt"), atomically: true, encoding: .utf8)
    }
}
#endif

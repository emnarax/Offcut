import UIKit

/// Draws text, shapes and frames. Results are plain images that the renderer treats like photos.
enum Raster {
    private static func image(_ size: CGSize, _ draw: (CGContext) -> Void) -> CGImage? {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1; f.opaque = false; f.preferredRange = .standard
        let s = CGSize(width: max(1, size.width.rounded(.up)), height: max(1, size.height.rounded(.up)))
        return UIGraphicsImageRenderer(size: s, format: f).image { draw($0.cgContext) }.cgImage
    }

    // MARK: Text

    private static func font(_ t: TextStyle) -> UIFont { UIFont(name: t.font, size: t.size) ?? .boldSystemFont(ofSize: t.size) }

    private static func attributes(_ t: TextStyle, stroke: Bool) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.alignment = t.align == .left ? .left : (t.align == .right ? .right : .center)
        p.lineSpacing = max(0, t.lineSpacing) * t.size
        if t.lineSpacing < 0 { p.lineHeightMultiple = 1 + t.lineSpacing }
        var a: [NSAttributedString.Key: Any] = [.font: font(t), .paragraphStyle: p, .kern: t.tracking * t.size]
        if stroke {
            a[.strokeWidth] = t.strokeWidth * 200      // percent of the font size, doubled: half hides under the fill
            a[.strokeColor] = t.strokeColor.ui
            a[.foregroundColor] = t.strokeColor.ui
        } else { a[.foregroundColor] = t.color.ui }
        return a
    }

    private static func margin(_ t: TextStyle) -> CGFloat { t.size * (0.22 + t.strokeWidth) }

    private struct Glyph { let text: String; let center: CGPoint; let angle: CGFloat; let size: CGSize }

    /// Letters set around a circle. Positive bends arch upward.
    private static func arc(_ t: TextStyle) -> ([Glyph], CGRect) {
        let a = attributes(t, stroke: false)
        let lines = t.text.components(separatedBy: "\n").map { l in l.map { c in (String(c), (String(c) as NSString).size(withAttributes: a)) } }
        let widest = max(1, lines.map { $0.reduce(0) { $0 + $1.1.width } }.max() ?? 1)
        let h = font(t).lineHeight * (1 + t.lineSpacing)
        let sweep = CGFloat(abs(t.bend)) * 1.9 * .pi, up: CGFloat = t.bend >= 0 ? 1 : -1
        let radius = widest / max(0.05, sweep)
        var out: [Glyph] = [], box = CGRect.null
        for (row, l) in lines.enumerated() {
            let r = max(h * 0.5, radius + up * h * (CGFloat(lines.count - 1) / 2 - CGFloat(row)))
            var x = -l.reduce(0) { $0 + $1.1.width } / 2
            for (s, size) in l {
                let th = (x + size.width / 2) / radius
                x += size.width
                let c = CGPoint(x: sin(th) * r, y: up * (radius - cos(th) * r))
                out.append(Glyph(text: s, center: c, angle: up * th, size: size))
                let d = hypot(size.width, size.height) / 2
                box = box.union(CGRect(x: c.x - d, y: c.y - d, width: 2 * d, height: 2 * d))
            }
        }
        return (out, box.isNull ? CGRect(x: 0, y: 0, width: 10, height: 10) : box)
    }

    static func textSize(_ t: TextStyle) -> Vec {
        let m = margin(t) * 2
        if abs(t.bend) > 0.02 { let b = arc(t).1; return Vec(Double(b.width + m), Double(b.height + m)) }
        let s = NSAttributedString(string: t.text.isEmpty ? " " : t.text, attributes: attributes(t, stroke: false))
            .boundingRect(with: CGSize(width: 100_000, height: 100_000), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        return Vec(Double(ceil(s.width) + m), Double(ceil(s.height) + m))
    }

    static func text(_ t: TextStyle, scale: Double) -> CGImage? {
        let size = textSize(t).cgSize, m = margin(t), all = CGRect(origin: .zero, size: size)
        return image(CGSize(width: size.width * scale, height: size.height * scale)) { c in
            c.scaleBy(x: scale, y: scale)
            if t.plate > 0 {
                var col = t.plateColor; col.a = t.plate
                let r = all.insetBy(dx: t.size * 0.03, dy: t.size * 0.03)
                c.setFillColor(col.cg)
                c.addPath(CGPath(roundedRect: r, cornerWidth: min(t.size * 0.18, r.width / 2), cornerHeight: min(t.size * 0.18, r.height / 2), transform: nil))
                c.fillPath()
            }
            let draw: (Bool) -> Void = { stroke in
                let a = attributes(t, stroke: stroke)
                if abs(t.bend) > 0.02 {
                    let (glyphs, box) = arc(t)
                    for g in glyphs {
                        c.saveGState()
                        c.translateBy(x: g.center.x - box.minX + m, y: g.center.y - box.minY + m)
                        c.rotate(by: g.angle)
                        (g.text as NSString).draw(at: CGPoint(x: -g.size.width / 2, y: -g.size.height / 2), withAttributes: a)
                        c.restoreGState()
                    }
                } else {
                    NSAttributedString(string: t.text, attributes: a)
                        .draw(with: all.insetBy(dx: m, dy: m), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                }
            }
            if t.strokeWidth > 0 { draw(true) }
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            draw(false)
            if let end = t.color2, let g = CGGradient(colorsSpace: sRGB, colors: [t.color.cg, end.cg] as CFArray, locations: [0, 1]) {
                c.setBlendMode(.sourceAtop)
                c.drawLinearGradient(g, start: CGPoint(x: 0, y: m), end: CGPoint(x: 0, y: size.height - m), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            }
            c.endTransparencyLayer()
        }
    }

    // MARK: Shapes

    static func shapeSize(_ s: ShapeStyle) -> Vec {
        let p = s.strokeWidth * max(s.size.x, s.size.y)
        return Vec(s.size.x + p + 4, s.size.y + p + 4)
    }

    static func shape(_ s: ShapeStyle, scale: Double) -> CGImage? {
        let full = shapeSize(s).cgSize, line = s.strokeWidth * max(s.size.x, s.size.y)
        return image(CGSize(width: full.width * scale, height: full.height * scale)) { c in
            c.scaleBy(x: scale, y: scale)
            let r = CGRect(x: (full.width - s.size.x) / 2, y: (full.height - s.size.y) / 2, width: s.size.x, height: s.size.y)
            let path = s.shape.path.cgPath(in: r)
            if s.filled {
                c.saveGState()
                c.addPath(path); c.clip()
                if let b = s.fill2, let g = CGGradient(colorsSpace: sRGB, colors: [s.fill.cg, b.cg] as CFArray, locations: [0, 1]) {
                    c.drawLinearGradient(g, start: r.origin, end: CGPoint(x: r.maxX, y: r.maxY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                } else { c.setFillColor(s.fill.cg); c.fill(r.insetBy(dx: -line, dy: -line)) }
                c.restoreGState()
            }
            if line > 0 {
                c.addPath(path); c.setLineJoin(.round); c.setLineWidth(line); c.setStrokeColor(s.strokeColor.cg); c.strokePath()
            }
        }
    }

    // MARK: Frames

    static func frame(_ f: FrameStyle, _ size: CGSize) -> CGImage? {
        let u = min(size.width, size.height), w = u * (0.01 + 0.12 * f.width), all = CGRect(origin: .zero, size: size)
        return image(size) { c in
            c.setFillColor(f.color.cg); c.setStrokeColor(f.color.cg)
            func hole(_ p: CGPath) { c.addRect(all); c.addPath(p); c.fillPath(using: .evenOdd) }
            func rounded(_ r: CGRect, _ k: CGFloat) -> CGPath {
                let k = min(k, min(r.width, r.height) / 2)
                return CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil)
            }
            switch f.kind {
            case .line: hole(CGPath(rect: all.insetBy(dx: w, dy: w), transform: nil))
            case .inset: c.setLineWidth(max(1, w * 0.22)); c.stroke(all.insetBy(dx: w * 1.1, dy: w * 1.1))
            case .rounded: hole(rounded(all.insetBy(dx: w, dy: w), w * 1.6))
            case .polaroid: hole(CGPath(rect: CGRect(x: w, y: w, width: size.width - 2 * w, height: size.height - w * 4.2), transform: nil))
            case .film:
                let wide = size.width >= size.height, band = w * 1.5, L = wide ? size.width : size.height, S = wide ? size.height : size.width
                let holes = CGMutablePath(), hw = band * 0.42, n = max(4, Int(L / (band * 1.05)))
                for i in 0..<n {
                    let x = (CGFloat(i) + 0.5) / CGFloat(n) * L - hw / 2
                    for y in [band * 0.24, S - band * 0.76] {
                        let r = wide ? CGRect(x: x, y: y, width: hw, height: band * 0.52) : CGRect(x: y, y: x, width: band * 0.52, height: hw)
                        holes.addPath(rounded(r, hw * 0.2))
                    }
                }
                for s in [0, S - band] { holes.addRect(wide ? CGRect(x: 0, y: s, width: L, height: band) : CGRect(x: s, y: 0, width: band, height: L)) }
                c.addPath(holes); c.fillPath(using: .evenOdd)
            case .corners:
                let r = all.insetBy(dx: w, dy: w), l = u * 0.14
                c.setLineWidth(max(1, w * 0.35))
                for (x, sx) in [(r.minX, CGFloat(1)), (r.maxX, CGFloat(-1))] { for (y, sy) in [(r.minY, CGFloat(1)), (r.maxY, CGFloat(-1))] {
                    c.move(to: CGPoint(x: x + sx * l, y: y)); c.addLine(to: CGPoint(x: x, y: y)); c.addLine(to: CGPoint(x: x, y: y + sy * l))
                } }
                c.strokePath()
            case .torn:
                let p = CGMutablePath(), step = u * 0.012
                var rng: UInt32 = 77
                func jitter() -> CGFloat { rng = rng &* 1664525 &+ 1013904223; return w * (0.55 + 0.6 * CGFloat(rng >> 16) / 65535) }
                var pts: [CGPoint] = []
                for x in stride(from: w, to: size.width - w, by: step) { pts.append(CGPoint(x: x, y: jitter())) }
                for y in stride(from: w, to: size.height - w, by: step) { pts.append(CGPoint(x: size.width - jitter(), y: y)) }
                for x in stride(from: size.width - w, to: w, by: -step) { pts.append(CGPoint(x: x, y: size.height - jitter())) }
                for y in stride(from: size.height - w, to: w, by: -step) { pts.append(CGPoint(x: jitter(), y: y)) }
                p.addLines(between: pts); p.closeSubpath(); hole(p)
            }
        }
    }
}

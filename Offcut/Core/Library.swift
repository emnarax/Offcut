import Foundation

// Built-in shapes, collage layouts and light overlays. All of it is drawn by code, so the app
// ships no downloaded artwork.

enum PathStep: Equatable { case move(Vec), line(Vec), curve(Vec, Vec, Vec), close }

enum ShapeKind: String, Codable, CaseIterable, Hashable {
    case circle, square, roundedSquare, triangle, diamond, pentagon, hexagon, ring
    case heart, star, burst, sparkle, flower, cloud, bolt, drop, moon, sun
    case arrow, chevron, cross, check, line, wave
    case bubble, thought, tag, ribbon

    static let callouts: [ShapeKind] = [.bubble, .thought, .tag, .ribbon]
    static let marks: [ShapeKind] = [.arrow, .chevron, .cross, .check, .line, .wave]
    static let basics: [ShapeKind] = [.circle, .square, .roundedSquare, .triangle, .diamond, .pentagon, .hexagon, .ring]
    static let decor: [ShapeKind] = [.heart, .star, .burst, .sparkle, .flower, .cloud, .bolt, .drop, .moon, .sun]

    var title: String { self == .roundedSquare ? "Rounded" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// A path in the unit square, y down.
    var path: [PathStep] {
        switch self {
        case .circle: return Self.ellipse(Vec(0.5, 0.5), 0.5, 0.5)
        case .square: return Self.poly([Vec(0, 0), Vec(1, 0), Vec(1, 1), Vec(0, 1)])
        case .roundedSquare: return Self.round(Rect(0, 0, 1, 1), 0.2)
        case .triangle: return Self.poly([Vec(0.5, 0.04), Vec(1, 0.94), Vec(0, 0.94)])
        case .diamond: return Self.poly([Vec(0.5, 0), Vec(1, 0.5), Vec(0.5, 1), Vec(0, 0.5)])
        case .pentagon: return Self.radial(5) { _ in 0.5 }
        case .hexagon: return Self.radial(6) { _ in 0.5 }
        case .ring: return Self.ellipse(Vec(0.5, 0.5), 0.5, 0.5) + Self.ellipse(Vec(0.5, 0.5), 0.34, 0.34, reversed: true)
        case .star: return Self.radial(10) { $0 % 2 == 0 ? 0.5 : 0.22 }
        case .burst: return Self.radial(32) { $0 % 2 == 0 ? 0.5 : 0.41 }
        case .sun: return Self.radial(24) { $0 % 2 == 0 ? 0.5 : 0.34 }
        case .heart:
            return [.move(Vec(0.5, 0.95)), .curve(Vec(0.1, 0.65), Vec(0, 0.45), Vec(0, 0.3)),
                    .curve(Vec(0, 0.13), Vec(0.12, 0.05), Vec(0.26, 0.05)), .curve(Vec(0.37, 0.05), Vec(0.46, 0.12), Vec(0.5, 0.22)),
                    .curve(Vec(0.54, 0.12), Vec(0.63, 0.05), Vec(0.74, 0.05)), .curve(Vec(0.88, 0.05), Vec(1, 0.13), Vec(1, 0.3)),
                    .curve(Vec(1, 0.45), Vec(0.9, 0.65), Vec(0.5, 0.95)), .close]
        case .sparkle:
            let c = Vec(0.5, 0.5)
            return [.move(Vec(0.5, 0)), .curve(Vec(0.54, 0.36), Vec(0.64, 0.46), Vec(1, 0.5)), .curve(Vec(0.64, 0.54), Vec(0.54, 0.64), Vec(c.x, 1)),
                    .curve(Vec(0.46, 0.64), Vec(0.36, 0.54), Vec(0, 0.5)), .curve(Vec(0.36, 0.46), Vec(0.46, 0.36), Vec(0.5, 0)), .close]
        case .flower:
            return (0..<6).flatMap { i -> [PathStep] in
                let a = Double(i) / 6 * 2 * .pi
                return Self.ellipse(Vec(0.5 + cos(a) * 0.27, 0.5 + sin(a) * 0.27), 0.22, 0.22)
            } + Self.ellipse(Vec(0.5, 0.5), 0.24, 0.24)
        case .cloud:
            return [.move(Vec(0.22, 0.82)), .curve(Vec(-0.02, 0.82), Vec(-0.04, 0.5), Vec(0.18, 0.47)),
                    .curve(Vec(0.18, 0.2), Vec(0.55, 0.1), Vec(0.64, 0.34)), .curve(Vec(0.82, 0.24), Vec(0.92, 0.38), Vec(0.86, 0.5)),
                    .curve(Vec(1.06, 0.56), Vec(1.02, 0.82), Vec(0.8, 0.82)), .close]
        case .bolt: return Self.poly([Vec(0.6, 0), Vec(0.18, 0.56), Vec(0.46, 0.56), Vec(0.36, 1), Vec(0.84, 0.4), Vec(0.54, 0.4)])
        case .drop:
            return [.move(Vec(0.5, 0)), .curve(Vec(0.6, 0.24), Vec(0.86, 0.42), Vec(0.86, 0.66)), .curve(Vec(0.86, 0.86), Vec(0.7, 1), Vec(0.5, 1)),
                    .curve(Vec(0.3, 1), Vec(0.14, 0.86), Vec(0.14, 0.66)), .curve(Vec(0.14, 0.42), Vec(0.4, 0.24), Vec(0.5, 0)), .close]
        case .moon:
            return [.move(Vec(0.66, 0.02)), .curve(Vec(0.3, 0.02), Vec(0.04, 0.24), Vec(0.04, 0.52)), .curve(Vec(0.04, 0.8), Vec(0.28, 0.99), Vec(0.56, 0.99)),
                    .curve(Vec(0.74, 0.99), Vec(0.88, 0.9), Vec(0.97, 0.76)), .curve(Vec(0.6, 0.82), Vec(0.38, 0.36), Vec(0.66, 0.02)), .close]
        case .arrow: return Self.poly([Vec(0, 0.38), Vec(0.58, 0.38), Vec(0.58, 0.14), Vec(1, 0.5), Vec(0.58, 0.86), Vec(0.58, 0.62), Vec(0, 0.62)])
        case .chevron: return Self.poly([Vec(0.2, 0), Vec(0.5, 0), Vec(0.9, 0.5), Vec(0.5, 1), Vec(0.2, 1), Vec(0.6, 0.5)])
        case .cross:
            let a = 0.16
            return Self.poly([Vec(a, 0), Vec(0.5, 0.5 - a), Vec(1 - a, 0), Vec(1, a), Vec(0.5 + a, 0.5), Vec(1, 1 - a), Vec(1 - a, 1),
                              Vec(0.5, 0.5 + a), Vec(a, 1), Vec(0, 1 - a), Vec(0.5 - a, 0.5), Vec(0, a)])
        case .check: return Self.poly([Vec(0, 0.55), Vec(0.14, 0.4), Vec(0.37, 0.62), Vec(0.86, 0.12), Vec(1, 0.27), Vec(0.37, 0.9)])
        case .line: return Self.round(Rect(0, 0.46, 1, 0.08), 0.04)
        case .wave:
            return [.move(Vec(0, 0.42)), .curve(Vec(0.17, 0.1), Vec(0.33, 0.1), Vec(0.5, 0.42)), .curve(Vec(0.67, 0.74), Vec(0.83, 0.74), Vec(1, 0.42)),
                    .line(Vec(1, 0.58)), .curve(Vec(0.83, 0.9), Vec(0.67, 0.9), Vec(0.5, 0.58)), .curve(Vec(0.33, 0.26), Vec(0.17, 0.26), Vec(0, 0.58)), .close]
        case .bubble:
            return [.move(Vec(0.18, 0.06)), .line(Vec(0.82, 0.06)), .curve(Vec(0.94, 0.06), Vec(1, 0.14), Vec(1, 0.24)), .line(Vec(1, 0.56)),
                    .curve(Vec(1, 0.68), Vec(0.94, 0.74), Vec(0.82, 0.74)), .line(Vec(0.44, 0.74)), .line(Vec(0.2, 0.96)), .line(Vec(0.24, 0.74)),
                    .line(Vec(0.18, 0.74)), .curve(Vec(0.06, 0.74), Vec(0, 0.68), Vec(0, 0.56)), .line(Vec(0, 0.24)),
                    .curve(Vec(0, 0.14), Vec(0.06, 0.06), Vec(0.18, 0.06)), .close]
        case .thought:
            return Self.ellipse(Vec(0.52, 0.36), 0.46, 0.34) + Self.ellipse(Vec(0.24, 0.78), 0.09, 0.08) + Self.ellipse(Vec(0.1, 0.94), 0.05, 0.05)
        case .tag: return Self.poly([Vec(0, 0.5), Vec(0.24, 0.22), Vec(1, 0.22), Vec(1, 0.78), Vec(0.24, 0.78)])
        case .ribbon: return Self.poly([Vec(0, 0.3), Vec(1, 0.3), Vec(0.88, 0.5), Vec(1, 0.7), Vec(0, 0.7), Vec(0.12, 0.5)])
        }
    }

    private static func poly(_ p: [Vec]) -> [PathStep] { [.move(p[0])] + p.dropFirst().map { .line($0) } + [.close] }
    private static func radial(_ n: Int, _ r: (Int) -> Double) -> [PathStep] {
        poly((0..<n).map { i in
            let a = Double(i) / Double(n) * 2 * .pi - .pi / 2
            return Vec(0.5 + cos(a) * r(i), 0.5 + sin(a) * r(i))
        })
    }
    static func ellipse(_ c: Vec, _ rx: Double, _ ry: Double, reversed: Bool = false) -> [PathStep] {
        let k = 0.5523, s = reversed ? -1.0 : 1.0
        return [.move(Vec(c.x + rx, c.y)),
                .curve(Vec(c.x + rx, c.y + s * ry * k), Vec(c.x + rx * k, c.y + s * ry), Vec(c.x, c.y + s * ry)),
                .curve(Vec(c.x - rx * k, c.y + s * ry), Vec(c.x - rx, c.y + s * ry * k), Vec(c.x - rx, c.y)),
                .curve(Vec(c.x - rx, c.y - s * ry * k), Vec(c.x - rx * k, c.y - s * ry), Vec(c.x, c.y - s * ry)),
                .curve(Vec(c.x + rx * k, c.y - s * ry), Vec(c.x + rx, c.y - s * ry * k), Vec(c.x + rx, c.y)), .close]
    }
    private static func round(_ r: Rect, _ c: Double) -> [PathStep] {
        let k = c * 0.4477, x1 = r.x + r.w, y1 = r.y + r.h
        return [.move(Vec(r.x + c, r.y)), .line(Vec(x1 - c, r.y)), .curve(Vec(x1 - k, r.y), Vec(x1, r.y + k), Vec(x1, r.y + c)),
                .line(Vec(x1, y1 - c)), .curve(Vec(x1, y1 - k), Vec(x1 - k, y1), Vec(x1 - c, y1)), .line(Vec(r.x + c, y1)),
                .curve(Vec(r.x + k, y1), Vec(r.x, y1 - k), Vec(r.x, y1 - c)), .line(Vec(r.x, r.y + c)),
                .curve(Vec(r.x, r.y + k), Vec(r.x + k, r.y), Vec(r.x + c, r.y)), .close]
    }
}

extension Array where Element == PathStep {
    /// Straight-line outline of each closed piece, for turning a shape into a mask.
    func flattened(in r: Rect) -> [[Vec]] {
        var out: [[Vec]] = [], cur: [Vec] = []
        func p(_ v: Vec) -> Vec { Vec(r.x + v.x * r.w, r.y + v.y * r.h) }
        for s in self {
            switch s {
            case .move(let a): if !cur.isEmpty { out.append(cur) }; cur = [p(a)]
            case .line(let a): cur.append(p(a))
            case .curve(let a, let b, let c):
                guard let z = cur.last else { continue }
                let a = p(a), b = p(b), c = p(c)
                for i in 1...24 {
                    let t = Double(i) / 24, u = 1 - t
                    cur.append(z * (u * u * u) + a * (3 * u * u * t) + b * (3 * u * t * t) + c * (t * t * t))
                }
            case .close: if !cur.isEmpty { out.append(cur); cur = [] }
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}

struct CollageLayout: Identifiable, Hashable {
    let id: String
    let cells: [Rect]     // unit coordinates

    /// Layouts are written as rows (or columns) of relative widths.
    private static func rows(_ id: String, _ r: [(Double, [Double])]) -> CollageLayout {
        let H = r.reduce(0) { $0 + $1.0 }
        var y = 0.0, out: [Rect] = []
        for (h, ws) in r {
            let W = ws.reduce(0, +)
            var x = 0.0
            for w in ws { out.append(Rect(x, y, w / W, h / H)); x += w / W }
            y += h / H
        }
        return CollageLayout(id: id, cells: out)
    }
    private func turned(_ id: String) -> CollageLayout { CollageLayout(id: id, cells: cells.map { Rect($0.y, $0.x, $0.h, $0.w) }) }

    static let all: [CollageLayout] = {
        let base: [CollageLayout] = [
            rows("2", [(1, [1]), (1, [1])]), rows("2b", [(2, [1]), (1, [1])]),
            rows("3", [(1, [1]), (1, [1]), (1, [1])]), rows("3b", [(1.4, [1]), (1, [1, 1])]), rows("3c", [(1, [1, 1]), (1.4, [1])]),
            rows("4", [(1, [1, 1]), (1, [1, 1])]), rows("4b", [(2, [1]), (1, [1, 1, 1])]), rows("4c", [(1, [2, 1]), (1, [1, 2])]),
            rows("5", [(1.2, [1, 1]), (1, [1, 1, 1])]), rows("5b", [(1, [1, 1]), (1.4, [1]), (1, [1, 1])]),
            rows("6", [(1, [1, 1]), (1, [1, 1]), (1, [1, 1])]), rows("6b", [(1, [2, 1]), (1, [1, 2]), (1, [2, 1])]),
            rows("7", [(1, [1, 1]), (1, [1, 1, 1]), (1, [1, 1])]),
            rows("8", [(1, [1, 1, 1]), (1, [1, 1]), (1, [1, 1, 1])]),
            rows("9", [(1, [1, 1, 1]), (1, [1, 1, 1]), (1, [1, 1, 1])]),
        ]
        return base.flatMap { l -> [CollageLayout] in
            let t = l.turned(l.id + "t")
            return Set(t.cells) == Set(l.cells) ? [l] : [l, t]
        }
    }()
    static func fitting(_ n: Int) -> [CollageLayout] { all.filter { $0.cells.count == n } }

    /// Cell frames in pixels, with an even gap between cells and around the edge.
    func frames(_ size: Vec, gap: Double) -> [Rect] {
        let W = size.x - gap, H = size.y - gap
        return cells.map { Rect($0.x * W + gap, $0.y * H + gap, $0.w * W - gap, $0.h * H - gap) }
    }
}

enum OverlayKind: String, CaseIterable, Hashable {
    case leak, sunset, bokeh, dust, scratches, rays, snow, haze, flare, prism
    var title: String { self == .leak ? "Light leak" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// Light on black, meant for the Screen blend mode.
    func render(_ w: Int, _ h: Int, seed: UInt64 = 7) -> PixelBuffer {
        let p = PixelBuffer(w, h)
        var rng = seed &* 0x9E3779B97F4A7C15 | 1
        func rnd() -> Float { rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17; return Float(rng >> 40) / Float(1 << 24) }
        var acc = [RGB](repeating: .zero, count: w * h)
        let W = Float(w), H = Float(h), M = max(W, H)

        func blob(_ cx: Float, _ cy: Float, _ r: Float, _ c: RGB, _ f: (Float) -> Float) {
            let x0 = max(0, Int(cx - r)), x1 = min(w, Int(cx + r) + 1), y0 = max(0, Int(cy - r)), y1 = min(h, Int(cy + r) + 1)
            guard x0 < x1, y0 < y1 else { return }
            for y in y0..<y1 { for x in x0..<x1 {
                let dx = (Float(x) - cx) / r, dy = (Float(y) - cy) / r, d = (dx * dx + dy * dy).squareRoot()
                if d < 1 { acc[y * w + x] += c * f(d) }
            } }
        }
        func each(_ f: (Float, Float) -> RGB) {
            for y in 0..<h { for x in 0..<w { acc[y * w + x] += f(Float(x) / W, Float(y) / H) } }
        }
        let soft: (Float) -> Float = { powf(1 - $0, 2) }

        switch self {
        case .leak:
            blob(-0.05 * W, 0.25 * H, 0.75 * M, RGB(1, 0.32, 0.08), soft)
            blob(0, 0.55 * H, 0.5 * M, RGB(0.95, 0.55, 0.1), soft)
            blob(1.05 * W, 0.9 * H, 0.45 * M, RGB(0.8, 0.12, 0.3), soft)
        case .sunset:
            each { _, v in let t = smooth(0.1, 1, v); return RGB(0.75, 0.34, 0.12) * t + RGB(0.3, 0.08, 0.3) * (1 - t) * 0.8 }
        case .bokeh:
            for _ in 0..<34 {
                let r = M * (0.02 + 0.055 * rnd()), warm = rnd(), k = 0.12 + 0.35 * rnd()
                blob(rnd() * W, rnd() * H, r, mix(RGB(1, 0.72, 0.38), RGB(1, 0.5, 0.6), warm) * k) { d in d > 0.97 ? (1 - d) / 0.03 * 1.25 : 0.72 + 0.5 * d * d * d }
            }
        case .snow, .dust:
            for _ in 0..<(self == .snow ? 260 : 420) {
                let big = rnd(), r = M * (self == .snow ? 0.0015 + 0.009 * big * big * big : 0.0006 + 0.0016 * big)
                blob(rnd() * W, rnd() * H, max(1.2, r), RGB(repeating: 0.4 + 0.6 * rnd()), { 1 - $0 * $0 })
            }
        case .scratches:
            for _ in 0..<26 {
                var x = rnd() * W
                let y0 = Int(rnd() * H * 0.7), n = Int(H * (0.1 + 0.6 * rnd())), k = 0.15 + 0.5 * rnd(), drift = (rnd() - 0.5) * 0.05
                for y in y0..<min(h, y0 + n) {
                    x += drift + (rnd() - 0.5) * 0.25
                    let i = Int(x); if i >= 0 && i < w { acc[y * w + i] += RGB(repeating: k) }
                }
            }
        case .rays:
            let beams = (0..<14).map { _ in (rnd(), 0.004 + 0.03 * rnd(), 0.2 + 0.5 * rnd()) }
            each { u, v in
                let dx = u + 0.12, dy = v + 0.15, a = atan2f(dy, dx) / (.pi / 2), d = (dx * dx + dy * dy).squareRoot()
                var s: Float = 0
                for (c, bw, k) in beams { let t = (a - c) / bw; s += k * expf(-t * t) }
                return RGB(1, 0.86, 0.6) * s * max(0, 1 - d * 0.72) * 0.7
            }
        case .haze:
            each { u, v in RGB(0.62, 0.66, 0.72) * (0.55 * smooth(0.15, 0.95, v) + 0.12 * sinf(u * 7 + v * 3) * v) }
        case .flare:
            let cx = 0.24 * W, cy = 0.2 * H
            blob(cx, cy, 0.42 * M, RGB(1, 0.78, 0.5)) { powf(1 - $0, 3) * 1.3 }
            blob(cx, cy, 0.05 * M, RGB(repeating: 1.4), soft)
            for (t, r, c) in [(0.55, 0.05, RGB(0.3, 0.5, 0.9)), (0.8, 0.025, RGB(0.9, 0.5, 0.2)), (1.15, 0.075, RGB(0.25, 0.7, 0.5)), (1.5, 0.12, RGB(0.6, 0.3, 0.6))] as [(Float, Float, RGB)] {
                blob(cx + (W / 2 - cx) * 2 * t * 0.75, cy + (H / 2 - cy) * 2 * t * 0.75, r * M, c * 0.4) { $0 > 0.93 ? (1 - $0) / 0.07 : 0.55 + 0.45 * $0 }
            }
            each { u, v in let dy = (v - 0.2) * H / M; return RGB(0.5, 0.6, 1) * expf(-dy * dy * 9000) * max(0, 1 - abs(u - 0.24) * 1.5) * 0.7 }
        case .prism:
            each { u, v in
                let t = (u * 0.8 + v * 0.6 - 0.45) / 0.34
                if t < 0 || t > 1 { return .zero }
                return hslToRGB(t * 290, 0.9, 0.5) * sinf(t * .pi) * 0.65
            }
        }
        for i in 0..<w * h {
            let c = clamp01(acc[i]) * 255, q = p.data + i * 4
            q[0] = UInt8(c.x); q[1] = UInt8(c.y); q[2] = UInt8(c.z); q[3] = 255
        }
        return p
    }
}

/// The effect catalogue. Rendering lives in Effects.swift; this is what the picker shows.
struct EffectInfo: Identifiable, Hashable {
    let id: String, name: String, group: String
    var detail: String? = nil     // label of the second slider
    var angle = false             // shows a direction slider
    var center = false            // shows a draggable centre
    var colors = 0                // colour wells

    static let groups = ["Blur", "Art", "Color", "Distort", "Glitch", "Light"]
    static let all: [EffectInfo] = [
        .init(id: "blur", name: "Soft blur", group: "Blur"),
        .init(id: "lens", name: "Lens blur", group: "Blur", detail: "Rings"),
        .init(id: "motion", name: "Motion", group: "Blur", angle: true),
        .init(id: "zoom", name: "Zoom", group: "Blur", center: true),
        .init(id: "focus", name: "Focus", group: "Blur", detail: "Size", center: true),
        .init(id: "tilt", name: "Tilt shift", group: "Blur", detail: "Band", angle: true, center: true),
        .init(id: "comic", name: "Comic", group: "Art"),
        .init(id: "sketch", name: "Pencil", group: "Art"),
        .init(id: "ink", name: "Ink lines", group: "Art", detail: "Threshold"),
        .init(id: "poster", name: "Poster", group: "Art"),
        .init(id: "paint", name: "Painted", group: "Art", detail: "Edges"),
        .init(id: "pointillize", name: "Dots", group: "Art"),
        .init(id: "crystal", name: "Crystal", group: "Art"),
        .init(id: "halftone", name: "Halftone", group: "Art", detail: "Sharpness", angle: true),
        .init(id: "cmyk", name: "Print", group: "Art", detail: "Sharpness", angle: true),
        .init(id: "hatch", name: "Hatching", group: "Art", detail: "Sharpness", angle: true),
        .init(id: "pixel", name: "Pixels", group: "Art"),
        .init(id: "hex", name: "Hexagons", group: "Art"),
        .init(id: "duotone", name: "Duotone", group: "Color", detail: "Contrast", colors: 2),
        .init(id: "stencil", name: "Stencil", group: "Color", colors: 2),
        .init(id: "popart", name: "Pop grid", group: "Color"),
        .init(id: "heat", name: "Heat map", group: "Color"),
        .init(id: "xray", name: "X-ray", group: "Color"),
        .init(id: "negative", name: "Negative", group: "Color"),
        .init(id: "splash", name: "One color", group: "Color", detail: "Range", colors: 1),
        .init(id: "bulge", name: "Bulge", group: "Distort", detail: "Size", center: true),
        .init(id: "pinch", name: "Pinch", group: "Distort", detail: "Size", center: true),
        .init(id: "twirl", name: "Twirl", group: "Distort", detail: "Size", center: true),
        .init(id: "vortex", name: "Vortex", group: "Distort", detail: "Size", center: true),
        .init(id: "glass", name: "Wet glass", group: "Distort", detail: "Scale"),
        .init(id: "mirror", name: "Mirror", group: "Distort", detail: "Position"),
        .init(id: "kaleido", name: "Kaleidoscope", group: "Distort", angle: true, center: true),
        .init(id: "disperse", name: "Dispersion", group: "Distort", detail: "Start", angle: true),
        .init(id: "rgb", name: "Color split", group: "Glitch", angle: true),
        .init(id: "slices", name: "Slices", group: "Glitch", detail: "Height"),
        .init(id: "vhs", name: "Tape", group: "Glitch", detail: "Lines"),
        .init(id: "scan", name: "Scan lines", group: "Glitch", detail: "Spacing"),
        .init(id: "bloom", name: "Glow", group: "Light", detail: "Spread"),
        .init(id: "gloom", name: "Gloom", group: "Light", detail: "Spread"),
        .init(id: "dream", name: "Dream", group: "Light"),
        .init(id: "spot", name: "Spotlight", group: "Light", detail: "Size", center: true),
        .init(id: "edgeglow", name: "Neon edges", group: "Light"),
    ]
    static func find(_ id: String?) -> EffectInfo? { all.first { $0.id == id } }
}

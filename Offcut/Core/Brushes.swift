import Foundation

enum BrushKind: String, CaseIterable, Hashable {
    // Drawing
    case pen, marker, highlighter, neon, chalk, spray, dashes, rainbow, hearts, stars, eraser
    // Retouching
    case heal, clone, smoothSkin, whiten, redEye, lighten, darken, saturate, desaturate, blur, sharpen, mosaic
    // Masks
    case keep, remove

    static let drawing: [BrushKind] = [.pen, .marker, .highlighter, .neon, .chalk, .spray, .dashes, .rainbow, .hearts, .stars, .eraser]
    static let retouch: [BrushKind] = [.heal, .clone, .smoothSkin, .whiten, .redEye, .lighten, .darken, .saturate, .desaturate, .blur, .sharpen, .mosaic]

    var title: String {
        switch self {
        case .smoothSkin: "Smooth"
        case .redEye: "Red eye"
        case .whiten: "Whiten"
        case .desaturate: "Mute color"
        case .saturate: "Boost color"
        default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }
    var symbol: String {
        switch self {
        case .pen: "pencil.tip"
        case .marker: "paintbrush.pointed"
        case .highlighter: "highlighter"
        case .neon: "lightbulb"
        case .chalk: "scribble.variable"
        case .spray: "aqi.medium"
        case .dashes: "line.diagonal"
        case .rainbow: "rainbow"
        case .hearts: "heart.fill"
        case .stars: "star.fill"
        case .eraser: "eraser"
        case .heal: "bandage"
        case .clone: "square.on.square"
        case .smoothSkin: "circle.dotted"
        case .whiten: "sparkle"
        case .redEye: "eye"
        case .lighten: "sun.max"
        case .darken: "moon"
        case .saturate: "drop.fill"
        case .desaturate: "drop"
        case .blur: "aqi.low"
        case .sharpen: "triangle"
        case .mosaic: "squareshape.split.3x3"
        case .keep: "plus.circle"
        case .remove: "minus.circle"
        }
    }
}

struct BrushSettings {
    var kind = BrushKind.pen
    var radius = 20.0        // image pixels
    var hardness = 0.8       // 0...1
    var strength = 1.0       // 0...1
    var color = RGBA(hex: 0xFF4B33)
    var cloneOffset = Vec.zero
}

/// Paints strokes into a pixel buffer and reports which rectangle changed.
/// Coverage is kept per stroke, so overlapping dabs never build up beyond the chosen strength.
final class StrokeEngine {
    let pixels: PixelBuffer
    private(set) var undoStack: [Patch] = []
    private(set) var redoStack: [Patch] = []
    private var before: PixelBuffer?
    private var soft: PixelBuffer?          // quarter-size blur for smooth, blur and sharpen
    private let softFactor = 4
    private var coverage: [UInt8]
    private var s = BrushSettings()
    private var last = Vec.zero
    private var carry = 0.0, travelled = 0.0
    private var dirty = IRect.none
    private var rng: UInt64 = 0x9E3779B97F4A7C15
    var isStroking: Bool { before != nil }

    init(_ p: PixelBuffer) {
        pixels = p
        coverage = [UInt8](repeating: 0, count: p.width * p.height)
    }

    private func random() -> Double {
        rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
        return Double(rng >> 11) / Double(1 << 53)
    }

    func begin(_ settings: BrushSettings, at p: Vec) -> IRect {
        s = settings; s.radius = max(0.6, s.radius)
        before = pixels.copy(); dirty = .none; carry = 0; travelled = 0; last = p
        if [.smoothSkin, .blur, .sharpen].contains(s.kind) {
            let base = max(pixels.width, pixels.height)
            soft = pixels.reduced(softFactor).blurred(max(1, base / softFactor / (s.kind == .sharpen ? 700 : 260)))
        }
        return dab(p)
    }

    func move(to p: Vec) -> IRect {
        guard before != nil else { return .none }
        let d = p - last, len = d.length
        if len < 0.01 { return .none }
        let gap = spacing
        var r = IRect.none, t = gap - carry
        while t <= len {
            travelled += gap
            r = r.union(dab(last + d * (t / len)))
            t += gap
        }
        carry = len - (t - gap)
        last = p
        return r
    }

    private var spacing: Double {
        switch s.kind {
        case .hearts, .stars: s.radius * 2.4
        case .spray: max(1, s.radius * 0.35)
        default: max(0.7, s.radius * 0.14)
        }
    }

    /// Finishes the stroke. Returns the rectangle to redraw.
    func end() -> IRect {
        guard let old = before else { return .none }
        if s.kind == .heal, !dirty.isEmpty { heal(from: old) }
        if !dirty.isEmpty {
            undoStack.append(old.patch(dirty)); redoStack = []
            trimHistory()
            for y in dirty.y0..<dirty.y1 { for x in dirty.x0..<dirty.x1 { coverage[y * pixels.width + x] = 0 } }
        }
        before = nil; soft = nil
        return dirty
    }

    /// Drops an unfinished stroke, for when a second finger lands to zoom.
    func cancel() -> IRect {
        guard let old = before else { return .none }
        if !dirty.isEmpty {
            pixels.apply(old.patch(dirty))
            for y in dirty.y0..<dirty.y1 { for x in dirty.x0..<dirty.x1 { coverage[y * pixels.width + x] = 0 } }
        }
        before = nil; soft = nil
        return dirty
    }

    /// Records a whole-buffer change made outside the brush (lasso, wand, invert).
    func record(_ change: () -> Void) -> IRect {
        let all = IRect(x0: 0, y0: 0, x1: pixels.width, y1: pixels.height)
        undoStack.append(pixels.patch(all)); redoStack = []
        trimHistory()
        change()
        return all
    }

    /// Keeps undo within a fixed memory budget; big strokes on big photos would otherwise add up fast.
    private func trimHistory() {
        var bytes = undoStack.reduce(0) { $0 + $1.bytes.count }
        while undoStack.count > 1, undoStack.count > 60 || bytes > 220_000_000 { bytes -= undoStack.removeFirst().bytes.count }
    }

    func undo() -> IRect { swapPatch(&undoStack, &redoStack) }
    func redo() -> IRect { swapPatch(&redoStack, &undoStack) }
    private func swapPatch(_ from: inout [Patch], _ to: inout [Patch]) -> IRect {
        guard before == nil, let p = from.popLast() else { return .none }
        to.append(pixels.patch(p.rect))
        pixels.apply(p)
        return p.rect
    }

    // MARK: Dabs

    private func dab(_ p: Vec) -> IRect {
        guard let old = before else { return .none }
        if s.kind == .dashes, (travelled / (s.radius * 4)).truncatingRemainder(dividingBy: 2) >= 1 { return .none }
        let w = pixels.width, h = pixels.height
        let reach = s.kind == .neon ? s.radius * 2.6 : s.radius
        let box = IRect(x0: Int(floor(p.x - reach - 1)), y0: Int(floor(p.y - reach - 1)),
                        x1: Int(ceil(p.x + reach + 1)), y1: Int(ceil(p.y + reach + 1))).clipped(w, h)
        if box.isEmpty { return .none }
        if s.kind == .spray { spray(p, old, box); dirty = dirty.union(box); return box }

        let R = Float(reach), core = Float(s.radius)
        let hard = Float(s.kind == .pen || s.kind == .dashes || s.kind == .highlighter || s.kind == .rainbow ? 1 : s.hardness)
        let edge = max(1, R * (1 - hard))
        var tint = SIMD4<Float>(Float(s.color.r), Float(s.color.g), Float(s.color.b), 1) * 255
        if s.kind == .rainbow {
            let c = hslToRGB(Float(travelled / max(30, s.radius * 16) * 360), 0.95, 0.58)
            tint = SIMD4(c.x, c.y, c.z, 1) * 255
        }
        let strength = Float(s.kind == .highlighter ? s.strength * 0.4 : s.strength)
        let turn = random() * 0.9 - 0.45
        let cx = Float(p.x), cy = Float(p.y)
        for y in box.y0..<box.y1 {
            let dy = Float(y) + 0.5 - cy
            for x in box.x0..<box.x1 {
                let dx = Float(x) + 0.5 - cx
                var a: Float
                var glow: Float = 1
                switch s.kind {
                case .hearts, .stars:
                    let q = Vec(Double(dx), Double(dy)).rotated(turn) * (1 / Double(R))
                    a = clamp01(Float(s.kind == .hearts ? Self.heart(q) : Self.star(q)) * R * 0.7 + 0.5)
                case .neon:
                    let d = (dx * dx + dy * dy).squareRoot()
                    let inner = clamp01((core * 0.55 - d) + 0.5)
                    let halo = powf(clamp01(1 - d / R), 2) * 0.75
                    a = max(inner, halo)
                    glow = 1 - smooth(core * 0.55, core * 0.95, d)
                case .chalk:
                    let d = (dx * dx + dy * dy).squareRoot()
                    a = clamp01((R - d) / edge)
                    a *= Self.grain(x, y) > 0.42 ? 1 : 0.12
                default:
                    let d = (dx * dx + dy * dy).squareRoot()
                    a = clamp01((R - d) / edge)
                    if hard < 1 { a = a * a * (3 - 2 * a) }
                }
                if a <= 0 { continue }
                let i = y * w + x, c = UInt8(a * 255)
                if c <= coverage[i] { continue }
                coverage[i] = c
                write(x, y, a * strength, old, s.kind == .neon ? tint + (SIMD4(repeating: 255) - tint) * glow * 0.85 : tint)
            }
        }
        dirty = dirty.union(box)
        return box
    }

    private func spray(_ p: Vec, _ old: PixelBuffer, _ box: IRect) {
        let tint = SIMD4<Float>(Float(s.color.r), Float(s.color.g), Float(s.color.b), 1) * 255
        let dot = max(1, s.radius * 0.035)
        for _ in 0..<Int(18 + s.strength * 40) {
            let a = random() * 2 * .pi, r = s.radius * random().squareRoot() * (0.55 + 0.45 * random())
            let c = p + Vec(cos(a) * r, sin(a) * r)
            let b = IRect(x0: Int(c.x - dot), y0: Int(c.y - dot), x1: Int(c.x + dot) + 1, y1: Int(c.y + dot) + 1).clipped(pixels.width, pixels.height)
            if b.isEmpty { continue }
            for y in b.y0..<b.y1 { for x in b.x0..<b.x1 {
                let i = y * pixels.width + x
                coverage[i] = max(coverage[i], 220)
                write(x, y, 0.86, old, tint)
            } }
        }
    }

    @inline(__always) private func write(_ x: Int, _ y: Int, _ k: Float, _ old: PixelBuffer, _ tint: SIMD4<Float>) {
        let b = old.at(x, y)
        var o = b
        switch s.kind {
        case .eraser, .remove: o = b * (1 - k)
        case .keep: o = b + (SIMD4(repeating: 255) - b) * k
        case .heal: o = b + (SIMD4(255, 75, 51, 255) - b) * (k * 0.45)
        case .clone:
            let sx = x + Int(s.cloneOffset.x), sy = y + Int(s.cloneOffset.y)
            guard sx >= 0, sy >= 0, sx < pixels.width, sy < pixels.height else { return }
            o = b + (old.at(sx, sy) - b) * k
        case .smoothSkin, .blur, .sharpen:
            guard let soft else { return }
            let f = Float(softFactor)
            let m = soft.sample((Float(x) + 0.5) / f - 0.5, (Float(y) + 0.5) / f - 0.5)
            let d = m - b
            if s.kind == .sharpen { o = b - d * k * 0.9 } else if s.kind == .blur { o = b + d * k } else {
                // Smooth only small differences, so eyes, lips and hairlines stay crisp.
                let e = max(abs(d.x), abs(d.y), abs(d.z)) / 255
                o = b + d * k * (1 - smooth(0.06, 0.2, e)) * 0.85
            }
            o.w = b.w
        case .mosaic:
            let n = max(4, Int(s.radius * 0.45))
            let q = SIMD4<Float>(old.at(min(pixels.width - 1, x / n * n + n / 2), min(pixels.height - 1, y / n * n + n / 2)))
            o = b + (q - b) * k
        case .whiten:
            let c = RGB(b.x, b.y, b.z), l = luma(c)
            let n = c + (RGB(repeating: l) - c) * 0.75 * k
            let up = n + (RGB(repeating: b.w) - n) * 0.16 * k
            o = SIMD4(up.x, up.y, up.z, b.w)
        case .redEye:
            let red = smooth(1.25, 1.8, b.x / max(1, max(b.y, b.z)))
            let g = (b.y + b.z) / 2
            o.x = b.x + (g - b.x) * red * min(1, k * 1.4)
        case .lighten, .darken:
            let up = s.kind == .lighten
            let c = RGB(b.x, b.y, b.z) / max(1, b.w)
            let e = powf(2, (up ? -0.7 : 0.7) * k)
            o = SIMD4(powf(c.x, e) * b.w, powf(c.y, e) * b.w, powf(c.z, e) * b.w, b.w)
        case .saturate, .desaturate:
            let c = RGB(b.x, b.y, b.z), l = RGB(repeating: luma(c))
            let n = (l + (c - l) * (s.kind == .saturate ? 1 + 0.7 * k : 1 - k))
                .clamped(lowerBound: RGB(repeating: 0), upperBound: RGB(repeating: b.w))
            o = SIMD4(n.x, n.y, n.z, b.w)
        default:
            o = tint * k + b * (1 - k)
        }
        pixels.set(x, y, o)
    }

    static func heart(_ p: Vec) -> Double {
        // A square on its corner with a half circle on each upper side.
        let square = (0.636 - (abs(p.x) + abs(p.y - 0.1))) / 2.0.squareRoot()
        let lobe = 0.45 - Vec(abs(p.x) - 0.318, p.y + 0.218).length
        return max(square, lobe)
    }
    static func star(_ p: Vec) -> Double {
        let a = atan2(p.x, -p.y), seg = 2 * Double.pi / 5
        let t = abs((a / seg - (a / seg).rounded()) * seg)
        let outer = 0.98, inner = 0.44, half = seg / 2
        // Distance to the edge that joins an outer and an inner point.
        let q = Vec(sin(t), cos(t)) * p.length
        let o = Vec(0, outer), i = Vec(sin(half), cos(half)) * inner, e = i - o
        return -((q.x - o.x) * -e.y + (q.y - o.y) * e.x) / e.length
    }
    static func grain(_ x: Int, _ y: Int) -> Float {
        var h = UInt32(truncatingIfNeeded: (x / 2) &* 374761393 &+ (y / 2) &* 668265263)
        h = (h ^ (h >> 13)) &* 1274126177
        return Float((h ^ (h >> 16)) & 0xFFFF) / 65535
    }

    // MARK: Healing

    /// Fills the painted area from the best-matching nearby patch, then shifts its colour
    /// so it meets the surroundings on every side.
    private func heal(from old: PixelBuffer) {
        let w = pixels.width, h = pixels.height, r = dirty
        @inline(__always) func covered(_ x: Int, _ y: Int) -> Bool { coverage[y * w + x] > 0 }
        var rim: [(Int, Int)] = []
        for y in r.y0..<r.y1 { for x in r.x0..<r.x1 where !covered(x, y) {
            if (x > 0 && covered(x - 1, y)) || (x < w - 1 && covered(x + 1, y)) || (y > 0 && covered(x, y - 1)) || (y < h - 1 && covered(x, y + 1)) { rim.append((x, y)) }
        } }
        guard rim.count > 3 else { pixels.apply(old.patch(r)); return }
        let n = min(96, rim.count)
        let pts = (0..<n).map { rim[$0 * rim.count / n] }

        let size = Double(max(r.width, r.height))
        // What the hole would look like filled smoothly from its rim. A source that strays far from
        // this holds some other object, so it scores worse than plain texture.
        var inside: [(Int, Int)] = []
        let stride = max(1, Int((Double(r.width * r.height) / 160).squareRoot()))
        for y in Swift.stride(from: r.y0, to: r.y1, by: stride) { for x in Swift.stride(from: r.x0, to: r.x1, by: stride) where covered(x, y) { inside.append((x, y)) } }
        let expect = inside.map { q -> SIMD4<Float> in
            var acc = SIMD4<Float>(repeating: 0), ws: Float = 0
            for p in pts {
                let ex = Float(p.0 - q.0), ey = Float(p.1 - q.1), wt = 1 / (ex * ex + ey * ey + 1)
                acc += old.at(p.0, p.1) * wt; ws += wt
            }
            return acc / ws
        }

        var best = (0, 0), bestCost = Float.infinity
        for ring in [1.05, 1.4, 1.9, 2.6] { for k in 0..<20 {
            let a = Double(k) / 20 * 2 * .pi
            let dx = Int(cos(a) * size * ring), dy = Int(sin(a) * size * ring)
            if r.x0 + dx < 0 || r.y0 + dy < 0 || r.x1 + dx > w || r.y1 + dy > h { continue }
            var cost: Float = 0
            for (x, y) in pts {
                let d = old.at(x + dx, y + dy) - old.at(x, y)
                cost += (d * d).sum()
            }
            var stray: Float = 0
            for (i, q) in inside.enumerated() { let d = old.at(q.0 + dx, q.1 + dy) - expect[i]; stray += (d * d).sum() }
            cost = cost / Float(n) + 0.6 * stray / Float(max(1, inside.count))
            cost *= Float(1 + ring * 0.08)
            if cost < bestCost { bestCost = cost; best = (dx, dy) }
        } }
        let found = bestCost < .infinity
        let diff = pts.map { p -> SIMD4<Float> in
            found ? old.at(p.0, p.1) - old.at(p.0 + best.0, p.1 + best.1) : old.at(p.0, p.1)
        }
        for y in r.y0..<r.y1 { for x in r.x0..<r.x1 {
            guard covered(x, y) else { continue }
            var acc = SIMD4<Float>(repeating: 0), ws: Float = 0
            for (i, p) in pts.enumerated() {
                let ex = Float(p.0 - x), ey = Float(p.1 - y), d2 = ex * ex + ey * ey
                let wt = 1 / (d2 * d2.squareRoot() + 0.5)
                acc += diff[i] * wt; ws += wt
            }
            let fill = (found ? old.at(x + best.0, y + best.1) : .zero) + acc / ws
            let b = old.at(x, y), k = min(1, Float(coverage[y * w + x]) / 255 * 1.5)
            pixels.set(x, y, b + (fill - b) * k)
        } }
    }
}

// MARK: - Warp

enum WarpKind: String, CaseIterable, Hashable {
    case push, grow, shrink, twist, restore
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var symbol: String {
        switch self {
        case .push: "hand.draw"
        case .grow: "arrow.up.left.and.arrow.down.right"
        case .shrink: "arrow.down.right.and.arrow.up.left"
        case .twist: "tornado"
        case .restore: "arrow.uturn.backward"
        }
    }
}

/// Reshape. Strokes edit a displacement grid and the picture is always resampled from the
/// original, so it stays sharp however many times you push it around.
final class WarpEngine {
    let source: PixelBuffer
    let pixels: PixelBuffer
    private let cell: Int
    private let gw: Int, gh: Int
    private var field: [SIMD2<Float>]
    private var undoStack: [[SIMD2<Float>]] = [], redoStack: [[SIMD2<Float>]] = []
    private var last = Vec.zero
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    init(_ p: PixelBuffer) {
        source = p; pixels = p.copy()
        cell = max(4, max(p.width, p.height) / 400)
        gw = p.width / cell + 2; gh = p.height / cell + 2
        field = Array(repeating: .zero, count: gw * gh)
    }

    func begin(at p: Vec) { undoStack.append(field); redoStack = []; if undoStack.count > 25 { undoStack.removeFirst() }; last = p }
    func cancel() -> IRect { guard let f = undoStack.popLast() else { return .none }; field = f; return redrawAll() }

    @inline(__always) private func disp(_ f: [SIMD2<Float>], _ x: Float, _ y: Float) -> SIMD2<Float> {
        let gx = min(Float(gw) - 1.001, max(0, x / Float(cell))), gy = min(Float(gh) - 1.001, max(0, y / Float(cell)))
        let i = Int(gx), j = Int(gy), tx = gx - Float(i), ty = gy - Float(j), k = j * gw + i
        let a = f[k] + (f[k + 1] - f[k]) * tx, b = f[k + gw] + (f[k + gw + 1] - f[k + gw]) * tx
        return a + (b - a) * ty
    }

    func move(to p: Vec, kind: WarpKind, radius: Double, strength: Double) -> IRect {
        let d = p - last
        if kind == .push && d.length < 0.5 { return .none }
        // Large jumps are split so the falloff never folds the picture over itself.
        let steps = max(1, Int(ceil(d.length / max(1, radius * 0.25))))
        var r = IRect.none
        for s in 1...steps { r = r.union(step(last + d * (Double(s) / Double(steps)), d * (1 / Double(steps)), kind, radius, strength)) }
        last = p
        redraw(r)
        return r
    }

    private func step(_ c: Vec, _ d: Vec, _ kind: WarpKind, _ radius: Double, _ strength: Double) -> IRect {
        let r = Float(radius), k = Float(strength), old = field
        let cx = Float(c.x), cy = Float(c.y), cs = Float(cell)
        let i0 = max(0, Int((cx - r) / cs)), i1 = min(gw - 1, Int((cx + r) / cs) + 1)
        let j0 = max(0, Int((cy - r) / cs)), j1 = min(gh - 1, Int((cy + r) / cs) + 1)
        guard i0 <= i1, j0 <= j1 else { return .none }
        for j in j0...j1 { for i in i0...i1 {
            let x = Float(i) * cs, y = Float(j) * cs
            let dx = x - cx, dy = y - cy, q = (dx * dx + dy * dy) / (r * r)
            if q >= 1 { continue }
            let w = (1 - q) * (1 - q)
            var m = SIMD2<Float>.zero       // where to look, relative to here
            switch kind {
            case .push: m = SIMD2(-Float(d.x), -Float(d.y)) * w * min(1, k * 1.2)
            case .grow: m = SIMD2(-dx, -dy) * w * 0.06 * k
            case .shrink: m = SIMD2(dx, dy) * w * 0.06 * k
            case .twist: m = SIMD2(dy, -dx) * w * 0.08 * k
            case .restore: field[j * gw + i] = old[j * gw + i] * (1 - w * 0.25 * k); continue
            }
            field[j * gw + i] = m + disp(old, x + m.x, y + m.y)
        } }
        return IRect(x0: (i0 - 1) * cell, y0: (j0 - 1) * cell, x1: (i1 + 2) * cell, y1: (j1 + 2) * cell).clipped(pixels.width, pixels.height)
    }

    private func redraw(_ r: IRect) {
        if r.isEmpty { return }
        for y in r.y0..<r.y1 { for x in r.x0..<r.x1 {
            let d = disp(field, Float(x), Float(y))
            pixels.set(x, y, source.sample(Float(x) + d.x, Float(y) + d.y))
        } }
    }
    private func redrawAll() -> IRect {
        let r = IRect(x0: 0, y0: 0, x1: pixels.width, y1: pixels.height); redraw(r); return r
    }
    func undo() -> IRect { guard let f = undoStack.popLast() else { return .none }; redoStack.append(field); field = f; return redrawAll() }
    func redo() -> IRect { guard let f = redoStack.popLast() else { return .none }; undoStack.append(field); field = f; return redrawAll() }
}

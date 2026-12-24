import Foundation

struct IRect: Equatable {
    var x0: Int, y0: Int, x1: Int, y1: Int   // half open
    static let none = IRect(x0: .max, y0: .max, x1: .min, y1: .min)
    var isEmpty: Bool { x1 <= x0 || y1 <= y0 }
    var width: Int { isEmpty ? 0 : x1 - x0 }
    var height: Int { isEmpty ? 0 : y1 - y0 }
    func union(_ o: IRect) -> IRect {
        if isEmpty { return o }
        if o.isEmpty { return self }
        return IRect(x0: min(x0, o.x0), y0: min(y0, o.y0), x1: max(x1, o.x1), y1: max(y1, o.y1))
    }
    func clipped(_ w: Int, _ h: Int) -> IRect { IRect(x0: max(0, x0), y0: max(0, y0), x1: min(w, x1), y1: min(h, y1)) }
    func inset(_ d: Int) -> IRect { IRect(x0: x0 + d, y0: y0 + d, x1: x1 - d, y1: y1 - d) }
}

/// 8-bit RGBA, premultiplied, top row first.
final class PixelBuffer {
    let width: Int, height: Int
    let data: UnsafeMutablePointer<UInt8>
    var rowBytes: Int { width * 4 }
    var byteCount: Int { width * height * 4 }

    init(_ w: Int, _ h: Int) {
        width = w; height = h
        data = .allocate(capacity: max(4, w * h * 4))
        data.initialize(repeating: 0, count: max(4, w * h * 4))
    }
    deinit { data.deallocate() }

    func copy() -> PixelBuffer {
        let p = PixelBuffer(width, height)
        p.data.update(from: data, count: byteCount)
        return p
    }

    func fill(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) {
        for i in 0..<width * height { let q = data + i * 4; q[0] = r; q[1] = g; q[2] = b; q[3] = a }
    }

    func patch(_ r: IRect) -> Patch {
        var bytes = [UInt8](repeating: 0, count: r.width * r.height * 4)
        bytes.withUnsafeMutableBufferPointer { b in
            guard let base = b.baseAddress else { return }
            for y in 0..<r.height {
                (base + y * r.width * 4).update(from: data + ((r.y0 + y) * width + r.x0) * 4, count: r.width * 4)
            }
        }
        return Patch(rect: r, bytes: bytes)
    }

    func apply(_ p: Patch) {
        p.bytes.withUnsafeBufferPointer { b in
            guard let base = b.baseAddress else { return }
            for y in 0..<p.rect.height {
                (data + ((p.rect.y0 + y) * width + p.rect.x0) * 4).update(from: base + y * p.rect.width * 4, count: p.rect.width * 4)
            }
        }
    }

    /// Bilinear, clamped at the edges. Coordinates are pixel centres.
    @inline(__always) func sample(_ x: Float, _ y: Float) -> SIMD4<Float> {
        let fx = min(Float(width - 1), max(0, x)), fy = min(Float(height - 1), max(0, y))
        let x0 = Int(fx), y0 = Int(fy), x1 = min(width - 1, x0 + 1), y1 = min(height - 1, y0 + 1)
        let tx = fx - Float(x0), ty = fy - Float(y0)
        let a = at(x0, y0), b = at(x1, y0), c = at(x0, y1), d = at(x1, y1)
        let top = a + (b - a) * tx, bot = c + (d - c) * tx
        return top + (bot - top) * ty
    }
    @inline(__always) func at(_ x: Int, _ y: Int) -> SIMD4<Float> {
        let q = data + (y * width + x) * 4
        return SIMD4(Float(q[0]), Float(q[1]), Float(q[2]), Float(q[3]))
    }
    @inline(__always) func set(_ x: Int, _ y: Int, _ v: SIMD4<Float>) {
        let q = data + (y * width + x) * 4
        let c = v.clamped(lowerBound: SIMD4(repeating: 0), upperBound: SIMD4(repeating: 255)) + SIMD4(repeating: 0.5)
        q[0] = UInt8(c.x); q[1] = UInt8(c.y); q[2] = UInt8(c.z); q[3] = UInt8(c.w)
    }

    /// Box-averaged reduction by a whole factor.
    func reduced(_ f: Int) -> PixelBuffer {
        if f <= 1 { return copy() }
        let w = max(1, width / f), h = max(1, height / f), o = PixelBuffer(w, h)
        for y in 0..<h { for x in 0..<w {
            var s = SIMD4<Int32>(repeating: 0), n: Int32 = 0
            for yy in (y * f)..<min(height, y * f + f) { for xx in (x * f)..<min(width, x * f + f) {
                let q = data + (yy * width + xx) * 4
                s &+= SIMD4(Int32(q[0]), Int32(q[1]), Int32(q[2]), Int32(q[3])); n += 1
            } }
            let q = o.data + (y * w + x) * 4
            q[0] = UInt8(s.x / n); q[1] = UInt8(s.y / n); q[2] = UInt8(s.z / n); q[3] = UInt8(s.w / n)
        } }
        return o
    }

    /// Three box passes, close to a Gaussian. Cost does not depend on the radius.
    func blurred(_ radius: Int) -> PixelBuffer {
        guard radius > 0 else { return copy() }
        var a = copy(), b = PixelBuffer(width, height)
        for _ in 0..<3 {
            Self.box(a, b, radius, horizontal: true); swap(&a, &b)
            Self.box(a, b, radius, horizontal: false); swap(&a, &b)
        }
        return a
    }

    private static func box(_ s: PixelBuffer, _ d: PixelBuffer, _ r: Int, horizontal: Bool) {
        let n = horizontal ? s.width : s.height, lines = horizontal ? s.height : s.width
        let step = horizontal ? 4 : s.width * 4, lineStep = horizontal ? s.width * 4 : 4
        let k = Int32(2 * r + 1)
        for l in 0..<lines {
            let src = s.data + l * lineStep, dst = d.data + l * lineStep
            @inline(__always) func px(_ i: Int) -> SIMD4<Int32> {
                let q = src + min(n - 1, max(0, i)) * step
                return SIMD4(Int32(q[0]), Int32(q[1]), Int32(q[2]), Int32(q[3]))
            }
            var sum = SIMD4<Int32>(repeating: 0)
            for i in -r...r { sum &+= px(i) }
            for i in 0..<n {
                let q = dst + i * step
                q[0] = UInt8((sum.x + k / 2) / k); q[1] = UInt8((sum.y + k / 2) / k)
                q[2] = UInt8((sum.z + k / 2) / k); q[3] = UInt8((sum.w + k / 2) / k)
                sum = sum &+ px(i + r + 1) &- px(i - r)
            }
        }
    }
}

struct Patch {
    let rect: IRect
    let bytes: [UInt8]
}

// MARK: - Masks. A mask is a PixelBuffer whose four channels all hold the coverage.

enum Selection {
    /// Magic wand: a scanline flood fill over similar colour.
    static func wand(_ p: PixelBuffer, x: Int, y: Int, tolerance: Double, contiguous: Bool) -> [Bool] {
        let w = p.width, h = p.height
        var hit = [Bool](repeating: false, count: w * h)
        guard x >= 0, y >= 0, x < w, y < h else { return hit }
        let seed = p.at(x, y), t = Float(tolerance * tolerance) * 3 * 255 * 255
        @inline(__always) func like(_ i: Int) -> Bool {
            let q = p.data + i * 4
            let d = SIMD4(Float(q[0]), Float(q[1]), Float(q[2]), Float(q[3])) - seed
            return (d * d).sum() <= t
        }
        if !contiguous {
            for i in 0..<w * h { hit[i] = like(i) }
            return hit
        }
        var stack = [(x, y)]
        while let (sx, sy) = stack.popLast() {
            let row = sy * w
            if hit[row + sx] || !like(row + sx) { continue }
            var l = sx, r = sx
            while l > 0, !hit[row + l - 1], like(row + l - 1) { l -= 1 }
            while r < w - 1, !hit[row + r + 1], like(row + r + 1) { r += 1 }
            for i in l...r { hit[row + i] = true }
            for ny in [sy - 1, sy + 1] where ny >= 0 && ny < h {
                var open = false
                for i in l...r {
                    let ok = !hit[ny * w + i] && like(ny * w + i)
                    if ok && !open { stack.append((i, ny)) }
                    open = ok
                }
            }
        }
        return hit
    }

    /// Adds or removes the wand's result, with a one-pixel soft edge.
    static func apply(_ hit: [Bool], to m: PixelBuffer, add: Bool) {
        let w = m.width, h = m.height
        for y in 0..<h { for x in 0..<w {
            var n = 0, k = 0
            for yy in max(0, y - 1)...min(h - 1, y + 1) { for xx in max(0, x - 1)...min(w - 1, x + 1) {
                k += 1; if hit[yy * w + xx] { n += 1 }
            } }
            if n == 0 { continue }
            blend(m, y * w + x, UInt8(255 * n / k), add)
        } }
    }

    @inline(__always) private static func blend(_ m: PixelBuffer, _ i: Int, _ c: UInt8, _ add: Bool) {
        let q = m.data + i * 4
        let v = add ? max(q[0], c) : min(q[0], 255 - c)
        q[0] = v; q[1] = v; q[2] = v; q[3] = v
    }

    /// Lasso: even-odd polygon fill with 4x vertical supersampling and exact horizontal coverage.
    static func polygon(_ pts: [Vec], to m: PixelBuffer, add: Bool) {
        guard pts.count > 2 else { return }
        let y0 = max(0, Int(pts.map(\.y).min()!)), y1 = min(m.height - 1, Int(pts.map(\.y).max()!))
        guard y0 <= y1 else { return }
        var cov = [Float](repeating: 0, count: m.width)
        for y in y0...y1 {
            for i in cov.indices { cov[i] = 0 }
            for s in 0..<4 {
                let sy = Double(y) + (Double(s) + 0.5) / 4
                var xs: [Double] = []
                for i in pts.indices {
                    let a = pts[i], b = pts[(i + 1) % pts.count]
                    if (a.y <= sy) != (b.y <= sy) { xs.append(a.x + (sy - a.y) / (b.y - a.y) * (b.x - a.x)) }
                }
                xs.sort()
                for j in stride(from: 0, to: xs.count - 1, by: 2) {
                    let a = max(0, xs[j]), b = min(Double(m.width), xs[j + 1])
                    if b <= a { continue }
                    for x in Int(a)...min(m.width - 1, Int(b)) {
                        cov[x] += Float(max(0, min(b, Double(x + 1)) - max(a, Double(x)))) / 4
                    }
                }
            }
            for x in 0..<m.width where cov[x] > 0 { blend(m, y * m.width + x, UInt8(min(1, cov[x]) * 255), add) }
        }
    }

    static func invert(_ m: PixelBuffer) {
        for i in 0..<m.byteCount { m.data[i] = 255 - m.data[i] }
    }

    /// Bounds of everything that is kept, or nil when the mask is empty.
    static func bounds(_ m: PixelBuffer) -> IRect? {
        var r = IRect.none
        for y in 0..<m.height { for x in 0..<m.width where m.data[(y * m.width + x) * 4 + 3] > 8 {
            r = IRect(x0: min(r.x0, x), y0: min(r.y0, y), x1: max(r.x1, x + 1), y1: max(r.y1, y + 1))
        } }
        return r.isEmpty ? nil : r
    }
}

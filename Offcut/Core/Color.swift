import Foundation

// All colour work (adjustments, curves, HSL and filters) is baked into one 3D lookup table,
// so a photo with every slider moved costs the GPU the same as one with a single slider moved.

enum AdjustKey: String, Codable, CaseIterable, Hashable {
    case exposure, brightness, contrast, highlights, shadows, whites, blacks
    case temperature, tint, saturation, vibrance, hue
    case clarity, sharpen, dehaze, fade, vignette, grain

    var title: String {
        switch self {
        case .temperature: "Warmth"
        case .clarity: "Clarity"
        default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }
    var symbol: String {
        switch self {
        case .exposure: "plusminus.circle"
        case .brightness: "sun.max"
        case .contrast: "circle.lefthalf.filled"
        case .highlights: "circle.tophalf.filled"
        case .shadows: "circle.bottomhalf.filled"
        case .whites: "circle"
        case .blacks: "circle.fill"
        case .temperature: "thermometer.medium"
        case .tint: "eyedropper"
        case .saturation: "drop.fill"
        case .vibrance: "drop"
        case .hue: "paintpalette"
        case .clarity: "triangle"
        case .sharpen: "triangle.fill"
        case .dehaze: "cloud.fog"
        case .fade: "square.stack.3d.down.right"
        case .vignette: "smallcircle.filled.circle"
        case .grain: "circle.grid.3x3.fill"
        }
    }
    /// One-sided sliders run 0...1, the others -1...1.
    var oneSided: Bool { [.clarity, .sharpen, .fade, .grain].contains(self) }
}

struct Adjustments: Codable, Hashable {
    var v: [AdjustKey: Double] = [:]
    init(_ v: [AdjustKey: Double] = [:]) { self.v = v }
    subscript(k: AdjustKey) -> Double {
        get { v[k] ?? 0 }
        set { v[k] = newValue == 0 ? nil : newValue }
    }
    var isIdentity: Bool { v.isEmpty }
}

struct Curves: Codable, Hashable {
    // Five handles per channel at x = 0, .25, .5, .75, 1. Order: all, red, green, blue.
    static let flat = [0, 0.25, 0.5, 0.75, 1.0]
    var y: [[Double]] = Array(repeating: Curves.flat, count: 4)
    var isIdentity: Bool { y.allSatisfy { $0 == Curves.flat } }

    /// Monotone cubic interpolation, so a curve never overshoots its handles.
    static func table(_ p: [Double], count n: Int = 256) -> [Float] {
        let h = 0.25
        let d = (0..<4).map { (p[$0 + 1] - p[$0]) / h }
        var m = [d[0], 0, 0, 0, d[3]]
        for i in 1..<4 { m[i] = d[i - 1] * d[i] <= 0 ? 0 : 2 * d[i - 1] * d[i] / (d[i - 1] + d[i]) }
        return (0..<n).map { j in
            let x = Double(j) / Double(n - 1)
            let i = min(3, Int(x / h)), t = (x - Double(i) * h) / h
            let t2 = t * t, t3 = t2 * t
            let y = (2 * t3 - 3 * t2 + 1) * p[i] + (t3 - 2 * t2 + t) * h * m[i]
                + (-2 * t3 + 3 * t2) * p[i + 1] + (t3 - t2) * h * m[i + 1]
            return Float(min(1, max(0, y)))
        }
    }
}

struct HSLBands: Codable, Hashable {
    static let names = ["Red", "Orange", "Yellow", "Green", "Aqua", "Blue", "Purple", "Pink"]
    static let hues: [Float] = [0, 30, 60, 120, 180, 225, 270, 320]
    var hue = [Double](repeating: 0, count: 8)
    var sat = [Double](repeating: 0, count: 8)
    var lum = [Double](repeating: 0, count: 8)
    var isIdentity: Bool { !(hue + sat + lum).contains { $0 != 0 } }
}

typealias RGB = SIMD3<Float>

@inline(__always) func luma(_ c: RGB) -> Float { c.x * 0.2126 + c.y * 0.7152 + c.z * 0.0722 }
@inline(__always) func mix(_ a: RGB, _ b: RGB, _ t: Float) -> RGB { a + (b - a) * t }
@inline(__always) func clamp01(_ x: Float) -> Float { min(1, max(0, x)) }
@inline(__always) func clamp01(_ c: RGB) -> RGB { c.clamped(lowerBound: RGB(repeating: 0), upperBound: RGB(repeating: 1)) }
@inline(__always) func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = clamp01((x - a) / (b - a)); return t * t * (3 - 2 * t)
}

func rgbToHSL(_ c: RGB) -> (h: Float, s: Float, l: Float) {
    let mx = max(c.x, c.y, c.z), mn = min(c.x, c.y, c.z), d = mx - mn, l = (mx + mn) / 2
    if d < 1e-6 { return (0, 0, l) }
    let s = l > 0.5 ? d / max(1e-6, 2 - mx - mn) : d / max(1e-6, mx + mn)
    var h: Float
    if mx == c.x { h = (c.y - c.z) / d + (c.y < c.z ? 6 : 0) } else if mx == c.y { h = (c.z - c.x) / d + 2 } else { h = (c.x - c.y) / d + 4 }
    h *= 60
    return (h, s, l)
}

func hslToRGB(_ h: Float, _ s: Float, _ l: Float) -> RGB {
    let c = (1 - abs(2 * l - 1)) * s
    let hp = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
    let x = c * (1 - abs(hp.truncatingRemainder(dividingBy: 2) - 1))
    let m = l - c / 2
    let v: RGB
    switch Int(hp) {
    case 0: v = RGB(c, x, 0)
    case 1: v = RGB(x, c, 0)
    case 2: v = RGB(0, c, x)
    case 3: v = RGB(0, x, c)
    case 4: v = RGB(x, 0, c)
    default: v = RGB(c, 0, x)
    }
    return v + RGB(repeating: m)
}

/// A filter is a set of adjustments plus split toning.
struct FilterPreset: Identifiable {
    let id: String
    let name: String
    let group: String
    var adjust = Adjustments()
    var mono = false
    var shadowTint = RGB(0.5, 0.5, 0.5)
    var highTint = RGB(0.5, 0.5, 0.5)
    var toning: Float = 0

    init(_ name: String, _ group: String, _ a: [AdjustKey: Double], mono: Bool = false,
         shadow: UInt32 = 0x808080, high: UInt32 = 0x808080, toning: Float = 0) {
        self.id = name.lowercased().replacingOccurrences(of: " ", with: "-")
        self.name = name; self.group = group; self.adjust = Adjustments(a); self.mono = mono; self.toning = toning
        let s = RGBA(hex: shadow), h = RGBA(hex: high)
        shadowTint = RGB(Float(s.r), Float(s.g), Float(s.b)); highTint = RGB(Float(h.r), Float(h.g), Float(h.b))
    }

    static let groups = ["Film", "Warm", "Cool", "Fade", "Bold", "Mono"]
    static let all: [FilterPreset] = [
        .init("Portside", "Film", [.contrast: 0.12, .saturation: -0.12, .fade: 0.25], shadow: 0x4C6A74, high: 0xB49A72, toning: 0.35),
        .init("Kiosk", "Film", [.contrast: 0.2, .saturation: 0.1, .shadows: 0.15], shadow: 0x4B7364, high: 0xA88A64, toning: 0.3),
        .init("Super 8", "Film", [.temperature: 0.35, .contrast: 0.1, .fade: 0.35, .saturation: -0.08], shadow: 0x7A5A50, high: 0xB09A60, toning: 0.35),
        .init("Slide", "Film", [.contrast: 0.32, .saturation: 0.22, .blacks: -0.1], shadow: 0x5C6390, high: 0x9A8A70, toning: 0.2),
        .init("Expired", "Film", [.fade: 0.4, .tint: 0.25, .contrast: -0.05], shadow: 0x7B5A86, high: 0x9FA060, toning: 0.45),
        .init("Cine", "Film", [.contrast: 0.22, .saturation: -0.05], shadow: 0x2F7282, high: 0xBE8456, toning: 0.5),
        .init("Honey", "Warm", [.temperature: 0.4, .brightness: 0.08, .vibrance: 0.2], high: 0xB79554, toning: 0.25),
        .init("Terracotta", "Warm", [.temperature: 0.28, .contrast: 0.12, .hue: -0.03], shadow: 0x8A5A48, high: 0xA6886E, toning: 0.35),
        .init("Dune", "Warm", [.temperature: 0.22, .saturation: -0.28, .brightness: 0.1], shadow: 0x86705C, high: 0xA39378, toning: 0.35),
        .init("Last light", "Warm", [.temperature: 0.45, .contrast: 0.15, .highlights: -0.15], shadow: 0x7C5078, high: 0xC08A50, toning: 0.4),
        .init("Peach", "Warm", [.temperature: 0.15, .brightness: 0.14, .contrast: -0.1], shadow: 0x927078, high: 0xAE8E7E, toning: 0.35),
        .init("Fjord", "Cool", [.temperature: -0.3, .contrast: 0.1, .saturation: -0.15], shadow: 0x4A6A8A, high: 0x7E929E, toning: 0.35),
        .init("Tidal", "Cool", [.temperature: -0.2, .vibrance: 0.3], shadow: 0x3E7684, high: 0x86969A, toning: 0.4),
        .init("Night bus", "Cool", [.temperature: -0.25, .contrast: 0.28, .shadows: -0.2], shadow: 0x3C4C92, high: 0x7FA0A8, toning: 0.45),
        .init("Glacier", "Cool", [.temperature: -0.22, .brightness: 0.15, .saturation: -0.25], high: 0x7896AC, toning: 0.3),
        .init("Violet hour", "Cool", [.tint: 0.18, .contrast: 0.08], shadow: 0x5A4A94, high: 0x9A8AA6, toning: 0.45),
        .init("Chalk", "Fade", [.fade: 0.6, .contrast: -0.15, .saturation: -0.25, .brightness: 0.08]),
        .init("Linen", "Fade", [.fade: 0.45, .temperature: 0.12, .saturation: -0.3], high: 0x9A8E7C, toning: 0.25),
        .init("Mist", "Fade", [.fade: 0.5, .temperature: -0.12, .contrast: -0.2], shadow: 0x6E8290, toning: 0.3),
        .init("Pressed flower", "Fade", [.fade: 0.42, .saturation: -0.18], shadow: 0x8A6A7C, high: 0x9C9A7A, toning: 0.4),
        .init("Newsprint", "Fade", [.fade: 0.35, .saturation: -0.6, .contrast: 0.18], high: 0x98907E, toning: 0.3),
        .init("Signal", "Bold", [.contrast: 0.35, .saturation: 0.35]),
        .init("Market", "Bold", [.vibrance: 0.6, .contrast: 0.18, .brightness: 0.05]),
        .init("Neon sign", "Bold", [.contrast: 0.35, .saturation: 0.4], shadow: 0x5030A0, high: 0xC06090, toning: 0.35),
        .init("Bleach", "Bold", [.contrast: 0.5, .saturation: -0.45, .highlights: 0.15]),
        .init("Cross", "Bold", [.contrast: 0.3, .saturation: 0.2], shadow: 0x305C9C, high: 0xB4A848, toning: 0.5),
        .init("Lagoon", "Bold", [.saturation: 0.2, .contrast: 0.2, .hue: 0.04], shadow: 0x20808A, high: 0xC88A5A, toning: 0.45),
        .init("Graphite", "Mono", [.contrast: 0.1], mono: true),
        .init("Ink", "Mono", [.contrast: 0.55, .blacks: -0.25], mono: true),
        .init("Silver", "Mono", [.brightness: 0.12, .contrast: -0.05, .fade: 0.2], mono: true),
        .init("Sepia", "Mono", [.contrast: 0.05], mono: true, shadow: 0x7A5636, high: 0xA68C62, toning: 0.6),
        .init("Cyanotype", "Mono", [.contrast: 0.15], mono: true, shadow: 0x20508E, high: 0x84969E, toning: 0.8),
        .init("Selenium", "Mono", [.contrast: 0.2, .fade: 0.12], mono: true, shadow: 0x6E5682, high: 0x8E8886, toning: 0.5),
    ]
    static func find(_ id: String?) -> FilterPreset? { all.first { $0.id == id } }
}

/// Turns sliders into a colour function.
struct ToneMap {
    private var tables: [[Float]] = []
    private var sat: Float, vib: Float, hue: Float
    private var hsl: HSLBands?

    init(_ a: Adjustments, _ curves: Curves = Curves(), _ hsl: HSLBands = HSLBands()) {
        sat = 1 + Float(a[.saturation]); vib = Float(a[.vibrance]); hue = Float(a[.hue]) * 180
        self.hsl = hsl.isIdentity ? nil : hsl
        let master = Curves.table(curves.y[0])
        let t = Float(a[.temperature]), g = Float(a[.tint])
        let gain: [Float] = [1 + 0.22 * t + 0.08 * g, 1 - 0.12 * g + 0.02 * t, 1 - 0.26 * t + 0.08 * g]
        let ev = powf(2, Float(a[.exposure]) * 1.6), br = powf(2, -Float(a[.brightness]) * 0.9)
        let con = Float(a[.contrast]), dz = Float(a[.dehaze])
        let hi = Float(a[.highlights]), sh = Float(a[.shadows]), wh = Float(a[.whites]), bl = Float(a[.blacks])
        let fade = Float(a[.fade])
        for ch in 0..<3 {
            let own = Curves.table(curves.y[ch + 1])
            tables.append((0..<1024).map { i in
                var x = Float(i) / 1023
                // Exposure and white balance act on light, not on encoded values.
                var lin = powf(x, 2.2) * ev * powf(gain[ch], 2.2)
                if ev > 1 || gain[ch] > 1 { lin = lin > 0.8 ? 0.8 + 0.2 * (1 - expf(-(lin - 0.8) / 0.2)) : lin }
                x = powf(clamp01(lin), 1 / 2.2)
                x = powf(x, br)
                if con != 0 {
                    let k = con > 0 ? 1 + con * 2.2 : 1 + con * 0.75
                    if con > 0 {
                        let f: (Float) -> Float = { 1 / (1 + expf(-k * 2 * ($0 - 0.5))) }
                        let s = (f(x) - f(0)) / (f(1) - f(0))
                        x = x + (s - x) * min(1, con * 1.6)
                    } else { x = 0.5 + (x - 0.5) * k }
                }
                x += sh * 0.32 * x * powf(1 - x, 2.2) * 2.6
                x += hi * 0.32 * powf(x, 2.2) * (1 - x) * 2.6
                x += wh * 0.18 * powf(x, 3)
                x += bl * 0.18 * powf(1 - x, 4)
                if dz != 0 { x = x - dz * 0.14 * powf(1 - x, 1.5); if dz > 0 { x = x * (1 + dz * 0.12) } }
                x = clamp01(x)
                x = sampleSmooth(own, sampleSmooth(master, x))
                x = fade * 0.16 + x * (1 - fade * 0.24)
                return clamp01(x)
            })
        }
    }

    func callAsFunction(_ c: RGB) -> RGB {
        var o = RGB(at(0, c.x), at(1, c.y), at(2, c.z))
        if sat != 1 || vib != 0 {
            let l = luma(o)
            let chroma = max(o.x, o.y, o.z) - min(o.x, o.y, o.z)
            let k = max(0, sat * (1 + vib * (1 - chroma)))
            o = clamp01(RGB(repeating: l) + (o - RGB(repeating: l)) * k)
        }
        if hue != 0 || hsl != nil {
            var (h, s, l) = rgbToHSL(o)
            if let hsl {
                let (i, j, t) = Self.bands(h)
                let f = { (a: [Double]) -> Float in Float(a[i]) * (1 - t) + Float(a[j]) * t }
                let weight = smooth(0.02, 0.18, s)   // leave greys alone
                h += f(hsl.hue) * 40 * weight
                s = clamp01(s * (1 + f(hsl.sat) * weight))
                l = clamp01(l + f(hsl.lum) * 0.3 * weight * s)
            }
            o = hslToRGB(h + hue, s, l)
        }
        return clamp01(o)
    }

    private func at(_ ch: Int, _ x: Float) -> Float { tables[ch][Int(clamp01(x) * 1023 + 0.5)] }

    static func bands(_ h: Float) -> (Int, Int, Float) {
        let hs = HSLBands.hues
        for i in 0..<8 {
            let a = hs[i], b = i == 7 ? 360 : hs[i + 1]
            if h >= a && h <= b { return (i, (i + 1) % 8, (h - a) / (b - a)) }
        }
        return (0, 1, 0)
    }
}

private func sampleSmooth(_ t: [Float], _ x: Float) -> Float {
    let p = clamp01(x) * Float(t.count - 1), i = min(t.count - 2, Int(p))
    return t[i] + (t[i + 1] - t[i]) * (p - Float(i))
}

struct ColorRecipe: Hashable {
    var adjust = Adjustments()
    var curves = Curves()
    var hsl = HSLBands()
    var filter: String?
    var amount = 1.0

    static let colorKeys: Set<AdjustKey> = Set(AdjustKey.allCases).subtracting([.clarity, .sharpen, .vignette, .grain])

    init(_ l: Layer) {
        adjust = Adjustments(l.adjust.v.filter { Self.colorKeys.contains($0.key) })
        curves = l.curves; hsl = l.hsl; filter = l.filter; amount = l.filter == nil ? 1 : l.filterAmount
    }
    init(filter: String) { self.filter = filter }

    var isIdentity: Bool { adjust.isIdentity && curves.isIdentity && hsl.isIdentity && (filter == nil || amount == 0) }

    func function() -> (RGB) -> RGB {
        let base = ToneMap(adjust, curves, hsl)
        guard let f = FilterPreset.find(filter), amount > 0 else { return { base($0) } }
        let look = ToneMap(f.adjust), k = Float(amount)
        return { c in
            let a = base(c)
            var b = a
            if f.mono { b = RGB(repeating: luma(b)) }
            b = look(b)
            if f.toning > 0 {
                let l = luma(b)
                let s = f.shadowTint - RGB(repeating: luma(f.shadowTint)), h = f.highTint - RGB(repeating: luma(f.highTint))
                b = clamp01(b + (s * (1 - smooth(0, 0.75, l)) + h * smooth(0.25, 1, l)) * f.toning)
            }
            return mix(a, b, k)
        }
    }

    /// RGBA float cube, red varying fastest, as Core Image expects.
    func cube(_ n: Int = 33) -> [Float] {
        let f = function()
        var out = [Float](repeating: 1, count: n * n * n * 4)
        let s = 1 / Float(n - 1)
        var i = 0
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let c = f(RGB(Float(r), Float(g), Float(b)) * s)
            out[i] = c.x; out[i + 1] = c.y; out[i + 2] = c.z
            i += 4
        } } }
        return out
    }
}

/// One-tap enhance from the picture's own histogram. No model, just measurements.
func autoAdjust(_ p: PixelBuffer) -> Adjustments {
    var hist = [Int](repeating: 0, count: 256), n = 0
    var sum = RGB(repeating: 0), chroma: Float = 0
    let step = max(1, p.width * p.height / 60_000)
    var i = 0
    while i < p.width * p.height {
        let q = p.data + i * 4
        i += step
        guard q[3] > 200 else { continue }
        let c = RGB(Float(q[0]), Float(q[1]), Float(q[2])) / 255
        hist[Int(luma(c) * 255)] += 1; n += 1; sum += c
        chroma += max(c.x, c.y, c.z) - min(c.x, c.y, c.z)
    }
    guard n > 0 else { return Adjustments() }
    func pct(_ f: Double) -> Double {
        var acc = 0
        for (v, k) in hist.enumerated() { acc += k; if Double(acc) >= Double(n) * f { return Double(v) / 255 } }
        return 1
    }
    func lim(_ x: Double, _ m: Double) -> Double { min(m, max(-m, x)) }
    let lo = pct(0.01), mid = pct(0.5), hi = pct(0.99)
    var a = Adjustments()
    a[.exposure] = lim((0.95 - hi) * 0.7, 0.35)
    a[.brightness] = lim((0.46 - mid) * 0.7, 0.3)
    a[.contrast] = lim((0.86 - (hi - lo)) * 0.8 + 0.06, 0.4)
    a[.blacks] = lim(-(lo - 0.03) * 1.6, 0.5)
    a[.shadows] = mid < 0.35 ? 0.2 : 0.06
    let m = sum / Float(n)
    a[.temperature] = lim(Double(m.z - m.x) * 0.45, 0.18)
    a[.vibrance] = lim(0.42 - Double(chroma / Float(n)), 0.3)
    return a
}

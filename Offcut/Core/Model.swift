import Foundation

// The document model. Everything here is a value type, so undo is a stack of snapshots.
// Coordinates are canvas pixels with the origin at the top left; angles are radians, clockwise.

struct Vec: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    static let zero = Vec(0, 0)
    static func + (a: Vec, b: Vec) -> Vec { Vec(a.x + b.x, a.y + b.y) }
    static func - (a: Vec, b: Vec) -> Vec { Vec(a.x - b.x, a.y - b.y) }
    static func * (a: Vec, s: Double) -> Vec { Vec(a.x * s, a.y * s) }
    var length: Double { (x * x + y * y).squareRoot() }
    func rotated(_ t: Double) -> Vec { Vec(x * cos(t) - y * sin(t), x * sin(t) + y * cos(t)) }
}

struct Rect: Codable, Hashable, Sendable {
    var x: Double, y: Double, w: Double, h: Double
    init(_ x: Double, _ y: Double, _ w: Double, _ h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    var center: Vec { Vec(x + w / 2, y + h / 2) }
    func intersection(_ o: Rect) -> Rect {
        let a = max(x, o.x), b = max(y, o.y)
        return Rect(a, b, max(0, min(x + w, o.x + o.w) - a), max(0, min(y + h, o.y + o.h) - b))
    }
}

struct RGBA: Codable, Hashable, Sendable {
    var r: Double, g: Double, b: Double, a: Double
    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }
    init(hex: UInt32, a: Double = 1) {
        self.init(Double((hex >> 16) & 255) / 255, Double((hex >> 8) & 255) / 255, Double(hex & 255) / 255, a)
    }
    static let white = RGBA(1, 1, 1)
    static let black = RGBA(0, 0, 0)
    static let clear = RGBA(0, 0, 0, 0)
}

enum BlendMode: String, Codable, CaseIterable, Hashable {
    case normal, multiply, screen, overlay, softLight, hardLight, darken, lighten
    case colorDodge, colorBurn, linearDodge, difference, exclusion, hue, saturation, color, luminosity
    var title: String {
        switch self {
        case .softLight: "Soft light"
        case .hardLight: "Hard light"
        case .colorDodge: "Dodge"
        case .colorBurn: "Burn"
        case .linearDodge: "Add"
        default: rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }
}

enum TextAlign: String, Codable, CaseIterable, Hashable { case left, center, right }

struct TextStyle: Codable, Hashable {
    var text = "Your text"
    var font = "AvenirNext-Bold"
    var size = 120.0
    var color = RGBA.white
    var color2: RGBA?            // second gradient colour
    var align = TextAlign.center
    var tracking = 0.0           // fraction of font size
    var lineSpacing = 0.0        // fraction of font size
    var strokeWidth = 0.0        // fraction of font size
    var strokeColor = RGBA.black
    var plate = 0.0              // background opacity
    var plateColor = RGBA.black
    var bend = 0.0               // -1...1, arc
}

struct ShapeStyle: Codable, Hashable {
    var shape: ShapeKind
    var fill = RGBA(hex: 0xFF4B33)
    var fill2: RGBA?
    var filled = true
    var strokeWidth = 0.0        // fraction of the shape size
    var strokeColor = RGBA.white
    var size = Vec(400, 400)
}

enum LayerContent: Codable, Hashable {
    case image(id: String, size: Vec)
    case text(TextStyle)
    case shape(ShapeStyle)
}

struct EffectSetting: Codable, Hashable {
    var id: String
    var amount = 0.5
    var detail = 0.5
    var angle = 0.0
    var center = Vec(0.5, 0.5)   // unit coordinates in the layer
    var color = RGBA(hex: 0x1C2B8C)
    var color2 = RGBA(hex: 0xFFD9C7)
    var mix = 1.0
}

struct Layer: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var content: LayerContent
    var center: Vec
    var scale = 1.0
    var rotation = 0.0
    var flipX = false
    var flipY = false
    var opacity = 1.0
    var blend = BlendMode.normal
    var hidden = false
    var locked = false
    // Looks
    var adjust = Adjustments()
    var curves = Curves()
    var hsl = HSLBands()
    var filter: String?
    var filterAmount = 1.0
    var effect: EffectSetting?
    var effectMask: String?      // image id; white keeps the effect
    var mask: String?            // image id; white keeps the layer
    var tiltX = 0.0              // perspective, -1...1
    var tiltY = 0.0
    // Sticker treatment
    var outline = 0.0
    var outlineColor = RGBA.white
    var shadow = 0.0
    var shadowColor = RGBA.black
    var radius = 0.0             // rounded corners, 0...1
    var clip: Rect?              // canvas area this layer may show in, so a border never uncovers cropped parts

    var isImage: Bool { if case .image = content { return true }; return false }
    var imageID: String? { if case .image(let id, _) = content { return id }; return nil }

    /// Everything that affects this layer's pixels, but not where it sits.
    var lookKey: Layer {
        var l = self
        l.center = .zero; l.rotation = 0; l.flipX = false; l.flipY = false
        l.opacity = 1; l.blend = .normal; l.hidden = false; l.locked = false; l.name = ""
        l.scale = 1; l.clip = nil     // drawing resolution is tracked separately
        return l
    }
}

enum Background: Codable, Hashable {
    case clear
    case color(RGBA)
    case gradient(RGBA, RGBA, angle: Double)
    case blur(Double)
}

enum FrameKind: String, Codable, CaseIterable, Hashable {
    case line, inset, rounded, polaroid, film, corners, torn
    var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

struct FrameStyle: Codable, Hashable {
    var kind: FrameKind
    var width = 0.35
    var color = RGBA.white
}

struct Document: Codable, Hashable {
    var size: Vec
    var background = Background.color(.white)
    var layers: [Layer] = []
    var frame: FrameStyle?

    func index(_ id: UUID?) -> Int? { layers.firstIndex { $0.id == id } }

    var imageIDs: Set<String> {
        var s = Set<String>()
        for l in layers {
            for id in [l.imageID, l.mask, l.effectMask] { if let id { s.insert(id) } }
        }
        return s
    }

    // MARK: Canvas geometry. Applied to every layer, so nothing outside the crop is lost.

    mutating func crop(to r: Rect) {
        size = Vec(max(1, r.w.rounded()), max(1, r.h.rounded()))
        for i in layers.indices { layers[i].center = layers[i].center - Vec(r.x, r.y); layers[i].clip?.x -= r.x; layers[i].clip?.y -= r.y }
    }

    mutating func rotate90() {
        let old = size
        size = Vec(old.y, old.x)
        for i in layers.indices {
            let c = layers[i].center
            layers[i].center = Vec(old.y - c.y, c.x)
            layers[i].rotation += .pi / 2
            if let c = layers[i].clip { layers[i].clip = Rect(old.y - c.y - c.h, c.x, c.h, c.w) }
        }
    }

    mutating func flip(horizontal: Bool) {
        for i in layers.indices {
            if horizontal {
                layers[i].center.x = size.x - layers[i].center.x
                layers[i].flipX.toggle()
            } else {
                layers[i].center.y = size.y - layers[i].center.y
                layers[i].flipY.toggle()
            }
            layers[i].rotation = -layers[i].rotation
            if let c = layers[i].clip {
                if horizontal { layers[i].clip?.x = size.x - c.x - c.w } else { layers[i].clip?.y = size.y - c.y - c.h }
            }
        }
    }

    /// Rotates the picture by a small angle and zooms just enough that no corner is exposed.
    mutating func straighten(_ angle: Double) {
        guard angle != 0 else { return }
        let k = Geometry.coverScale(size, angle: angle)
        let c = size * 0.5
        for i in layers.indices {
            layers[i].center = c + (layers[i].center - c).rotated(angle) * k
            layers[i].rotation += angle
            layers[i].scale *= k
        }
    }

    /// Changes the canvas around the picture without moving the picture relative to its centre.
    mutating func resizeCanvas(to new: Vec) {
        let d = (new - size) * 0.5, old = Rect(0, 0, size.x, size.y)
        size = new
        for i in layers.indices {
            layers[i].center = layers[i].center + d
            guard layers[i].locked else { continue }
            var c = (layers[i].clip ?? old).intersection(old)
            c.x += d.x; c.y += d.y
            layers[i].clip = c
        }
    }
}

enum Geometry {
    static func coverScale(_ s: Vec, angle: Double) -> Double {
        let c = abs(cos(angle)), n = abs(sin(angle))
        return max(c + n * s.y / s.x, c + n * s.x / s.y)
    }

    static func layerToCanvas(_ l: Layer, size: Vec, _ p: Vec) -> Vec {
        var q = (p - size * 0.5) * l.scale
        if l.flipX { q.x = -q.x }
        if l.flipY { q.y = -q.y }
        return q.rotated(l.rotation) + l.center
    }

    static func canvasToLayer(_ l: Layer, size: Vec, _ p: Vec) -> Vec {
        var q = (p - l.center).rotated(-l.rotation)
        if l.flipX { q.x = -q.x }
        if l.flipY { q.y = -q.y }
        return q * (1 / max(l.scale, 1e-6)) + size * 0.5
    }

    static func hit(_ l: Layer, size: Vec, at p: Vec, slop: Double) -> Bool {
        let q = canvasToLayer(l, size: size, p)
        let s = slop / max(l.scale, 1e-6)
        return q.x >= -s && q.y >= -s && q.x <= size.x + s && q.y <= size.y + s
    }

    enum Handle: Hashable { case move, tl, tr, bl, br, l, r, t, b }

    /// Drags one crop handle, keeping the rect inside `bounds`, with an optional locked ratio (w / h).
    static func dragCrop(_ r: Rect, _ h: Handle, by d: Vec, in bounds: Vec, ratio: Double?, minSide: Double) -> Rect {
        if h == .move {
            return Rect(min(max(0, r.x + d.x), bounds.x - r.w), min(max(0, r.y + d.y), bounds.y - r.h), r.w, r.h)
        }
        let left = h == .tl || h == .bl || h == .l, right = h == .tr || h == .br || h == .r
        let top = h == .tl || h == .tr || h == .t, bottom = h == .bl || h == .br || h == .b
        var x0 = r.x, y0 = r.y, x1 = r.x + r.w, y1 = r.y + r.h
        if left { x0 = min(max(0, x0 + d.x), x1 - minSide) }
        if right { x1 = max(min(bounds.x, x1 + d.x), x0 + minSide) }
        if top { y0 = min(max(0, y0 + d.y), y1 - minSide) }
        if bottom { y1 = max(min(bounds.y, y1 + d.y), y0 + minSide) }
        guard let ratio else { return Rect(x0, y0, x1 - x0, y1 - y0) }
        var w = x1 - x0, hh = y1 - y0
        if left || right { hh = w / ratio } else { w = hh * ratio }
        // Anchor the opposite side, then shrink until it fits.
        let ax = left ? x1 : (right ? x0 : r.x + r.w / 2)
        let ay = top ? y1 : (bottom ? y0 : r.y + r.h / 2)
        let roomX = left ? ax : (right ? bounds.x - ax : 2 * min(ax, bounds.x - ax))
        let roomY = top ? ay : (bottom ? bounds.y - ay : 2 * min(ay, bounds.y - ay))
        let k = min(1, min(roomX / w, roomY / hh))
        w *= k; hh *= k
        return Rect(left ? ax - w : (right ? ax : ax - w / 2), top ? ay - hh : (bottom ? ay : ay - hh / 2), w, hh)
    }

    static func centeredCrop(_ s: Vec, ratio: Double) -> Rect {
        let w = min(s.x, s.y * ratio), h = w / ratio
        return Rect((s.x - w) / 2, (s.y - h) / 2, w, h)
    }
}

/// Maps between canvas pixels and view points.
struct Viewport: Equatable {
    var view = Vec(1, 1)
    var canvas = Vec(1, 1)
    var zoom = 1.0
    var pan = Vec.zero
    var inset = 14.0

    var fit: Double { max(1e-6, min((view.x - inset * 2) / canvas.x, (view.y - inset * 2) / canvas.y)) }
    var scale: Double { fit * zoom }
    var origin: Vec { (view - canvas * scale) * 0.5 + pan }
    func toView(_ p: Vec) -> Vec { origin + p * scale }
    func toCanvas(_ p: Vec) -> Vec { (p - origin) * (1 / scale) }

    mutating func zoom(by f: Double, around p: Vec) {
        let before = toCanvas(p)
        zoom = min(24, max(0.5, zoom * f))
        pan = pan + (p - toView(before))
    }

    mutating func settle() {
        if zoom <= 1 { zoom = 1; pan = .zero; return }
        let s = canvas * scale
        let limX = max(0, (s.x - view.x) / 2 + view.x * 0.35), limY = max(0, (s.y - view.y) / 2 + view.y * 0.35)
        pan = Vec(min(limX, max(-limX, pan.x)), min(limY, max(-limY, pan.y)))
    }
}

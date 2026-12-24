import SwiftUI
import CoreImage

/// One visit to a brush tool. It owns the pixels being changed until Done or Cancel.
@MainActor @Observable
final class PixelSession {
    enum Mode { case retouch, warp, draw, mask, effectMask }
    enum CutTool: String, CaseIterable { case lasso, brush, wand, shape
        var symbol: String { switch self { case .lasso: "lasso"; case .brush: "paintbrush"; case .wand: "wand.and.rays"; case .shape: "star" } }
        var title: String { rawValue.capitalized }
    }

    let mode: Mode
    let layerID: UUID
    var kind: BrushKind
    var warp = WarpKind.push
    var cut = CutTool.lasso
    var adding = true
    var size = 0.3               // slider position, 0...1
    var hardness = 0.7
    var strength = 1.0
    var color = RGBA(hex: 0xFF4B33)
    var tolerance = 0.18
    var contiguous = true
    var feather = 0.0
    var cloneSource: Vec?        // buffer pixels
    var choosingSource = false
    var lasso: [Vec] = []        // canvas pixels
    var fingertip: Vec?          // canvas pixels
    private(set) var changes = 0

    @ObservationIgnored let engine: StrokeEngine?
    @ObservationIgnored let warper: WarpEngine?
    @ObservationIgnored let reference: PixelBuffer?     // what the wand reads
    @ObservationIgnored private let live: LiveTexture
    @ObservationIgnored private var cloneOffset: Vec?
    @ObservationIgnored private var untouched = true
    @ObservationIgnored private var working = false

    init?(mode: Mode, layerID: UUID, buffer: PixelBuffer, reference: PixelBuffer? = nil, kind: BrushKind, fresh: Bool = true) {
        self.mode = mode; self.layerID = layerID; self.kind = kind; self.reference = reference
        untouched = fresh
        if mode == .warp { warper = WarpEngine(buffer); engine = nil } else { engine = StrokeEngine(buffer); warper = nil }
        guard let device = Renderer.device, let t = LiveTexture(warper?.pixels ?? buffer, device: device) else { return nil }
        live = t
        if mode == .draw { size = 0.18 }
        if mode == .warp { size = 0.6; strength = 0.6 }
    }

    var pixels: PixelBuffer { live.buffer }
    var preview: Live { Live(layer: layerID, role: mode == .mask ? .mask : (mode == .effectMask ? .effectMask : .pixels), image: live.image) }
    var canUndo: Bool { _ = changes; return !(engine?.undoStack.isEmpty ?? true) || (warper?.canUndo ?? false) }
    var canRedo: Bool { _ = changes; return !(engine?.redoStack.isEmpty ?? true) || (warper?.canRedo ?? false) }
    /// Brush radius on screen, in points, so zooming in gives a finer brush.
    var radius: Double { 3 + size * size * 90 }

    private func settings(_ r: Double) -> BrushSettings {
        var s = BrushSettings()
        s.kind = kind; s.radius = r; s.hardness = hardness; s.strength = strength; s.color = color
        s.cloneOffset = cloneOffset ?? .zero
        if mode == .mask || mode == .effectMask { s.kind = adding ? .keep : .remove; s.strength = 1 }
        return s
    }

    /// `p` is in buffer pixels, `c` in canvas pixels, `r` the radius in buffer pixels.
    func down(_ p: Vec, canvas c: Vec, radius r: Double) {
        fingertip = c
        if mode == .mask && cut == .lasso { lasso = [c]; return }
        if mode == .mask && cut != .brush { return }
        if kind == .clone && mode == .retouch {
            if choosingSource || cloneSource == nil { cloneSource = p; cloneOffset = nil; choosingSource = false; Haptic.tick(); return }
            if cloneOffset == nil, let s = cloneSource { cloneOffset = s - p }
        }
        working = true
        if let warper { warper.begin(at: p); if warp != .push { live.upload(warper.move(to: p, kind: warp, radius: r, strength: strength)) } } else if let engine {
            if mode == .mask && untouched && adding { clear() }
            live.upload(engine.begin(settings(r), at: p))
        }
        untouched = false
    }

    func move(_ p: Vec, canvas c: Vec, radius r: Double) {
        fingertip = c
        if !lasso.isEmpty { lasso.append(c); return }
        guard working else { return }
        if let warper { live.upload(warper.move(to: p, kind: warp, radius: r, strength: strength)) } else if let engine { live.upload(engine.move(to: p)) }
    }

    /// Grow, shrink, twist and restore keep working while the finger rests in one place.
    var repeats: Bool { mode == .warp && warp != .push }
    func hold(_ p: Vec, radius r: Double) {
        guard working, repeats, let warper else { return }
        live.upload(warper.move(to: p, kind: warp, radius: r, strength: strength))
    }

    func up(_ p: Vec, polygon: [Vec]) {
        fingertip = nil
        if mode == .mask {
            switch cut {
            case .lasso: lasso = []; if polygon.count > 6 { region { Selection.polygon(polygon, to: $0, add: self.adding) } }; return
            case .wand:
                guard let reference else { return }
                let k = Double(reference.width) / Double(pixels.width)
                let hit = Selection.wand(reference, x: Int(p.x * k), y: Int(p.y * k), tolerance: tolerance, contiguous: contiguous)
                region { Selection.apply(hit, to: $0, add: self.adding) }
                return
            case .shape: return
            case .brush: break
            }
        }
        guard working else { return }
        working = false
        if let engine { live.upload(engine.end()) }
        changes += 1
    }

    func cancelStroke() {
        fingertip = nil; lasso = []
        guard working else { return }
        working = false
        if let engine { live.upload(engine.cancel()) } else if let warper { live.upload(warper.cancel()) }
    }

    func undo() { live.upload(engine?.undo() ?? warper?.undo() ?? .none); changes += 1 }
    func redo() { live.upload(engine?.redo() ?? warper?.redo() ?? .none); changes += 1 }

    // MARK: Whole-mask changes

    private func region(_ f: @escaping (PixelBuffer) -> Void) {
        guard let engine else { return }
        let first = untouched && adding
        untouched = false
        live.upload(engine.record {
            // The first "keep" selection means "only this", so start from nothing.
            if first { engine.pixels.fill(0, 0, 0, 0) }
            f(engine.pixels)
        })
        changes += 1
        Haptic.tick()
    }
    private func clear() { guard let engine else { return }; live.upload(engine.record { engine.pixels.fill(0, 0, 0, 0) }) }

    func invert() { untouched = false; region { Selection.invert($0) } }
    func reset() { region { $0.fill(255, 255, 255, 255) }; untouched = true }
    func stamp(_ shape: ShapeKind) {
        let w = Double(pixels.width), h = Double(pixels.height), s = min(w, h) * 0.94
        let r = Rect((w - s) / 2, (h - s) / 2, s, s)
        let clip = adding
        untouched = true; adding = true
        region { m in for ring in shape.path.flattened(in: r) { Selection.polygon(ring, to: m, add: true) } }
        adding = clip
        if shape == .ring { let q = s * 0.68; region { m in for g in ShapeKind.circle.path.flattened(in: Rect((w - q) / 2, (h - q) / 2, q, q)) { Selection.polygon(g, to: m, add: false) } } }
    }

    /// The finished pixels, with any edge softening applied.
    func result() -> CGImage? {
        if (mode == .mask || mode == .effectMask), feather > 0 {
            let r = Int(feather * Double(max(pixels.width, pixels.height)) * 0.012)
            return pixels.blurred(max(1, r)).cgImage
        }
        return pixels.cgImage
    }
}

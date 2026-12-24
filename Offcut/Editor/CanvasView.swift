import SwiftUI
import MetalKit
import CoreImage

/// The Metal canvas. It draws only when something changes, and handles every finger itself.
struct CanvasView: UIViewRepresentable {
    let editor: Editor

    func makeUIView(context: Context) -> CanvasMetalView { CanvasMetalView(editor: editor) }
    func updateUIView(_ v: CanvasMetalView, context: Context) { v.setNeedsDisplay() }
}

final class CanvasMetalView: MTKView, MTKViewDelegate, UIGestureRecognizerDelegate {
    private let editor: Editor
    private let queue: MTLCommandQueue?
    private let inFlight = DispatchSemaphore(value: 3)

    // One-finger state
    private var start = Vec.zero
    private var startCenter = Vec.zero
    private var startPan = Vec.zero
    private var dragging = false
    private var painting = false
    private var multi = false
    private var finger = Vec.zero
    private var holding: Task<Void, Never>?

    init(editor: Editor) {
        self.editor = editor
        queue = Renderer.device?.makeCommandQueue()
        super.init(frame: .zero, device: Renderer.device)
        delegate = self
        framebufferOnly = false
        colorPixelFormat = .bgra8Unorm
        isPaused = true
        enableSetNeedsDisplay = true
        isMultipleTouchEnabled = true
        isOpaque = true
        backgroundColor = Theme.canvas.ui
        editor.requestDraw = { [weak self] in self?.setNeedsDisplay() }

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        let turn = UIRotationGestureRecognizer(target: self, action: #selector(turned(_:)))
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.minimumNumberOfTouches = 2; pan.maximumNumberOfTouches = 2
        for g in [pinch, turn, pan] as [UIGestureRecognizer] { g.delegate = self; g.cancelsTouchesInView = false; addGestureRecognizer(g) }
        isAccessibilityElement = true
        accessibilityLabel = "Photo canvas"
    }
    required init(coder: NSCoder) { fatalError("Not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let s = Vec(bounds.size)
        if s.x > 1, editor.viewport.view != s { editor.viewport.view = s; setNeedsDisplay() }
    }

    // MARK: Drawing

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { setNeedsDisplay() }

    func draw(in view: MTKView) {
        guard drawableSize.width > 1, bounds.width > 1, let drawable = currentDrawable, let buffer = queue?.makeCommandBuffer() else { return }
        inFlight.wait()
        let gate = inFlight
        buffer.addCompletedHandler { _ in gate.signal() }
        let img = editor.screenImage(drawableSize, contentScale: Double(drawableSize.width / bounds.width))
        let dest = CIRenderDestination(width: Int(drawableSize.width), height: Int(drawableSize.height), pixelFormat: colorPixelFormat,
                                       commandBuffer: buffer, mtlTextureProvider: { drawable.texture })
        dest.colorSpace = sRGB
        _ = try? Renderer.context.startTask(toRender: img, to: dest)
        buffer.present(drawable)
        buffer.commit()
    }

    // MARK: One finger

    private var movable: Bool { (editor.tool == nil || [.blend, .outline, .corners, .textStyle, .shapeStyle].contains(editor.tool)) && editor.session == nil }

    private func point(_ t: UITouch) -> Vec { Vec(t.location(in: self)) }

    private func buffer(_ s: PixelSession, _ v: Vec) -> (Vec, Vec, Double)? {
        guard let i = editor.doc.index(s.layerID) else { return nil }
        let l = editor.doc.layers[i], n = editor.renderer.size(l.content), c = editor.viewport.toCanvas(v)
        let k = Double(s.pixels.width) / n.x
        return (Geometry.canvasToLayer(l, size: n, c) * k, c, s.radius / editor.viewport.scale / l.scale * k)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        if (event?.allTouches?.count ?? 1) > 1 || multi { stopForMulti(); return }
        start = point(t); dragging = false
        startPan = editor.viewport.pan
        if editor.picking || editor.comparing { return }
        if let s = editor.session, let (p, c, r) = buffer(s, start) {
            painting = true
            s.down(p, canvas: c, radius: r); setNeedsDisplay()
            finger = start
            if s.repeats { keepHolding() }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !multi, let t = touches.first else { return }
        let p = point(t)
        if painting, let s = editor.session {
            finger = p
            for c in event?.coalescedTouches(for: t) ?? [t] {
                if let (b, canvas, r) = buffer(s, point(c)) { s.move(b, canvas: canvas, radius: r) }
            }
            setNeedsDisplay(); return
        }
        if editor.picking { return }
        let d = p - start
        if !dragging {
            guard d.length > 5 else { return }
            dragging = true
            if movable {
                // Grab the layer under the finger, unless the selected one is already there.
                let c = editor.viewport.toCanvas(start)
                if let l = editor.selected, !l.locked, Geometry.hit(l, size: editor.renderer.size(l.content), at: c, slop: 16 / editor.viewport.scale) {} else if editor.tool == nil { editor.selection = hit(c)?.id }
                if let l = editor.selected { startCenter = l.center; editor.beginGesture() }
            }
        }
        if movable, let l = editor.selected, let i = editor.doc.index(l.id), !l.locked {
            var c = startCenter + d * (1 / editor.viewport.scale)
            let mid = editor.doc.size * 0.5, near = 7 / editor.viewport.scale
            let sx = abs(c.x - mid.x) < near, sy = abs(c.y - mid.y) < near
            if sx { c.x = mid.x }
            if sy { c.y = mid.y }
            if (sx && !editor.snapX) || (sy && !editor.snapY) { Haptic.tick() }
            if editor.snapX != sx { editor.snapX = sx }
            if editor.snapY != sy { editor.snapY = sy }
            editor.doc.layers[i].center = c
        } else if editor.viewport.zoom > 1 {
            editor.viewport.pan = startPan + d; setNeedsDisplay()
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { if (event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.isEmpty ?? true) { multi = false } }
        guard !multi, let t = touches.first else { return }
        let v = point(t), c = editor.viewport.toCanvas(v)
        if painting, let s = editor.session, let (p, _, _) = buffer(s, v) {
            painting = false
            let poly = s.lasso.compactMap { buffer(s, editor.viewport.toView($0))?.0 }
            s.up(p, polygon: poly); setNeedsDisplay(); return
        }
        painting = false
        if editor.picking { editor.pick(at: c); return }
        if dragging { finishDrag(); return }
        guard movable else { return }
        let h = hit(c)
        if t.tapCount == 2 {
            if let h, case .text = h.content, h.name == "Text" { editor.selection = h.id; editor.editingText = h.id; editor.sheet = .text } else {
                editor.viewport.zoom = 1; editor.viewport.pan = .zero; setNeedsDisplay()
            }
        } else if editor.tool == nil, editor.selection != h?.id { editor.selection = h?.id; if h != nil { Haptic.tick() } }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        editor.session?.cancelStroke(); painting = false; multi = false
        if dragging { finishDrag() }
        setNeedsDisplay()
    }

    private func keepHolding() {
        holding?.cancel()
        holding = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard let self, self.painting, !Task.isCancelled, let s = self.editor.session, let (p, _, r) = self.buffer(s, self.finger) else { return }
                s.hold(p, radius: r); self.setNeedsDisplay()
            }
        }
    }

    private func finishDrag() {
        dragging = false
        if editor.snapX { editor.snapX = false }
        if editor.snapY { editor.snapY = false }
        editor.endGesture(); editor.viewport.settle(); setNeedsDisplay()
    }

    private func stopForMulti() {
        multi = true
        if painting { editor.session?.cancelStroke(); painting = false; setNeedsDisplay() }
        if dragging { finishDrag() }
    }

    private func hit(_ c: Vec) -> Layer? {
        editor.doc.layers.last { !$0.hidden && !$0.locked && Geometry.hit($0, size: editor.renderer.size($0.content), at: c, slop: 8 / editor.viewport.scale) }
    }

    // MARK: Two fingers: transform the selected layer, or zoom the canvas

    private var movesLayer: Bool { movable && editor.selected.map { !$0.locked } == true }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        step(g) {
            if movesLayer, let i = editor.doc.index(editor.selection) {
                editor.doc.layers[i].scale = min(60, max(0.01, editor.doc.layers[i].scale * Double(g.scale)))
            } else if editor.tool != .crop { editor.viewport.zoom(by: Double(g.scale), around: Vec(g.location(in: self))) }
            g.scale = 1
        }
    }
    @objc private func turned(_ g: UIRotationGestureRecognizer) {
        step(g) {
            if movesLayer, let i = editor.doc.index(editor.selection) { editor.doc.layers[i].rotation += Double(g.rotation) }
            g.rotation = 0
        }
    }
    @objc private func panned(_ g: UIPanGestureRecognizer) {
        step(g) {
            let d = Vec(g.translation(in: self))
            if movesLayer, let i = editor.doc.index(editor.selection) { editor.doc.layers[i].center = editor.doc.layers[i].center + d * (1 / editor.viewport.scale) } else if editor.tool != .crop { editor.viewport.pan = editor.viewport.pan + d }
            g.setTranslation(.zero, in: self)
        }
    }
    private func step(_ g: UIGestureRecognizer, _ f: () -> Void) {
        switch g.state {
        case .began: stopForMulti(); if movesLayer { editor.beginGesture() }; f()
        case .changed: f()
        case .ended, .cancelled, .failed: if movesLayer { editor.endGesture() } else { editor.viewport.settle() }
        default: break
        }
        setNeedsDisplay()
    }
}

import SwiftUI
import CoreImage

enum Tool: String, Identifiable, Hashable {
    case crop, adjust, filters, effects, retouch, reshape, cutout, draw, curves, colors, perspective, canvas, frame
    case blend, outline, corners, textStyle, shapeStyle
    var id: String { rawValue }
}

enum Sheet: String, Identifiable { case text, stickers, overlays, layers, export; var id: String { rawValue } }

/// State of one open project.
@MainActor @Observable
final class Editor {
    var doc: Document { didSet { if doc != oldValue { redraw() } } }
    var selection: UUID?
    var tool: Tool?
    var sheet: Sheet?
    var viewport = Viewport()
    var session: PixelSession?
    var comparing = false { didSet { redraw() } }
    var crop: Rect?
    var cropRatio: Double?
    var angle = 0.0
    var snapX = false
    var snapY = false
    var busy: String?
    var message: String?
    var editingText: UUID?
    var picking = false          // the eyedropper is waiting for a tap
    @ObservationIgnored var onPick: ((RGBA) -> Void)?

    private(set) var undoStack: [Document] = []
    private(set) var redoStack: [Document] = []

    @ObservationIgnored let project: Project
    @ObservationIgnored let store: ImageStore
    @ObservationIgnored let renderer: Renderer
    @ObservationIgnored let thumbs: Thumbnailer
    @ObservationIgnored var requestDraw: () -> Void = {}
    @ObservationIgnored private var before: Document?      // snapshot while a tool or gesture is open
    @ObservationIgnored private var stash: Layer?          // look removed while painting
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    init(project: Project, doc: Document, store: ImageStore) {
        self.project = project; self.doc = doc; self.store = store
        renderer = Renderer(store: store); thumbs = Thumbnailer(store: store)
        viewport.canvas = doc.size
    }

    func redraw() { requestDraw() }

    // MARK: History

    var canUndo: Bool { session?.canUndo ?? (tool == nil && !undoStack.isEmpty) }
    var canRedo: Bool { session?.canRedo ?? (tool == nil && !redoStack.isEmpty) }

    func undo() {
        if let session { session.undo(); redraw(); return }
        guard tool == nil, let d = undoStack.popLast() else { return }
        redoStack.append(doc); show(d)
    }
    func redo() {
        if let session { session.redo(); redraw(); return }
        guard tool == nil, let d = redoStack.popLast() else { return }
        undoStack.append(doc); show(d)
    }
    private func show(_ d: Document) {
        doc = d
        if doc.index(selection) == nil { selection = nil }
        canvasChanged(); save()
    }

    /// Runs one undoable change.
    func change(_ f: (inout Document) -> Void) {
        let old = doc
        var d = doc
        f(&d)
        doc = d
        push(old)
    }
    /// The document as it was when the open tool started.
    var toolStart: Document { before ?? doc }
    func beginGesture() { if before == nil { before = doc } }
    func endGesture() {
        guard tool == nil, let b = before else { return }
        before = nil; push(b)
    }
    private func push(_ old: Document) {
        canvasChanged()
        guard old != doc else { return }
        undoStack.append(old); redoStack = []
        if undoStack.count > 40 { undoStack.removeFirst() }
        store.trim(keeping: doc.imageIDs)
        save()
    }
    private func canvasChanged() {
        if viewport.canvas != doc.size { viewport.canvas = doc.size; viewport.zoom = 1; viewport.pan = .zero }
    }

    func save() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }
    func saveNow() {
        saveTask?.cancel()
        // An open tool is unfinished work, so save what was there before it.
        project.save(tool == nil ? doc : (before ?? doc))
    }
    func close() async {
        if tool != nil { cancelTool() }
        saveNow()
        store.collect(keeping: doc.imageIDs)
        let k = 480 / max(doc.size.x, doc.size.y), d = doc, store = store
        let cg = await Task.detached(priority: .userInitiated) { Renderer(store: store).export(d, scale: min(1, k)) }.value
        if let cg { project.saveThumbnail(cg) }
    }

    // MARK: Layers

    var baseID: UUID? { (doc.layers.first { $0.locked && $0.isImage } ?? doc.layers.first { $0.isImage } ?? doc.layers.first)?.id }
    /// What Adjust, Filters and the other look tools act on.
    var targetID: UUID? { selection ?? baseID }
    var target: Layer? { doc.index(targetID).map { doc.layers[$0] } }
    var selected: Layer? { doc.index(selection).map { doc.layers[$0] } }

    func binding<T>(_ path: WritableKeyPath<Layer, T>, _ fallback: T) -> Binding<T> {
        Binding(get: { self.target?[keyPath: path] ?? fallback },
                set: { v in if let i = self.doc.index(self.targetID) { self.doc.layers[i][keyPath: path] = v } })
    }
    func update(_ f: (inout Layer) -> Void) {
        guard let i = doc.index(targetID) else { return }
        var l = doc.layers[i]; f(&l); doc.layers[i] = l
    }

    func addImage(_ cg: CGImage, name: String = "Photo", opaque: Bool? = nil) {
        let size = Vec(Double(cg.width), Double(cg.height))
        let id = store.add(cg, opaque: opaque ?? !ImageStore.hasAlpha(cg))
        var l = Layer(name: name, content: .image(id: id, size: size), center: doc.size * 0.5)
        l.scale = min(doc.size.x / size.x, doc.size.y / size.y) * 0.62
        insert(l)
    }
    func insert(_ l: Layer) { change { $0.layers.append(l) }; selection = l.id }

    func addText(_ s: String) {
        var t = TextStyle()
        t.text = s; t.size = max(24, min(doc.size.x, doc.size.y) * 0.11)
        var l = Layer(name: "Text", content: .text(t), center: doc.size * 0.5)
        fitInside(&l)
        insert(l)
    }
    func addEmoji(_ s: String) {
        var t = TextStyle()
        t.text = s; t.size = min(doc.size.x, doc.size.y) * 0.3; t.font = "AppleColorEmoji"
        insert(Layer(name: s, content: .text(t), center: doc.size * 0.5))
    }
    func addShape(_ k: ShapeKind) {
        let s = min(doc.size.x, doc.size.y) * 0.4
        insert(Layer(name: k.title, content: .shape(ShapeStyle(shape: k, size: Vec(s, s))), center: doc.size * 0.5))
    }
    func addOverlay(_ k: OverlayKind) {
        let f = 1600 / max(doc.size.x, doc.size.y), w = Int(doc.size.x * f), h = Int(doc.size.y * f)
        busy = "Adding light"
        Task {
            let cg = await Task.detached(priority: .userInitiated) { k.render(max(8, w), max(8, h)).cgImage }.value
            busy = nil
            guard let cg else { return }
            let size = Vec(Double(cg.width), Double(cg.height))
            var l = Layer(name: k.title, content: .image(id: store.add(cg, opaque: true), size: size), center: doc.size * 0.5)
            l.scale = max(doc.size.x / size.x, doc.size.y / size.y); l.blend = .screen; l.opacity = 0.85
            insert(l)
        }
    }
    private func fitInside(_ l: inout Layer) {
        let n = renderer.size(l.content)
        l.scale = min(1, doc.size.x * 0.9 / n.x)
    }
    func setText(_ id: UUID, _ s: String) {
        change { d in
            guard let i = d.index(id), case .text(var t) = d.layers[i].content else { return }
            t.text = s; d.layers[i].content = .text(t)
        }
    }

    func deleteSelected() {
        guard let id = selection else { return }
        change { $0.layers.removeAll { $0.id == id } }
        selection = nil
    }
    func duplicateSelected() {
        guard var l = selected else { return }
        l.id = UUID(); l.locked = false
        l.center = l.center + Vec(doc.size.x, doc.size.y) * 0.05
        insert(l)
    }
    func moveSelected(_ d: Int) {
        guard let i = doc.index(selection) else { return }
        let j = min(doc.layers.count - 1, max(0, i + d))
        if i != j { change { $0.layers.swapAt(i, j) } }
    }
    func flipSelected(horizontal: Bool) {
        guard let i = doc.index(selection) else { return }
        change { if horizontal { $0.layers[i].flipX.toggle() } else { $0.layers[i].flipY.toggle() } }
    }

    // MARK: Tools

    func open(_ t: Tool) {
        guard session == nil else { return }
        if tool != nil { applyTool() }
        before = doc
        switch t {
        case .crop: selection = nil; crop = Rect(0, 0, doc.size.x, doc.size.y); cropRatio = nil; angle = 0; viewport.zoom = 1; viewport.pan = .zero
        case .canvas, .frame: selection = nil
        case .retouch: guard startPixels(.retouch, .heal) else { before = nil; return }
        case .reshape: guard startPixels(.warp, .pen) else { before = nil; return }
        case .cutout: guard startMask() else { before = nil; return }
        case .draw: guard startDrawing() else { before = nil; return }
        case .effects: break
        default: if targetID == nil { before = nil; return }
        }
        tool = t
        redraw()
    }

    private func needImage() -> Layer? {
        if let t = target, t.isImage { return t }
        message = "Select a photo first."
        return nil
    }

    /// Effects and tilt move pixels away from the finger, so they are set aside while painting.
    private func setAside(_ l: Layer, keepEffect: Bool = false) {
        stash = l
        guard let i = doc.index(l.id) else { return }
        doc.layers[i].tiltX = 0; doc.layers[i].tiltY = 0
        if !keepEffect { doc.layers[i].effect = nil }
    }
    private func restoreStash() {
        guard let s = stash, let i = doc.index(s.id) else { stash = nil; return }
        doc.layers[i].tiltX = s.tiltX; doc.layers[i].tiltY = s.tiltY; doc.layers[i].effect = s.effect ?? doc.layers[i].effect
        stash = nil
    }

    private func startPixels(_ m: PixelSession.Mode, _ k: BrushKind) -> Bool {
        guard let l = needImage(), let id = l.imageID, let b = store.buffer(id),
              let s = PixelSession(mode: m, layerID: l.id, buffer: b, kind: k) else { return false }
        setAside(l)
        session = s
        return true
    }
    private func startMask() -> Bool {
        guard let l = needImage(), let id = l.imageID, let ref = store.buffer(id) else { return false }
        let old = l.mask.flatMap { store.cg($0) }.map { PixelBuffer($0, width: ref.width, height: ref.height) }
        let m = old ?? { let p = PixelBuffer(ref.width, ref.height); p.fill(255, 255, 255, 255); return p }()
        guard let s = PixelSession(mode: .mask, layerID: l.id, buffer: m, reference: ref, kind: .keep, fresh: old == nil) else { return false }
        setAside(l)
        session = s
        return true
    }
    private func startDrawing() -> Bool {
        let k = min(1, 4096 / max(doc.size.x, doc.size.y)), size = doc.size * k
        let b = PixelBuffer(max(1, Int(size.x)), max(1, Int(size.y)))
        var l = Layer(name: "Drawing", content: .image(id: "live", size: Vec(Double(b.width), Double(b.height))), center: doc.size * 0.5)
        l.scale = doc.size.x / Double(b.width)
        guard let s = PixelSession(mode: .draw, layerID: l.id, buffer: b, kind: .pen) else { return false }
        doc.layers.append(l); selection = nil
        session = s
        return true
    }
    /// Lets the user brush an effect on or off, from inside the Effects tool.
    func startEffectBrush() {
        guard session == nil, let l = target, l.effect != nil else { return }
        let n = renderer.size(l.content), k = min(1, 1600 / max(n.x, n.y))
        let w = max(1, Int(n.x * k)), h = max(1, Int(n.y * k))
        let old = l.effectMask.flatMap { store.cg($0) }.map { PixelBuffer($0, width: w, height: h) }
        let m = old ?? { let p = PixelBuffer(w, h); p.fill(255, 255, 255, 255); return p }()
        session = PixelSession(mode: .effectMask, layerID: l.id, buffer: m, kind: .remove, fresh: false)
        session?.adding = false; session?.hardness = 0.3; session?.size = 0.5
        setAside(l, keepEffect: true)
        redraw()
    }
    func finishEffectBrush(keep: Bool) {
        guard let s = session, s.mode == .effectMask else { return }
        if keep, let cg = s.result(), let i = doc.index(s.layerID) { doc.layers[i].effectMask = store.add(cg, opaque: false) }
        session = nil; restoreStash(); redraw()
    }

    func cancelTool() {
        session = nil; stash = nil
        if let b = before { doc = b }
        endTool()
    }

    func applyTool() {
        guard tool != nil else { return }
        if session?.mode == .effectMask { finishEffectBrush(keep: true) }
        if let s = session {
            if s.mode == .draw { finishDrawing(s) } else if s.canUndo || s.feather > 0, let cg = s.result(), let i = doc.index(s.layerID) {
                if s.mode == .mask { doc.layers[i].mask = store.add(cg, opaque: false) } else if case .image(let old, let size) = doc.layers[i].content {
                    let opaque = store.cg(old).map { !ImageStore.hasAlpha($0) } ?? false
                    doc.layers[i].content = .image(id: store.add(cg, opaque: opaque), size: size)
                }
            }
            session = nil
            restoreStash()
        }
        if tool == .crop, let r = crop {
            var d = doc
            d.straighten(angle); d.crop(to: r)
            doc = d
        }
        let old = before
        endTool()
        if let old { push(old) }
    }

    private func finishDrawing(_ s: PixelSession) {
        guard let i = doc.index(s.layerID) else { return }
        guard let b = Selection.bounds(s.pixels), let cg = s.pixels.cgImage?.cropping(to: CGRect(x: b.x0, y: b.y0, width: b.width, height: b.height)) else {
            doc.layers.remove(at: i); return
        }
        var l = doc.layers[i]
        let full = Vec(Double(s.pixels.width), Double(s.pixels.height)), mid = Vec(Double(b.x0 + b.x1) / 2, Double(b.y0 + b.y1) / 2)
        l.center = Geometry.layerToCanvas(l, size: full, mid)
        l.content = .image(id: store.add(cg, opaque: false), size: Vec(Double(b.width), Double(b.height)))
        doc.layers[i] = l
    }

    private func endTool() {
        tool = nil; before = nil; crop = nil; angle = 0; picking = false; onPick = nil
        canvasChanged(); redraw()
    }

    /// Copies what the cutout keeps into its own layer, leaving the photo whole.
    func cutToLayer(saveSticker: Bool) {
        guard let s = session, s.mode == .mask, var l = doc.index(s.layerID).map({ doc.layers[$0] }), let m = s.result() else { return }
        l.mask = store.add(m, opaque: false)
        l.outline = 0; l.shadow = 0
        guard let cg = renderer.extract(l) else { message = "Nothing is selected yet."; return }
        cancelTool()
        if saveSticker {
            StickerBox.shared.add(cg); message = "Saved to My stickers."
        } else {
            addImage(cg, name: "Cutout", opaque: false)
        }
        Haptic.done()
    }

    func autoEnhance() {
        guard let l = target, let id = l.imageID, let cg = store.cg(id) else { message = "Select a photo first."; return }
        let k = 400 / Double(max(cg.width, cg.height))
        let small = PixelBuffer(cg, width: max(1, Int(Double(cg.width) * k)), height: max(1, Int(Double(cg.height) * k)))
        let auto = autoAdjust(small)
        update { l in for (k, v) in auto.v { l.adjust[k] = v } }
        Haptic.tick()
    }

    /// The colour under a canvas point, for the eyedropper.
    func pick(at p: Vec) {
        picking = false
        let img = renderer.compose(doc, scale: 1)
        let r = CGRect(x: p.x.rounded(.down), y: (doc.size.y - p.y).rounded(.down), width: 1, height: 1)
        guard let cg = Renderer.context.createCGImage(img, from: r, format: .RGBA8, colorSpace: sRGB) else { return }
        let q = PixelBuffer(cg).data
        if q[3] > 0 { onPick?(RGBA(Double(q[0]) / 255, Double(q[1]) / 255, Double(q[2]) / 255)); Haptic.tick() }
        onPick = nil
    }

    // MARK: Drawing the screen

    /// The document as it should look right now, including an unfinished straighten.
    private var shown: Document {
        guard tool == .crop, angle != 0 else { return doc }
        var d = doc; d.straighten(angle); return d
    }

    func screenImage(_ size: CGSize, contentScale cs: Double) -> CIImage {
        let screen = CGRect(origin: .zero, size: size), k = viewport.scale * cs, o = viewport.origin
        let h = doc.size.y * k
        let t = CGAffineTransform(translationX: o.x * cs, y: Double(size.height) - o.y * cs - h)
        let paper = CGRect(x: 0, y: 0, width: doc.size.x * k, height: h).applying(t)
        var back = CIImage(color: CIColor(cgColor: Theme.canvas.cg)).cropped(to: screen)
        if doc.background == .clear || comparing {
            let c = ciFilter("CICheckerboardGenerator", nil, ["inputWidth": 8 * cs, "inputColor0": CIColor(red: 0.2, green: 0.2, blue: 0.2), "inputColor1": CIColor(red: 0.26, green: 0.26, blue: 0.26)]) ?? CIImage.empty()
            back = c.cropped(to: paper.intersection(screen)).over(back)
        }
        let img = renderer.compose(shown, scale: k, live: comparing ? nil : session?.preview, original: comparing)
        return img.transformed(by: t).over(back).cropped(to: screen)
    }
}

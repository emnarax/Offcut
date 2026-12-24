import SwiftUI
import PhotosUI

struct EditorView: View {
    @Bindable var editor: Editor
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var photo: PhotosPickerItem?
    @State private var picking = false
    @State private var closing = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack {
                CanvasView(editor: editor)
                CanvasOverlay(editor: editor)
            }
            .clipped()
            .overlay(alignment: .top) { banner }
            bottom
        }
        .background(Theme.panel.color.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .tint(Theme.accent.color)
        .photosPicker(isPresented: $picking, selection: $photo, matching: .images)
        .onChange(of: photo) { _, p in
            guard let p else { return }
            photo = nil
            editor.busy = "Loading photo"
            Task {
                let data = try? await p.loadTransferable(type: Data.self)
                let cg: CGImage?
                if let data { cg = await Task.detached { ImageStore.decode(data) }.value } else { cg = nil }
                editor.busy = nil
                if let cg { editor.addImage(cg) } else { editor.message = "That photo could not be read." }
            }
        }
        .onChange(of: phase) { _, p in if p != .active { editor.saveNow() } }
        .sheet(item: $editor.sheet) { s in
            switch s {
            case .text: TextEntry(editor: editor)
            case .stickers: StickerSheet(editor: editor)
            case .overlays: OverlaySheet(editor: editor)
            case .layers: LayersSheet(editor: editor)
            case .export: ExportSheet(editor: editor)
            }
        }
        .overlay {
            if let b = editor.busy {
                HStack(spacing: 12) { ProgressView(); Text(b).font(.subheadline) }.padding(20).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .alert(editor.message ?? "", isPresented: Binding(get: { editor.message != nil }, set: { if !$0 { editor.message = nil } })) { Button("OK") {} }
        .statusBarHidden()
        .interactiveDismissDisabled()
    }

    // MARK: Top bar

    private func icon(_ s: String, _ label: String, enabled: Bool = true, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Image(systemName: s).font(.system(size: 18, weight: .medium)).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(Color.white.opacity(enabled ? 1 : 0.3)).disabled(!enabled).accessibilityLabel(label)
    }

    private var topBar: some View {
        HStack(spacing: 2) {
            if editor.tool == nil {
                icon("chevron.left", "Close and save", enabled: !closing) { closing = true; Task { await editor.close(); dismiss() } }
            }
            icon("arrow.uturn.backward", "Undo", enabled: editor.canUndo) { editor.undo() }
            icon("arrow.uturn.forward", "Redo", enabled: editor.canRedo) { editor.redo() }
            Spacer()
            Image(systemName: "rectangle.lefthalf.inset.filled").font(.system(size: 18, weight: .medium)).frame(width: 44, height: 44)
                .foregroundStyle(editor.comparing ? Theme.accent.color : Color.white).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !editor.comparing { editor.comparing = true } }.onEnded { _ in editor.comparing = false })
                .accessibilityLabel("Hold to see the original")
            if editor.tool == nil {
                icon("square.3.layers.3d", "Layers") { editor.sheet = .layers }
                Button { editor.sheet = .export } label: {
                    Text("Save").font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 34)
                        .background(Theme.accent.color, in: Capsule()).foregroundStyle(Color.black).frame(minHeight: 44)
                }.buttonStyle(.plain).padding(.leading, 6)
            }
        }
        .padding(.horizontal, 10).frame(height: 50)
    }

    @ViewBuilder private var banner: some View {
        if let t = hint {
            Text(t).font(.footnote.weight(.medium)).padding(.horizontal, 14).padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule()).padding(.top, 10).allowsHitTesting(false).transition(.opacity)
        }
    }
    private var hint: String? {
        if editor.picking { return "Tap the photo to pick a color" }
        guard let s = editor.session else { return nil }
        if s.mode == .retouch && s.kind == .clone && (s.cloneSource == nil || s.choosingSource) { return "Tap the spot to copy from" }
        if s.canUndo { return nil }
        switch s.mode {
        case .mask:
            switch s.cut {
            case .lasso: return s.adding ? "Draw around what you want to keep" : "Draw around what you want to remove"
            case .brush: return s.adding ? "Paint over what you want to keep" : "Paint over what you want to remove"
            case .wand: return "Tap an area of similar color"
            case .shape: return "Choose a shape to cut to"
            }
        case .retouch: return s.kind == .heal ? "Paint over a blemish or small object" : nil
        case .effectMask: return "Paint to hide the effect"
        default: return nil
        }
    }

    // MARK: Bottom

    private var bottom: some View {
        VStack(spacing: 0) {
            if let t = editor.tool {
                ToolPanel(editor: editor, tool: t)
                HStack {
                    icon("xmark", "Cancel") { withAnimation(.snappy(duration: 0.2)) { editor.cancelTool() } }
                    Spacer()
                    Text(ToolPanel.title(t)).font(.subheadline.weight(.semibold))
                    Spacer()
                    icon("checkmark", "Apply") { withAnimation(.snappy(duration: 0.2)) { editor.applyTool() } }
                }.padding(.horizontal, 14).frame(height: 48)
            } else if let l = editor.selected { layerBar(l) } else { mainBar }
        }
        .background(Theme.panel.color)
    }

    private func bar<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 4) { c() }.padding(.horizontal, 10) }.frame(height: 76).transition(.opacity)
    }
    private func tool(_ t: Tool, _ title: String, _ s: String) -> some View {
        ToolButton(title: title, symbol: s) { withAnimation(.snappy(duration: 0.2)) { editor.open(t) } }
    }

    private var mainBar: some View {
        bar {
            tool(.crop, "Crop", "crop.rotate")
            tool(.adjust, "Adjust", "slider.horizontal.3")
            tool(.filters, "Filters", "camera.filters")
            tool(.effects, "Effects", "wand.and.stars")
            tool(.retouch, "Retouch", "bandage")
            tool(.reshape, "Reshape", "hand.draw")
            tool(.cutout, "Cutout", "scissors")
            ToolButton(title: "Text", symbol: "textformat") { editor.editingText = nil; editor.sheet = .text }
            ToolButton(title: "Stickers", symbol: "face.smiling") { editor.sheet = .stickers }
            ToolButton(title: "Add photo", symbol: "photo.badge.plus") { picking = true }
            tool(.draw, "Draw", "pencil.tip.crop.circle")
            ToolButton(title: "Light", symbol: "sun.haze") { editor.sheet = .overlays }
            tool(.curves, "Curves", "point.topleft.down.to.point.bottomright.curvepath")
            tool(.colors, "Colors", "paintpalette")
            tool(.perspective, "Tilt", "perspective")
            tool(.canvas, "Canvas", "aspectratio")
            tool(.frame, "Frame", "rectangle.inset.filled")
        }
    }

    private func layerBar(_ l: Layer) -> some View {
        bar {
            ToolButton(title: "Done", symbol: "checkmark.circle") { withAnimation(.snappy(duration: 0.2)) { editor.selection = nil } }
            if case .text = l.content {
                if l.name == "Text" { ToolButton(title: "Edit", symbol: "keyboard") { editor.editingText = l.id; editor.sheet = .text } }
                if l.name == "Text" { tool(.textStyle, "Style", "textformat") }
            }
            if case .shape = l.content { tool(.shapeStyle, "Style", "paintbrush") }
            tool(.blend, "Blend", "circle.righthalf.filled")
            ToolButton(title: "Copy", symbol: "plus.square.on.square") { editor.duplicateSelected() }
            ToolButton(title: "Delete", symbol: "trash", role: .destructive) { editor.deleteSelected() }
            if l.isImage {
                tool(.cutout, "Cutout", "scissors")
                tool(.retouch, "Retouch", "bandage")
                tool(.reshape, "Reshape", "hand.draw")
            }
            tool(.outline, "Outline", "square.dashed")
            if l.isImage { tool(.corners, "Corners", "app") }
            tool(.adjust, "Adjust", "slider.horizontal.3")
            tool(.filters, "Filters", "camera.filters")
            tool(.effects, "Effects", "wand.and.stars")
            tool(.colors, "Colors", "paintpalette")
            tool(.perspective, "Tilt", "perspective")
            ToolButton(title: "Flip", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right") { editor.flipSelected(horizontal: true) }
            ToolButton(title: "Forward", symbol: "square.2.layers.3d.top.filled") { editor.moveSelected(1) }
            ToolButton(title: "Backward", symbol: "square.2.layers.3d.bottom.filled") { editor.moveSelected(-1) }
        }
    }
}

// MARK: - Everything drawn above the canvas

struct CanvasOverlay: View {
    let editor: Editor
    @State private var turnFrom: (scale: Double, rotation: Double, vector: Vec)?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            if editor.snapX { Rectangle().fill(Theme.accent.color).frame(width: 1).frame(maxWidth: .infinity, maxHeight: .infinity).offset(x: mid.x - editor.viewport.view.x / 2).allowsHitTesting(false) }
            if editor.snapY { Rectangle().fill(Theme.accent.color).frame(height: 1).frame(maxWidth: .infinity, maxHeight: .infinity).offset(y: mid.y - editor.viewport.view.y / 2).allowsHitTesting(false) }
            if let s = editor.session { brush(s) }
            if editor.tool == .crop, let r = editor.crop { CropOverlay(editor: editor, rect: r) }
            if editor.tool == .effects, editor.session == nil, let l = editor.target, let e = l.effect, EffectInfo.find(e.id)?.center == true { centre(l, e) }
            if editor.tool == nil, let l = editor.selected { box(l) }
        }
        .coordinateSpace(name: "canvas")
    }

    private var mid: Vec { editor.viewport.toView(editor.doc.size * 0.5) }

    private func box(_ l: Layer) -> some View {
        let n = editor.renderer.size(l.content)
        let pts = [Vec(0, 0), Vec(n.x, 0), Vec(n.x, n.y), Vec(0, n.y)].map { editor.viewport.toView(Geometry.layerToCanvas(l, size: n, $0)) }
        let c = editor.viewport.toView(l.center)
        // Corners by position on screen, so handles stay put when a layer is flipped.
        let reach = (pts[2] - pts[0]).length / 2
        func corner(_ i: Int) -> Vec {
            let f = [Vec(-1, -1), Vec(1, -1), Vec(1, 1), Vec(-1, 1)][i]
            let half = n * (l.scale * editor.viewport.scale / 2)
            return c + Vec(f.x * half.x, f.y * half.y).rotated(l.rotation)
        }
        return ZStack(alignment: .topLeading) {
            Path { p in p.addLines((0..<4).map { corner($0).point }); p.closeSubpath() }
                .stroke(Color.white, lineWidth: 1.5).shadow(color: .black.opacity(0.5), radius: 1).allowsHitTesting(false)
            if !l.locked {
                handle("xmark", "Delete layer", corner(0)).onTapGesture { editor.deleteSelected() }
                handle("arrow.up.left.and.arrow.down.right", "Resize and rotate", corner(2))
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas")).onChanged { g in
                        guard let i = editor.doc.index(l.id) else { return }
                        if turnFrom == nil { turnFrom = (l.scale, l.rotation, Vec(g.startLocation) - c); editor.beginGesture() }
                        guard let f = turnFrom, f.vector.length > 1, reach > 0 else { return }
                        let v = Vec(g.location) - c
                        editor.doc.layers[i].scale = min(60, max(0.01, f.scale * v.length / f.vector.length))
                        var a = f.rotation + atan2(v.y, v.x) - atan2(f.vector.y, f.vector.x)
                        let q = (a / (.pi / 4)).rounded() * (.pi / 4)      // settle on eighths of a turn
                        if abs(a - q) < 0.045 { a = q }
                        editor.doc.layers[i].rotation = a
                    }.onEnded { _ in turnFrom = nil; editor.endGesture() })
            }
        }
    }

    private func handle(_ s: String, _ label: String, _ p: Vec) -> some View {
        Image(systemName: s).font(.system(size: 11, weight: .bold)).foregroundStyle(Color.black).frame(width: 26, height: 26)
            .background(Color.white, in: Circle()).shadow(radius: 2).frame(width: 44, height: 44).contentShape(Circle())
            .position(p.point).accessibilityLabel(label).accessibilityAddTraits(.isButton)
    }

    private func centre(_ l: Layer, _ e: EffectSetting) -> some View {
        let n = editor.renderer.size(l.content), p = editor.viewport.toView(Geometry.layerToCanvas(l, size: n, Vec(e.center.x * n.x, e.center.y * n.y)))
        return Circle().strokeBorder(Color.white, lineWidth: 2).background(Circle().fill(Theme.accent.color.opacity(0.6)))
            .frame(width: 30, height: 30).shadow(radius: 3).frame(width: 54, height: 54).contentShape(Circle()).position(p.point)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas")).onChanged { g in
                let q = Geometry.canvasToLayer(l, size: n, editor.viewport.toCanvas(Vec(g.location)))
                editor.update { $0.effect?.center = Vec(min(1, max(0, q.x / n.x)), min(1, max(0, q.y / n.y))) }
            })
            .accessibilityLabel("Effect center")
    }

    @ViewBuilder private func brush(_ s: PixelSession) -> some View {
        Group {
            if s.lasso.count > 1 {
                Path { p in p.addLines(s.lasso.map { editor.viewport.toView($0).point }) }
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [6, 4])).shadow(color: .black, radius: 1)
            } else if let f = s.fingertip, s.mode != .mask || s.cut == .brush {
                Circle().strokeBorder(Color.white, lineWidth: 1.5).frame(width: s.radius * 2, height: s.radius * 2)
                    .shadow(color: .black.opacity(0.7), radius: 1).position(editor.viewport.toView(f).point)
            }
            if s.kind == .clone, s.mode == .retouch, let src = s.cloneSource, let l = editor.doc.index(s.layerID).map({ editor.doc.layers[$0] }) {
                let n = editor.renderer.size(l.content)
                Image(systemName: "scope").font(.system(size: 26, weight: .light)).foregroundStyle(Color.white).shadow(color: .black, radius: 2)
                    .position(editor.viewport.toView(Geometry.layerToCanvas(l, size: n, src * (n.x / Double(s.pixels.width)))).point)
            }
        }.allowsHitTesting(false)
    }
}

struct CropOverlay: View {
    let editor: Editor
    let rect: Rect
    @State private var from: Rect?

    var body: some View {
        let v = editor.viewport, a = v.toView(Vec(rect.x, rect.y)), s = rect.w * v.scale, h = rect.h * v.scale
        let r = CGRect(x: a.x, y: a.y, width: s, height: h)
        ZStack(alignment: .topLeading) {
            Path { p in p.addRect(CGRect(x: 0, y: 0, width: v.view.x, height: v.view.y)); p.addRect(r) }
                .fill(Color.black.opacity(0.6), style: FillStyle(eoFill: true)).allowsHitTesting(false)
            Path { p in
                for i in 1...2 {
                    let x = r.minX + r.width * CGFloat(i) / 3, y = r.minY + r.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: r.minY)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                    p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y))
                }
            }.stroke(Color.white.opacity(0.35), lineWidth: 0.7).allowsHitTesting(false)
            Path { $0.addRect(r) }.stroke(Color.white, lineWidth: 1.2).allowsHitTesting(false)
            Color.clear.contentShape(Rectangle()).frame(width: max(1, r.width - 40), height: max(1, r.height - 40)).position(x: r.midX, y: r.midY).gesture(drag(.move))
            ForEach([Geometry.Handle.l, .r, .t, .b, .tl, .tr, .bl, .br], id: \.self) { k in knob(k, r) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Crop frame")
    }

    private func knob(_ k: Geometry.Handle, _ r: CGRect) -> some View {
        let x: CGFloat = [.tl, .bl, .l].contains(k) ? r.minX : ([.tr, .br, .r].contains(k) ? r.maxX : r.midX)
        let y: CGFloat = [.tl, .tr, .t].contains(k) ? r.minY : ([.bl, .br, .b].contains(k) ? r.maxY : r.midY)
        let size: CGSize = [.l, .r].contains(k) ? CGSize(width: 5, height: 26) : ([.t, .b].contains(k) ? CGSize(width: 26, height: 5) : CGSize(width: 16, height: 16))
        return RoundedRectangle(cornerRadius: 2.5).fill(Color.white).frame(width: size.width, height: size.height).shadow(radius: 1.5)
            .frame(width: 44, height: 44).contentShape(Rectangle()).position(x: x, y: y).gesture(drag(k))
    }

    private func drag(_ k: Geometry.Handle) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named("canvas")).onChanged { g in
            let f = from ?? rect
            if from == nil { from = f }
            let d = Vec(g.translation) * (1 / editor.viewport.scale)
            editor.crop = Geometry.dragCrop(f, k, by: d, in: editor.doc.size, ratio: editor.cropRatio, minSide: max(16, min(editor.doc.size.x, editor.doc.size.y) * 0.05))
        }.onEnded { _ in from = nil }
    }
}

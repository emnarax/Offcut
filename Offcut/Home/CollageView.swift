import SwiftUI
import UIKit

struct CollageDraft: Identifiable { let id = UUID(); let images: [CGImage] }

/// Grid collage. Drag inside a cell to reposition, pinch to zoom, tap two cells to swap them.
struct CollageView: View {
    let draft: CollageDraft
    let done: (CGImage?) -> Void
    struct Cell { var image: Int; var zoom = 1.0; var pan = Vec.zero }   // pan is in cell fractions

    @State private var layout: CollageLayout
    @State private var cells: [Cell]
    @State private var ratio = 1.0
    @State private var gap = 0.25
    @State private var corner = 0.0
    @State private var color = RGBA.white
    @State private var chosen: Int?
    @State private var tab = "Layout"
    @State private var panFrom: Vec?
    @State private var zoomFrom: Double?
    @State private var working = false

    private let ratios: [(String, Double)] = [("1:1", 1), ("4:5", 0.8), ("3:4", 0.75), ("9:16", 0.5625), ("4:3", 4 / 3.0), ("16:9", 16 / 9.0)]

    init(draft: CollageDraft, done: @escaping (CGImage?) -> Void) {
        self.draft = draft; self.done = done
        _layout = State(initialValue: CollageLayout.fitting(draft.images.count).first ?? CollageLayout.all[0])
        _cells = State(initialValue: draft.images.indices.map { Cell(image: $0) })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel") { done(nil) }
                Spacer()
                Text("Collage").font(.headline)
                Spacer()
                Button("Next") { finish() }.fontWeight(.semibold).disabled(working)
            }.padding(.horizontal, 18).frame(height: 52)

            GeometryReader { g in
                let s = fit(g.size)
                canvas(s).frame(width: s.width, height: s.height).position(x: g.size.width / 2, y: g.size.height / 2)
            }.padding(18)

            Text(chosen == nil ? "Drag or pinch inside a photo. Tap two photos to swap them." : "Now tap the photo to swap with.")
                .font(.footnote).foregroundStyle(Theme.quiet.color).padding(.bottom, 8)

            VStack(spacing: 4) {
                Chips(items: ["Layout", "Shape", "Spacing", "Color"], title: { $0 }, selection: $tab)
                Group {
                    switch tab {
                    case "Shape":
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(ratios, id: \.0) { r in
                                    Button { withAnimation(.snappy) { ratio = r.1 } } label: {
                                        VStack(spacing: 6) {
                                            RoundedRectangle(cornerRadius: 3).strokeBorder(ratio == r.1 ? Theme.accent.color : Color.white, lineWidth: 2)
                                                .frame(width: 34 * min(1, r.1), height: 34 / max(1, r.1)).frame(width: 40, height: 38)
                                            Text(r.0).font(.caption2)
                                        }.frame(width: 58, height: 72)
                                    }.buttonStyle(.plain)
                                }
                            }.padding(.horizontal, 16)
                        }
                    case "Spacing":
                        VStack(spacing: 0) { ValueSlider(title: "Gap", value: $gap, reset: 0.25); ValueSlider(title: "Corners", value: $corner) }.padding(.horizontal, 18)
                    case "Color": ColorRow(title: "", color: $color).padding(.leading, 18)
                    default:
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(CollageLayout.fitting(cells.count)) { l in
                                    Button { withAnimation(.snappy) { layout = l } } label: {
                                        ZStack(alignment: .topLeading) {
                                            ForEach(l.frames(Vec(54, 54), gap: 3), id: \.self) { r in
                                                RoundedRectangle(cornerRadius: 2).fill(l == layout ? Theme.accent.color : Color.white.opacity(0.75))
                                                    .frame(width: r.w, height: r.h).offset(x: r.x, y: r.y)
                                            }
                                        }.frame(width: 54, height: 54, alignment: .topLeading).padding(6)
                                    }.buttonStyle(.plain).accessibilityLabel("Layout \(l.id)")
                                }
                            }.padding(.horizontal, 16)
                        }
                    }
                }.frame(height: 92)
            }
            .padding(.vertical, 8).background(Theme.panel.color.ignoresSafeArea(edges: .bottom))
        }
        .background(Theme.canvas.color.ignoresSafeArea())
        .overlay { if working { ProgressView().controlSize(.large) } }
        .preferredColorScheme(.dark)
    }

    private func fit(_ s: CGSize) -> CGSize {
        let w = min(s.width, s.height * ratio)
        return CGSize(width: max(1, w), height: max(1, w / ratio))
    }

    @ViewBuilder private func canvas(_ s: CGSize) -> some View {
        let frames = layout.frames(Vec(s), gap: gap * 0.08 * min(s.width, s.height))
        ZStack(alignment: .topLeading) {
            Rectangle().fill(color.color)
            ForEach(Array(frames.enumerated()), id: \.offset) { i, r in
                if i < cells.count { cell(i, r) }
            }
        }
    }

    private func cell(_ i: Int, _ r: Rect) -> some View {
        let c = cells[i], img = draft.images[c.image], d = Self.drawRect(img, c, r)
        let shape = RoundedRectangle(cornerRadius: corner * min(r.w, r.h) / 2, style: .continuous)
        return Image(decorative: img, scale: 1).resizable()
            .frame(width: d.w, height: d.h).offset(x: d.x - r.x, y: d.y - r.y)
            .frame(width: r.w, height: r.h, alignment: .topLeading)
            .clipShape(shape)
            .overlay { if chosen == i { shape.strokeBorder(Theme.accent.color, lineWidth: 3) } }
            .contentShape(Rectangle())
            .onTapGesture {
                if let a = chosen { if a != i { withAnimation(.snappy) { cells.swapAt(a, i) } }; chosen = nil } else { chosen = i }
                Haptic.tick()
            }
            .gesture(DragGesture(minimumDistance: 4).onChanged { g in
                let from = panFrom ?? cells[i].pan
                if panFrom == nil { panFrom = from }
                cells[i].pan = Self.limit(img, Cell(image: c.image, zoom: cells[i].zoom, pan: from + Vec(g.translation.width / r.w, g.translation.height / r.h)), r)
            }.onEnded { _ in panFrom = nil })
            .simultaneousGesture(MagnifyGesture().onChanged { g in
                let from = zoomFrom ?? cells[i].zoom
                if zoomFrom == nil { zoomFrom = from }
                cells[i].zoom = min(6, max(1, from * g.magnification))
                cells[i].pan = Self.limit(img, cells[i], r)
            }.onEnded { _ in zoomFrom = nil })
            .offset(x: r.x, y: r.y)
            .accessibilityLabel("Photo \(c.image + 1)")
    }

    nonisolated private static func fill(_ img: CGImage, _ zoom: Double, _ r: Rect) -> Vec {
        let w = Double(img.width), h = Double(img.height), k = max(r.w / w, r.h / h) * zoom
        return Vec(w * k, h * k)
    }
    /// Keeps the photo covering its cell.
    nonisolated private static func limit(_ img: CGImage, _ c: Cell, _ r: Rect) -> Vec {
        let f = fill(img, c.zoom, r), x = (f.x / r.w - 1) / 2, y = (f.y / r.h - 1) / 2
        return Vec(min(x, max(-x, c.pan.x)), min(y, max(-y, c.pan.y)))
    }
    nonisolated private static func drawRect(_ img: CGImage, _ c: Cell, _ r: Rect) -> Rect {
        let f = fill(img, c.zoom, r), p = limit(img, c, r)
        return Rect(r.x + (r.w - f.x) / 2 + p.x * r.w, r.y + (r.h - f.y) / 2 + p.y * r.h, f.x, f.y)
    }

    private func finish() {
        working = true
        let size = ratio >= 1 ? Vec(3000, (3000 / ratio).rounded()) : Vec((3000 * ratio).rounded(), 3000)
        let frames = layout.frames(size, gap: gap * 0.08 * min(size.x, size.y)), cells = cells, images = draft.images, corner = corner, color = color
        Task {
            let out = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                let f = UIGraphicsImageRendererFormat()
                f.scale = 1; f.opaque = true; f.preferredRange = .standard
                return UIGraphicsImageRenderer(size: size.cgSize, format: f).image { ctx in
                    let c = ctx.cgContext
                    c.setFillColor(color.cg); c.fill(CGRect(origin: .zero, size: size.cgSize))
                    c.interpolationQuality = .high
                    for (r, cell) in zip(frames, cells) {
                        c.saveGState()
                        let k = corner * min(r.w, r.h) / 2
                        c.addPath(CGPath(roundedRect: r.cg, cornerWidth: k, cornerHeight: k, transform: nil)); c.clip()
                        UIImage(cgImage: images[cell.image]).draw(in: Self.drawRect(images[cell.image], cell, r).cg)
                        c.restoreGState()
                    }
                }.cgImage
            }.value
            working = false
            done(out)
        }
    }
}

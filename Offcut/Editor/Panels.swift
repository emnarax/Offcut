import SwiftUI

/// The controls for whichever tool is open.
struct ToolPanel: View {
    @Bindable var editor: Editor
    let tool: Tool
    @State private var adjustKey = AdjustKey.exposure
    @State private var group = "Film"
    @State private var fxGroup = "Blur"
    @State private var channel = 0
    @State private var band = 0
    @State private var canvasTab = "Size"
    @State private var textTab = "Font"
    @State private var colorTab = "Bands"

    static func title(_ t: Tool) -> String {
        switch t {
        case .colors: "Colors"
        case .perspective: "Tilt"
        case .textStyle, .shapeStyle: "Style"
        case .outline: "Outline and shadow"
        case .corners: "Rounded corners"
        default: t.rawValue.prefix(1).uppercased() + t.rawValue.dropFirst()
        }
    }

    var body: some View {
        Group {
            switch tool {
            case .crop: crop
            case .adjust: adjust
            case .filters: filters
            case .effects: effects
            case .retouch, .draw, .reshape, .cutout: if let s = editor.session { BrushPanel(editor: editor, session: s) }
            case .curves: CurveEditor(curves: editor.binding(\.curves, Curves()), channel: $channel)
            case .colors: hsl
            case .perspective:
                VStack(spacing: 0) {
                    ValueSlider(title: "Sideways", value: editor.binding(\.tiltX, 0), range: -1...1)
                    ValueSlider(title: "Up and down", value: editor.binding(\.tiltY, 0), range: -1...1)
                }.padding(.horizontal, 18)
            case .canvas: canvas
            case .frame: frame
            case .blend: blend
            case .outline:
                ScrollView {
                    VStack(spacing: 0) {
                        ValueSlider(title: "Outline", value: editor.binding(\.outline, 0))
                        ColorRow(title: "Color", color: editor.binding(\.outlineColor, .white), editor: editor)
                        ValueSlider(title: "Shadow", value: editor.binding(\.shadow, 0))
                        ColorRow(title: "Color", color: editor.binding(\.shadowColor, .black), editor: editor)
                    }.padding(.horizontal, 18)
                }.frame(height: 172)
            case .corners: ValueSlider(title: "Roundness", value: editor.binding(\.radius, 0)).padding(.horizontal, 18)
            case .textStyle: textStyle
            case .shapeStyle: shapeStyle
            }
        }
        .padding(.top, 10)
        .onAppear {
            // Open on the group that is already in use.
            if let f = FilterPreset.find(editor.target?.filter) { group = f.group }
            if let e = EffectInfo.find(editor.target?.effect?.id) { fxGroup = e.group }
        }
    }

    // MARK: Crop

    private var crop: some View {
        VStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ToolButton(title: "Rotate", symbol: "rotate.right") { turn { $0.rotate90() } }
                    ToolButton(title: "Flip", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right") { turn { $0.flip(horizontal: true) } }
                    ToolButton(title: "Flip up", symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down") { turn { $0.flip(horizontal: false) } }
                    Divider().frame(height: 34)
                    ratio("Free", nil); ratio("Original", editor.doc.size.x / editor.doc.size.y)
                    ratio("1:1", 1); ratio("4:5", 0.8); ratio("9:16", 9 / 16.0); ratio("3:4", 0.75); ratio("2:3", 2 / 3.0)
                    ratio("4:3", 4 / 3.0); ratio("3:2", 1.5); ratio("16:9", 16 / 9.0); ratio("2:1", 2)
                }.padding(.horizontal, 12)
            }
            HStack(spacing: 12) {
                Text("Straighten").font(.footnote).foregroundStyle(Theme.quiet.color).frame(width: 82, alignment: .leading)
                Slider(value: Binding(get: { editor.angle * 180 / .pi }, set: { editor.angle = (abs($0) < 0.4 ? 0 : $0) * .pi / 180; editor.redraw() }), in: -45...45).accessibilityLabel("Straighten")
                Text(String(format: "%.1f°", editor.angle * 180 / .pi)).font(.footnote.monospacedDigit()).frame(width: 46, alignment: .trailing)
            }.padding(.horizontal, 18).frame(minHeight: 44)
        }
    }
    private func ratio(_ t: String, _ r: Double?) -> some View {
        ToolButton(title: t, symbol: r == nil ? "crop" : (r! > 1.01 ? "rectangle" : (r! < 0.99 ? "rectangle.portrait" : "square")), active: editor.cropRatio == r) {
            editor.cropRatio = r
            withAnimation(.snappy(duration: 0.2)) { editor.crop = r.map { Geometry.centeredCrop(editor.doc.size, ratio: $0) } ?? Rect(0, 0, editor.doc.size.x, editor.doc.size.y) }
        }
    }
    private func turn(_ f: (inout Document) -> Void) {
        var d = editor.doc; f(&d); editor.doc = d
        editor.viewport.canvas = d.size
        editor.crop = editor.cropRatio.map { Geometry.centeredCrop(d.size, ratio: $0) } ?? Rect(0, 0, d.size.x, d.size.y)
        Haptic.tick()
    }

    // MARK: Adjust

    private var adjust: some View {
        VStack(spacing: 2) {
            ValueSlider(title: adjustKey.title, value: Binding(get: { editor.target?.adjust[adjustKey] ?? 0 }, set: { v in editor.update { $0.adjust[adjustKey] = abs(v) < 0.015 ? 0 : v } }),
                        range: adjustKey.oneSided ? 0...1 : -1...1).padding(.horizontal, 18)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ToolButton(title: "Auto", symbol: "wand.and.rays") { editor.autoEnhance() }
                    ForEach(AdjustKey.allCases, id: \.self) { k in
                        ToolButton(title: k.title, symbol: k.symbol, active: k == adjustKey) { adjustKey = k }
                            .overlay(alignment: .top) { if (editor.target?.adjust[k] ?? 0) != 0 { Circle().fill(Theme.accent.color).frame(width: 5, height: 5) } }
                    }
                    ToolButton(title: "Reset", symbol: "arrow.counterclockwise") { editor.update { $0.adjust = Adjustments() } }
                }.padding(.horizontal, 10)
            }
        }
    }

    // MARK: Filters

    private var filters: some View {
        VStack(spacing: 4) {
            if editor.target?.filter != nil { ValueSlider(title: "Strength", value: editor.binding(\.filterAmount, 1), reset: 1).padding(.horizontal, 18) }
            Chips(items: FilterPreset.groups, title: { $0 }, selection: $group)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    Thumb(editor: editor, title: "None", filter: nil, effect: nil, active: editor.target?.filter == nil) { editor.update { $0.filter = nil; $0.filterAmount = 1 } }
                    ForEach(FilterPreset.all.filter { $0.group == group }) { f in
                        Thumb(editor: editor, title: f.name, filter: f.id, effect: nil, active: editor.target?.filter == f.id) {
                            editor.update { if $0.filter == nil { $0.filterAmount = 1 }; $0.filter = f.id }; Haptic.tick()
                        }
                    }
                }.padding(.horizontal, 16)
            }.frame(height: 96)
        }
    }

    // MARK: Effects

    @ViewBuilder private var effects: some View {
        if let s = editor.session {
            VStack(spacing: 4) {
                Picker("Brush", selection: Bindable(s).adding) { Text("Hide effect").tag(false); Text("Show effect").tag(true) }.pickerStyle(.segmented)
                ValueSlider(title: "Size", value: Bindable(s).size, reset: 0.5)
                ValueSlider(title: "Hardness", value: Bindable(s).hardness, reset: 0.3)
                Button("Finish brushing") { editor.finishEffectBrush(keep: true) }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }.padding(.horizontal, 18)
        } else {
            VStack(spacing: 2) {
                if let e = editor.target?.effect, let info = EffectInfo.find(e.id) {
                    ScrollView {
                        VStack(spacing: 0) {
                            ValueSlider(title: "Amount", value: fx(\.amount, 0.5), reset: 0.5)
                            if let d = info.detail { ValueSlider(title: d, value: fx(\.detail, 0.5), reset: 0.5) }
                            if info.angle { ValueSlider(title: "Direction", value: fx(\.angle, 0), range: -Double.pi...Double.pi) }
                            if info.colors > 0 { ColorRow(title: info.colors > 1 ? "Dark color" : "Keep", color: fx(\.color, .black), editor: editor) }
                            if info.colors > 1 { ColorRow(title: "Light color", color: fx(\.color2, .white), editor: editor) }
                            ValueSlider(title: "Mix", value: fx(\.mix, 1), reset: 1)
                            Button { editor.startEffectBrush() } label: { Label("Brush parts of it away", systemImage: "paintbrush.pointed").font(.subheadline) }.frame(minHeight: 44)
                        }.padding(.horizontal, 18)
                    }.frame(height: 128)
                }
                Chips(items: EffectInfo.groups, title: { $0 }, selection: $fxGroup)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        Thumb(editor: editor, title: "None", filter: nil, effect: nil, active: editor.target?.effect == nil) { editor.update { $0.effect = nil; $0.effectMask = nil } }
                        ForEach(EffectInfo.all.filter { $0.group == fxGroup }) { i in
                            Thumb(editor: editor, title: i.name, filter: nil, effect: i.id, active: editor.target?.effect?.id == i.id) {
                                if editor.target?.effect?.id != i.id {
                                    var e = EffectSetting(id: i.id)
                                    if i.id == "splash" { e.color = RGBA(hex: 0xE0302A) }
                                    editor.update { $0.effect = e }
                                }
                                Haptic.tick()
                            }
                        }
                    }.padding(.horizontal, 16)
                }.frame(height: 96)
            }
        }
    }
    private func fx<T>(_ p: WritableKeyPath<EffectSetting, T>, _ d: T) -> Binding<T> {
        Binding(get: { editor.target?.effect?[keyPath: p] ?? d }, set: { v in editor.update { $0.effect?[keyPath: p] = v } })
    }

    // MARK: Colours

    private var hsl: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0..<8, id: \.self) { i in
                    Button { band = i } label: {
                        Circle().fill(Color(hue: Double(HSLBands.hues[i]) / 360, saturation: 0.8, brightness: 0.95)).frame(width: 26, height: 26)
                            .overlay(Circle().strokeBorder(Color.white, lineWidth: band == i ? 3 : 0).padding(-5)).frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.plain).accessibilityLabel(HSLBands.names[i])
                }
            }
            ValueSlider(title: "Hue", value: Binding(get: { editor.target?.hsl.hue[band] ?? 0 }, set: { v in editor.update { $0.hsl.hue[band] = v } }), range: -1...1)
            ValueSlider(title: "Saturation", value: Binding(get: { editor.target?.hsl.sat[band] ?? 0 }, set: { v in editor.update { $0.hsl.sat[band] = v } }), range: -1...1)
            ValueSlider(title: "Lightness", value: Binding(get: { editor.target?.hsl.lum[band] ?? 0 }, set: { v in editor.update { $0.hsl.lum[band] = v } }), range: -1...1)
        }.padding(.horizontal, 18)
    }

    // MARK: Canvas and frame

    private var canvas: some View {
        VStack(spacing: 4) {
            Chips(items: ["Size", "Color", "Gradient", "Blur", "None"], title: { $0 }, selection: Binding(get: { canvasTab }, set: { t in
                canvasTab = t
                switch t {
                case "Color": if case .color = editor.doc.background {} else { editor.doc.background = .color(.white) }
                case "Gradient": if case .gradient = editor.doc.background {} else { editor.doc.background = .gradient(RGBA(hex: 0xFF9F1C), RGBA(hex: 0xFF6FB5), angle: 0.6) }
                case "Blur": if case .blur = editor.doc.background {} else { editor.doc.background = .blur(0.5) }
                case "None": editor.doc.background = .clear
                default: break
                }
            }))
            Group {
                switch canvasTab {
                case "Color": ColorRow(title: "", color: Binding(get: { if case .color(let c) = editor.doc.background { return c }; return .white }, set: { editor.doc.background = .color($0) }), editor: editor).padding(.leading, 18)
                case "Gradient":
                    if case .gradient(let a, let b, let t) = editor.doc.background {
                        VStack(spacing: 0) {
                            ColorRow(title: "From", color: Binding(get: { a }, set: { editor.doc.background = .gradient($0, b, angle: t) }))
                            ColorRow(title: "To", color: Binding(get: { b }, set: { editor.doc.background = .gradient(a, $0, angle: t) }))
                            ValueSlider(title: "Direction", value: Binding(get: { t }, set: { editor.doc.background = .gradient(a, b, angle: $0) }), range: -Double.pi...Double.pi)
                        }.padding(.horizontal, 18)
                    }
                case "Blur": ValueSlider(title: "Softness", value: Binding(get: { if case .blur(let v) = editor.doc.background { return v }; return 0.5 }, set: { editor.doc.background = .blur($0) }), reset: 0.5).padding(.horizontal, 18)
                case "None": Text("The background is transparent. Save as PNG to keep it.").font(.footnote).foregroundStyle(Theme.quiet.color)
                default:
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            fitButton("1:1", 1); fitButton("4:5", 0.8); fitButton("9:16", 9 / 16.0); fitButton("3:4", 0.75); fitButton("4:3", 4 / 3.0); fitButton("16:9", 16 / 9.0)
                            ToolButton(title: "Border", symbol: "plus.rectangle") { grow(1.08) }
                            ToolButton(title: "Trim", symbol: "minus.rectangle") { grow(1 / 1.08) }
                        }.padding(.horizontal, 12)
                    }
                }
            }.frame(minHeight: 62)
        }
    }
    private func setCanvas(_ s: Vec, from start: Document? = nil) {
        guard max(s.x, s.y) <= 8192, min(s.x, s.y) >= 64 else { return }
        var d = start ?? editor.doc
        d.background = editor.doc.background
        d.resizeCanvas(to: Vec(s.x.rounded(), s.y.rounded()))
        editor.doc = d; editor.viewport.canvas = d.size
        Haptic.tick()
    }
    private func fitButton(_ t: String, _ r: Double) -> some View {
        ToolButton(title: t, symbol: r > 1.01 ? "rectangle" : (r < 0.99 ? "rectangle.portrait" : "square"), active: abs(editor.doc.size.x / editor.doc.size.y - r) < 0.005) {
            // Grow around the picture so nothing is cut off.
            let b = editor.toolStart.size
            setCanvas(Vec(max(b.x, b.y * r), max(b.y, b.x / r)), from: editor.toolStart)
        }
    }
    private func grow(_ k: Double) {
        let d = min(editor.doc.size.x, editor.doc.size.y) * (k - 1)
        setCanvas(editor.doc.size + Vec(d, d))
    }

    private var frame: some View {
        VStack(spacing: 2) {
            if editor.doc.frame != nil {
                VStack(spacing: 0) {
                    ValueSlider(title: "Width", value: Binding(get: { editor.doc.frame?.width ?? 0.35 }, set: { editor.doc.frame?.width = $0 }), reset: 0.35)
                    ColorRow(title: "Color", color: Binding(get: { editor.doc.frame?.color ?? .white }, set: { editor.doc.frame?.color = $0 }), editor: editor)
                }.padding(.horizontal, 18)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ToolButton(title: "None", symbol: "nosign", active: editor.doc.frame == nil) { editor.doc.frame = nil }
                    ForEach(FrameKind.allCases, id: \.self) { k in
                        ToolButton(title: k.title, symbol: ["line": "square", "inset": "square.inset.filled", "rounded": "app", "polaroid": "photo.artframe", "film": "film", "corners": "viewfinder", "torn": "scribble"][k.rawValue] ?? "square",
                                   active: editor.doc.frame?.kind == k) {
                            var f = editor.doc.frame ?? FrameStyle(kind: k); f.kind = k
                            if k == .film && f.color == .white { f.color = RGBA(hex: 0x0E0E0E) }
                            editor.doc.frame = f
                        }
                    }
                }.padding(.horizontal, 10)
            }
        }
    }

    // MARK: Layer looks

    private var blend: some View {
        VStack(spacing: 2) {
            ValueSlider(title: "Opacity", value: editor.binding(\.opacity, 1), reset: 1).padding(.horizontal, 18)
            Chips(items: BlendMode.allCases, title: { $0.title }, selection: editor.binding(\.blend, .normal))
        }
    }

    private func text<T>(_ p: WritableKeyPath<TextStyle, T>) -> Binding<T> {
        Binding(get: { if case .text(let t)? = editor.target?.content { return t[keyPath: p] }; return TextStyle()[keyPath: p] },
                set: { v in editor.update { if case .text(var t) = $0.content { t[keyPath: p] = v; $0.content = .text(t) } } })
    }

    private var textStyle: some View {
        VStack(spacing: 4) {
            Chips(items: ["Font", "Color", "Outline", "Label", "Spacing", "Bend"], title: { $0 }, selection: $textTab)
            Group {
                switch textTab {
                case "Color":
                    VStack(spacing: 0) {
                        ColorRow(title: "Color", color: text(\.color), editor: editor)
                        Toggle("Fade to a second color", isOn: Binding(get: { text(\.color2).wrappedValue != nil }, set: { text(\.color2).wrappedValue = $0 ? Theme.accent : nil })).font(.footnote).frame(minHeight: 40)
                        if text(\.color2).wrappedValue != nil { ColorRow(title: "Second", color: Binding(get: { text(\.color2).wrappedValue ?? .white }, set: { text(\.color2).wrappedValue = $0 }), editor: editor) }
                    }
                case "Outline": VStack(spacing: 0) { ValueSlider(title: "Width", value: text(\.strokeWidth), range: 0...0.3); ColorRow(title: "Color", color: text(\.strokeColor), editor: editor) }
                case "Label": VStack(spacing: 0) { ValueSlider(title: "Opacity", value: text(\.plate)); ColorRow(title: "Color", color: text(\.plateColor), editor: editor) }
                case "Spacing":
                    VStack(spacing: 0) {
                        Picker("Alignment", selection: text(\.align)) {
                            Image(systemName: "text.alignleft").tag(TextAlign.left); Image(systemName: "text.aligncenter").tag(TextAlign.center); Image(systemName: "text.alignright").tag(TextAlign.right)
                        }.pickerStyle(.segmented)
                        ValueSlider(title: "Letters", value: text(\.tracking), range: -0.15...0.5)
                        ValueSlider(title: "Lines", value: text(\.lineSpacing), range: -0.4...1)
                    }
                case "Bend": ValueSlider(title: "Bend", value: text(\.bend), range: -1...1)
                default: FontStrip(font: text(\.font))
                }
            }.padding(.horizontal, textTab == "Font" ? 0 : 18).frame(minHeight: 126, alignment: .top)
        }
    }

    private func shape<T>(_ p: WritableKeyPath<ShapeStyle, T>) -> Binding<T> {
        Binding(get: { if case .shape(let s)? = editor.target?.content { return s[keyPath: p] }; return ShapeStyle(shape: .circle)[keyPath: p] },
                set: { v in editor.update { if case .shape(var s) = $0.content { s[keyPath: p] = v; $0.content = .shape(s) } } })
    }

    private var shapeStyle: some View {
        ScrollView {
            VStack(spacing: 0) {
                Toggle("Fill", isOn: shape(\.filled)).font(.footnote).frame(minHeight: 40)
                if shape(\.filled).wrappedValue {
                    ColorRow(title: "Color", color: shape(\.fill), editor: editor)
                    Toggle("Fade to a second color", isOn: Binding(get: { shape(\.fill2).wrappedValue != nil }, set: { shape(\.fill2).wrappedValue = $0 ? RGBA(hex: 0xFF9F1C) : nil })).font(.footnote).frame(minHeight: 40)
                    if shape(\.fill2).wrappedValue != nil { ColorRow(title: "Second", color: Binding(get: { shape(\.fill2).wrappedValue ?? .white }, set: { shape(\.fill2).wrappedValue = $0 }), editor: editor) }
                }
                ValueSlider(title: "Border", value: shape(\.strokeWidth), range: 0...0.15)
                ColorRow(title: "Border", color: shape(\.strokeColor), editor: editor)
                ValueSlider(title: "Width", value: Binding(get: { shape(\.size).wrappedValue.x / max(1, shape(\.size).wrappedValue.y) }, set: { r in
                    var s = shape(\.size).wrappedValue; s.x = max(0.2, r) * s.y; shape(\.size).wrappedValue = s }), range: 0.2...4, reset: 1)
            }.padding(.horizontal, 18)
        }.frame(height: 172)
    }
}

// MARK: - Pieces

struct Thumb: View {
    let editor: Editor
    let title: String
    let filter: String?
    let effect: String?
    let active: Bool
    let action: () -> Void
    @State private var image: CGImage?
    /// Text and shapes borrow the first photo for their previews.
    private var sample: Layer? { if let t = editor.target, t.isImage { return t }; return editor.doc.layers.first { $0.isImage } }
    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Color.clear.frame(width: 66, height: 66)
                    .overlay { if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() } }
                    .background(Theme.raised.color)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.accent.color, lineWidth: active ? 3 : 0))
                Text(title).font(.caption2).foregroundStyle(active ? Theme.accent.color : Color.white).lineLimit(1).frame(width: 70)
            }
        }
        .buttonStyle(.plain)
        .task(id: sample?.imageID) { if let l = sample { image = await editor.thumbs.image(l, filter: filter, effect: effect) } }
        .accessibilityLabel(title).accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct FontStrip: View {
    @Binding var font: String
    static let all: [String] = UIFont.familyNames.sorted().filter { !$0.hasPrefix(".") && !$0.contains("Emoji") && !$0.contains("Symbol") && !$0.contains("Dingbats") }
    var body: some View {
        VStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(Self.all, id: \.self) { f in
                        let on = family == f
                        Button { font = Self.bold(f); Haptic.tick() } label: {
                            Text(f).font(.custom(Self.bold(f), size: 19)).lineLimit(1).padding(.horizontal, 14).frame(height: 48)
                                .background(on ? Color.white : Theme.raised.color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .foregroundStyle(on ? Color.black : Color.white)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 16)
            }.frame(height: 52)
            Chips(items: UIFont.fontNames(forFamilyName: family), title: { $0.contains("-") ? String($0.split(separator: "-").last ?? "") : "Regular" }, selection: $font)
        }
    }
    private var family: String { UIFont(name: font, size: 12)?.familyName ?? "" }
    static func bold(_ f: String) -> String {
        let n = UIFont.fontNames(forFamilyName: f)
        return n.first { $0.hasSuffix("-Bold") || $0.hasSuffix("-BoldMT") } ?? n.first ?? "AvenirNext-Bold"
    }
}

struct CurveEditor: View {
    @Binding var curves: Curves
    @Binding var channel: Int
    @State private var active: Int?
    private let colors: [Color] = [.white, .red, .green, .blue]
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    Button { channel = i } label: {
                        Circle().fill(colors[i]).frame(width: 24, height: 24).overlay(Circle().strokeBorder(Theme.accent.color, lineWidth: channel == i ? 3 : 0).padding(-4)).frame(width: 44, height: 38)
                    }.buttonStyle(.plain).accessibilityLabel(["All channels", "Red", "Green", "Blue"][i])
                }
                Button { curves.y[channel] = Curves.flat } label: { Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 34) }.buttonStyle(.plain).accessibilityLabel("Reset curve")
            }
            GeometryReader { g in
                let w = g.size.width, h = g.size.height
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 10).fill(Theme.raised.color)
                    Path { p in for i in 1...3 { let f = CGFloat(i) / 4; p.move(to: CGPoint(x: w * f, y: 0)); p.addLine(to: CGPoint(x: w * f, y: h)); p.move(to: CGPoint(x: 0, y: h * f)); p.addLine(to: CGPoint(x: w, y: h * f)) } }
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                    Path { p in
                        let t = Curves.table(curves.y[channel], count: 80)
                        p.addLines(t.enumerated().map { CGPoint(x: w * CGFloat($0.offset) / 79, y: h * (1 - CGFloat($0.element))) })
                    }.stroke(colors[channel], lineWidth: 2.5)
                    ForEach(0..<5, id: \.self) { i in
                        Circle().fill(active == i ? Theme.accent.color : Color.white).frame(width: 15, height: 15).position(x: w * CGFloat(i) / 4, y: h * (1 - curves.y[channel][i]))
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let i = active ?? min(4, max(0, Int((v.startLocation.x / w * 4).rounded())))
                    active = i
                    curves.y[channel][i] = min(1, max(0, 1 - Double(v.location.y / h)))
                }.onEnded { _ in active = nil })
            }.frame(height: 190)
        }.padding(.horizontal, 18).padding(.bottom, 6)
    }
}

/// Retouch, reshape, draw and cutout share one brush, so they share one panel.
struct BrushPanel: View {
    let editor: Editor
    @Bindable var session: PixelSession
    var body: some View {
        VStack(spacing: 2) {
            switch session.mode {
            case .mask: cutout
            case .warp:
                sliders(hard: false)
                strip { ForEach(WarpKind.allCases, id: \.self) { k in ToolButton(title: k.title, symbol: k.symbol, active: session.warp == k) { session.warp = k } } }
            case .draw:
                if ![.eraser, .rainbow].contains(session.kind) { ColorRow(title: "", color: $session.color, editor: editor).padding(.leading, 18) }
                sliders(hard: [.marker, .chalk, .eraser].contains(session.kind))
                strip { ForEach(BrushKind.drawing, id: \.self) { k in ToolButton(title: k.title, symbol: k.symbol, active: session.kind == k) { session.kind = k } } }
            default:
                if session.kind == .clone, session.cloneSource != nil {
                    Button { session.choosingSource = true } label: { Label("Choose a new source", systemImage: "scope").font(.subheadline) }.frame(minHeight: 40)
                }
                sliders(hard: true)
                strip { ForEach(BrushKind.retouch, id: \.self) { k in ToolButton(title: k.title, symbol: k.symbol, active: session.kind == k) { pick(k) } } }
            }
        }
    }
    private func pick(_ k: BrushKind) {
        session.kind = k
        // Gentle tools start gentle.
        session.strength = [.lighten, .darken, .saturate, .whiten].contains(k) ? 0.5 : ([.smoothSkin, .desaturate, .sharpen].contains(k) ? 0.7 : 1)
        session.hardness = [.heal, .clone].contains(k) ? 0.7 : 0.25
    }
    private func strip<C: View>(@ViewBuilder _ c: () -> C) -> some View { ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 4) { c() }.padding(.horizontal, 10) } }
    private func sliders(hard: Bool) -> some View {
        VStack(spacing: 0) {
            ValueSlider(title: "Size", value: $session.size, range: 0...1, reset: 0.3)
            if session.kind != .heal || session.mode != .retouch { ValueSlider(title: "Strength", value: $session.strength, range: 0.05...1, reset: 1) }
            if hard { ValueSlider(title: "Hardness", value: $session.hardness, reset: 0.7) }
        }.padding(.horizontal, 18)
    }

    private var cutout: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Picker("Mode", selection: $session.adding) { Text("Keep").tag(true); Text("Remove").tag(false) }.pickerStyle(.segmented)
                Button { session.invert(); editor.redraw() } label: { Image(systemName: "circle.righthalf.filled").frame(width: 44, height: 40) }.buttonStyle(.plain).accessibilityLabel("Invert")
                Button { session.reset(); editor.redraw() } label: { Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 40) }.buttonStyle(.plain).accessibilityLabel("Start over")
            }.padding(.horizontal, 18)
            Group {
                switch session.cut {
                case .brush: ValueSlider(title: "Size", value: $session.size, reset: 0.3).padding(.horizontal, 18)
                case .wand:
                    HStack { ValueSlider(title: "Range", value: $session.tolerance, range: 0.02...0.6, reset: 0.18); Toggle("Touching", isOn: $session.contiguous).toggleStyle(.button).font(.footnote) }.padding(.horizontal, 18)
                case .shape:
                    strip { ForEach(ShapeKind.basics + ShapeKind.decor, id: \.self) { k in
                        Button { session.stamp(k); editor.redraw() } label: { ShapeIcon(kind: k).fill(Color.white, style: FillStyle(eoFill: k == .ring)).frame(width: 30, height: 30).frame(width: 46, height: 40) }.buttonStyle(.plain).accessibilityLabel(k.title)
                    } }
                case .lasso: ValueSlider(title: "Soft edge", value: $session.feather).padding(.horizontal, 18)
                }
            }.frame(height: 44)
            strip {
                ForEach(PixelSession.CutTool.allCases, id: \.self) { t in ToolButton(title: t.title, symbol: t.symbol, active: session.cut == t) { session.cut = t } }
                Divider().frame(height: 34)
                ToolButton(title: "New layer", symbol: "plus.square.on.square") { editor.cutToLayer(saveSticker: false) }
                ToolButton(title: "Save sticker", symbol: "face.smiling") { editor.cutToLayer(saveSticker: true) }
            }
        }
    }
}

struct ShapeIcon: Shape {
    let kind: ShapeKind
    func path(in r: CGRect) -> Path { Path(kind.path.cgPath(in: r)) }
}

import SwiftUI
import Photos
import UniformTypeIdentifiers

struct TextEntry: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        NavigationStack {
            TextEditor(text: $text).font(.system(size: 28, weight: .bold)).multilineTextAlignment(.center).focused($focused)
                .scrollContentBackground(.hidden).padding()
                .navigationTitle(editor.editingText == nil ? "Add text" : "Edit text").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { save() }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            if let id = editor.editingText, let i = editor.doc.index(id), case .text(let t) = editor.doc.layers[i].content { text = t.text }
            focused = true
        }
    }
    private func save() {
        if let id = editor.editingText { editor.setText(id, text) } else { editor.addText(text) }
        editor.editingText = nil
        dismiss()
    }
}

struct StickerSheet: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    @State private var tab = "Shapes"
    private let grid = [GridItem(.adaptive(minimum: 58), spacing: 8)]
    private static let emoji: [(String, String)] = [
        ("Faces", "😀😃😄😁😆😅😂🤣😊😇🙂😉😍🥰😘😋😜🤪😎🤓🥳😏😢😭😡🤯😱🤗🤔😴🤠😈👻💀👽🤖🎃😺"),
        ("Hands and hearts", "👍👎👏🙌👋🤙👌✌🤞🤟🤘👈👉👆👇💪🙏❤🧡💛💚💙💜🖤🤍🤎💔💕💖💘💋"),
        ("Nature", "🐶🐱🐭🐰🦊🐻🐼🐨🐯🦁🐮🐷🐸🐵🦄🐝🦋🐢🐙🐬🦈🌸🌹🌻🌼🌷🌵🌴🍀🍁🍂🌈☀🌙⭐🌟⚡🔥❄🌊☁"),
        ("Food", "🍎🍊🍋🍌🍉🍇🍓🍒🍑🥑🌽🍕🍔🍟🌮🍣🍩🍪🎂🍰🧁🍫🍿🍦☕🧋🍷🍹🍺"),
        ("Fun", "🎉🎊🎈🎁🎄🎵🎶🎤🎧🎸🎮🎲⚽🏀🏈🎾🏄🚲🚗✈🚀🏝🗽🎡📷📌💡💎👑💄👓🕶🎩👟💯✅❌❗❓💬💭"),
    ]
    /// Older symbols such as ❤ draw as plain text unless told otherwise.
    private static func colorful(_ c: Character) -> String {
        c.unicodeScalars.first?.properties.isEmojiPresentation == true ? String(c) : String(c) + "\u{FE0F}"
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Chips(items: ["Shapes", "Emoji", "My stickers"], title: { $0 }, selection: $tab)
                ScrollView {
                    switch tab {
                    case "Emoji":
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(Self.emoji, id: \.0) { g in
                                Text(g.0).font(.subheadline.weight(.semibold))
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 50))], spacing: 6) {
                                    ForEach(Array(g.1.map(Self.colorful).enumerated()), id: \.offset) { e in
                                        Button { editor.addEmoji(e.element); dismiss() } label: { Text(e.element).font(.system(size: 36)).frame(width: 50, height: 50) }.buttonStyle(.plain)
                                    }
                                }
                            }
                        }.padding()
                    case "My stickers":
                        if StickerBox.shared.files.isEmpty {
                            Text("Use Cutout, then Save sticker, to keep pieces of your photos here.").font(.subheadline).foregroundStyle(Theme.quiet.color).multilineTextAlignment(.center).padding(40)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                                ForEach(StickerBox.shared.files, id: \.self) { u in
                                    Button { add(u) } label: { StickerImage(url: u).frame(height: 96).frame(maxWidth: .infinity).background(Theme.raised.color, in: RoundedRectangle(cornerRadius: 12)) }.buttonStyle(.plain)
                                        .contextMenu { Button(role: .destructive) { StickerBox.shared.delete(u) } label: { Label("Delete", systemImage: "trash") } }
                                }
                            }.padding()
                        }
                    default:
                        VStack(alignment: .leading, spacing: 12) {
                            section("Decor", ShapeKind.decor); section("Speech and labels", ShapeKind.callouts); section("Marks", ShapeKind.marks); section("Basic", ShapeKind.basics)
                        }.padding()
                    }
                }
            }
            .navigationTitle("Stickers").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
    private func section(_ t: String, _ k: [ShapeKind]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t).font(.subheadline.weight(.semibold))
            LazyVGrid(columns: grid, spacing: 8) {
                ForEach(k, id: \.self) { s in
                    Button { editor.addShape(s); dismiss() } label: {
                        ShapeIcon(kind: s).fill(Theme.accent.color, style: FillStyle(eoFill: s == .ring)).frame(width: 34, height: 34).frame(maxWidth: .infinity, minHeight: 58)
                            .background(Theme.raised.color, in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain).accessibilityLabel(s.title)
                }
            }
        }
    }
    private func add(_ u: URL) {
        if let d = try? Data(contentsOf: u), let cg = ImageStore.decode(d) { editor.addImage(cg, name: "Sticker", opaque: false) } else { editor.message = "That sticker could not be read." }
        dismiss()
    }
}

private struct StickerImage: View {
    let url: URL
    @State private var image: UIImage?
    var body: some View {
        Group { if let image { Image(uiImage: image).resizable().scaledToFit().padding(8) } else { Color.clear } }
            .task(id: url) { image = await UIImage(contentsOfFile: url.path)?.byPreparingThumbnail(ofSize: CGSize(width: 240, height: 240)) }
    }
}

struct OverlaySheet: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 12) {
                    ForEach(OverlayKind.allCases, id: \.self) { k in
                        Button { editor.addOverlay(k); dismiss() } label: { OverlayTile(kind: k) }.buttonStyle(.plain)
                    }
                }.padding()
            }
            .navigationTitle("Light and texture").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct OverlayTile: View {
    let kind: OverlayKind
    @State private var image: CGImage?
    var body: some View {
        VStack(spacing: 6) {
            Color.black.frame(height: 120).overlay { if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() } }.clipShape(RoundedRectangle(cornerRadius: 12))
            Text(kind.title).font(.caption)
        }
        .task { let k = kind; image = await Task.detached { k.render(180, 220).cgImage }.value }
    }
}

struct LayersSheet: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(editor.doc.layers.reversed())) { l in
                    HStack(spacing: 14) {
                        Image(systemName: symbol(l)).frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title(l)).lineLimit(1)
                            if l.blend != .normal || l.opacity < 1 { Text("\(l.blend.title), \(Int(l.opacity * 100))%").font(.caption).foregroundStyle(Theme.quiet.color) }
                        }
                        Spacer()
                        Button { toggle(l.id, \.locked) } label: { Image(systemName: l.locked ? "lock.fill" : "lock.open").frame(width: 40, height: 40) }.buttonStyle(.borderless).accessibilityLabel(l.locked ? "Unlock" : "Lock")
                        Button { toggle(l.id, \.hidden) } label: { Image(systemName: l.hidden ? "eye.slash" : "eye").frame(width: 40, height: 40) }.buttonStyle(.borderless).accessibilityLabel(l.hidden ? "Show" : "Hide")
                    }
                    .foregroundStyle(l.hidden ? Theme.quiet.color : Color.white)
                    .contentShape(Rectangle())
                    .onTapGesture { if !l.locked { editor.selection = l.id; dismiss() } }
                    .listRowBackground(editor.selection == l.id ? Theme.raised.color : Color.clear)
                }
                .onMove { from, to in editor.change { d in var a = Array(d.layers.reversed()); a.move(fromOffsets: from, toOffset: to); d.layers = a.reversed() } }
                .onDelete { at in
                    editor.change { d in var a = Array(d.layers.reversed()); a.remove(atOffsets: at); d.layers = a.reversed() }
                    if editor.doc.index(editor.selection) == nil { editor.selection = nil }
                }
            }
            .listStyle(.plain)
            .navigationTitle("Layers").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
    private func toggle(_ id: UUID, _ p: WritableKeyPath<Layer, Bool>) {
        editor.change { d in if let i = d.index(id) { d.layers[i][keyPath: p].toggle(); if !d.layers[i].locked { d.layers[i].clip = nil } } }
        if let l = editor.selected, l.hidden || l.locked { editor.selection = nil }
    }
    private func symbol(_ l: Layer) -> String { switch l.content { case .image: "photo"; case .text: "textformat"; case .shape: "square.on.circle" } }
    private func title(_ l: Layer) -> String { if case .text(let t) = l.content { return t.text }; return l.name }
}

struct ExportSheet: View {
    let editor: Editor
    @Environment(\.dismiss) private var dismiss
    @State private var format = "JPEG"
    @State private var side = 0
    @State private var quality = 0.92
    @State private var working = false
    @State private var file: ShareFile?
    @State private var status: String?

    private var full: Int { Int(max(editor.doc.size.x, editor.doc.size.y)) }
    private var scale: Double { side == 0 ? 1 : min(1, Double(side) / Double(full)) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Format", selection: $format) { ForEach(["JPEG", "PNG", "HEIC"], id: \.self) { Text($0) } }.pickerStyle(.segmented)
                    Picker("Size", selection: $side) {
                        Text("Full size").tag(0)
                        ForEach([2048, 1080].filter { $0 < full }, id: \.self) { Text("\($0) px long side").tag($0) }
                    }
                    LabeledContent("Pixels", value: "\(Int(editor.doc.size.x * scale)) × \(Int(editor.doc.size.y * scale))")
                    if format != "PNG" { VStack(alignment: .leading) { Text("Quality \(Int(quality * 100))"); Slider(value: $quality, in: 0.5...1) } }
                } footer: {
                    if editor.doc.background == .clear && format == "JPEG" { Text("JPEG has no transparency, so clear areas turn white. Choose PNG to keep them.") }
                }
                Section {
                    Button { run { url in try await saveToPhotos(url); status = "Saved to Photos"; Haptic.done() } } label: { Label("Save to Photos", systemImage: "square.and.arrow.down").fontWeight(.semibold) }
                    Button { run { file = ShareFile(url: $0) } } label: { Label("Share or save to Files", systemImage: "square.and.arrow.up") }
                }.disabled(working)
                if working { HStack { ProgressView(); Text("Preparing your picture") } }
                if let status { Text(status).foregroundStyle(status.hasPrefix("Saved") ? Color.green : Theme.accent.color) }
            }
            .navigationTitle("Save").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .sheet(item: $file) { ShareView(url: $0.url) }
    }

    private struct Problem: Error { let text: String }

    private func run(_ then: @escaping @MainActor (URL) async throws -> Void) {
        working = true; status = nil
        var doc = editor.doc
        if format == "JPEG", doc.background == .clear { doc.background = .color(.white) }
        let final = doc, store = editor.store, k = scale, q = quality, f = format
        Task {
            defer { working = false }
            do {
                let url = await Task.detached(priority: .userInitiated) { () -> URL? in
                    guard let cg = Renderer(store: store).export(final, scale: k) else { return nil }
                    let type: UTType = f == "PNG" ? .png : (f == "HEIC" ? .heic : .jpeg)
                    let u = FileManager.default.temporaryDirectory.appendingPathComponent("Offcut \(Int(Date().timeIntervalSince1970)).\(f == "JPEG" ? "jpg" : f.lowercased())")
                    return ImageStore.write(cg, to: u, type: type, quality: q) ? u : nil
                }.value
                guard let url else { throw Problem(text: "The picture could not be written. Check that your phone has free space.") }
                try await then(url)
            } catch let p as Problem { status = p.text } catch { status = "Photos could not save this picture. \(error.localizedDescription)" }
        }
    }

    private func saveToPhotos(_ url: URL) async throws {
        let ok = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard ok == .authorized || ok == .limited else { throw Problem(text: "Offcut needs permission to add photos. Turn it on in Settings, Privacy, Photos.") }
        try await PHPhotoLibrary.shared().performChanges { PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil) }
        try? FileManager.default.removeItem(at: url)
    }
}

struct ShareFile: Identifiable { let url: URL; var id: URL { url } }

struct ShareView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

import SwiftUI
import PhotosUI

struct HomeView: View {
    let library: ProjectLibrary
    @State private var editor: Editor?
    @State private var pick: PhotosPickerItem?
    @State private var collagePicks: [PhotosPickerItem] = []
    @State private var collage: CollageDraft?
    @State private var loading = false
    @State private var notice: Notice?
    @State private var camera = false
    @State private var blank = false
    @State private var doomed: Project?

    private let sizes: [(String, Vec)] = [("Square", Vec(2048, 2048)), ("Portrait 4:5", Vec(2048, 2560)), ("Story 9:16", Vec(1440, 2560)), ("Wide 16:9", Vec(2560, 1440)), ("Photo 3:2", Vec(2700, 1800))]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text("Offcut").font(.system(size: 40, weight: .heavy)).padding(.top, 12)

                PhotosPicker(selection: $pick, matching: .images) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Edit a photo").font(.title2.weight(.bold))
                            Text("Choose one from your library").font(.subheadline)
                        }
                        Spacer()
                        Image(systemName: "photo.badge.plus").font(.system(size: 34))
                    }
                    .foregroundStyle(Color.black).padding(22).frame(minHeight: 120)
                    .background(Theme.accent.color, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }.buttonStyle(.plain)

                HStack(spacing: 10) {
                    PhotosPicker(selection: $collagePicks, maxSelectionCount: 9, selectionBehavior: .ordered, matching: .images) { tile("Collage", "rectangle.3.group") }.buttonStyle(.plain)
                    Button { if UIImagePickerController.isSourceTypeAvailable(.camera) { camera = true } else { notice = Notice(text: "This device has no camera.") } } label: { tile("Camera", "camera") }.buttonStyle(.plain)
                    Button { blank = true } label: { tile("Blank", "square.dashed") }.buttonStyle(.plain)
                }

                if library.projects.isEmpty {
                    Text("Your edits are kept here, on this phone, so you can come back and change them.")
                        .font(.subheadline).foregroundStyle(Theme.quiet.color)
                } else {
                    Text("Your edits").font(.title3.weight(.semibold))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        ForEach(library.projects) { p in
                            Button { open(p) } label: { ProjectTile(project: p) }.buttonStyle(.plain)
                                .contextMenu {
                                    Button { library.duplicate(p) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                                    Button(role: .destructive) { doomed = p } label: { Label("Delete", systemImage: "trash") }
                                }
                        }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 40)
        }
        .background(Theme.canvas.color.ignoresSafeArea())
        .overlay { if loading { ProgressView().controlSize(.large).padding(28).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18)) } }
        .onChange(of: pick) { _, p in
            guard let p else { return }
            pick = nil
            load([p]) { if let i = $0.first { editor = library.open(photo: i) } }
        }
        .onChange(of: collagePicks) { _, p in
            guard !p.isEmpty else { return }
            collagePicks = []
            if p.count < 2 { notice = Notice(text: "Choose at least two photos for a collage."); return }
            load(p, maxSide: 2400) { if $0.count > 1 { collage = CollageDraft(images: $0) } }
        }
        .fullScreenCover(item: $editor, onDismiss: { library.reload() }) { EditorView(editor: $0) }
        .fullScreenCover(item: $collage) { d in
            CollageView(draft: d) { img in
                collage = nil
                // Let one cover finish closing before the next one opens.
                if let img { Task { try? await Task.sleep(for: .milliseconds(550)); editor = library.open(photo: img) } }
            }
        }
        .fullScreenCover(isPresented: $camera) {
            CameraView { data in
                camera = false
                guard let data else { return }
                Task {
                    let cg = await Task.detached { ImageStore.decode(data) }.value
                    try? await Task.sleep(for: .milliseconds(450))
                    if let cg { editor = library.open(photo: cg) }
                }
            }.ignoresSafeArea()
        }
        .confirmationDialog("Canvas size", isPresented: $blank, titleVisibility: .visible) {
            ForEach(sizes, id: \.0) { s in Button(s.0) { editor = library.blank(s.1) } }
        }
        .confirmationDialog("Delete this edit? Photos in your library are not affected.", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let d = doomed { library.delete(d) }; doomed = nil }
        }
        .alert(item: $notice) { Alert(title: Text($0.text)) }
        #if DEBUG
        .task {
            if SelfCheck.screen == "sheet" { SelfCheck.contactSheet() } else if let e = SelfCheck.openIfAsked(library) { editor = e }
        }
        #endif
    }

    private func tile(_ t: String, _ s: String) -> some View {
        VStack(spacing: 8) { Image(systemName: s).font(.system(size: 22)).frame(height: 26); Text(t).font(.subheadline.weight(.medium)) }
            .frame(maxWidth: .infinity, minHeight: 88).foregroundStyle(Color.white)
            .background(Theme.raised.color, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func open(_ p: Project) {
        if let e = library.open(p) { editor = e } else { notice = Notice(text: "This edit could not be opened.") }
    }

    private func load(_ items: [PhotosPickerItem], maxSide: Int = ImageStore.maxSide, then: @escaping ([CGImage]) -> Void) {
        loading = true
        Task {
            var out: [CGImage] = []
            for i in items {
                if let d = try? await i.loadTransferable(type: Data.self), let cg = await Task.detached(operation: { ImageStore.decode(d, maxSide: maxSide) }).value { out.append(cg) }
            }
            loading = false
            if out.count < items.count { notice = Notice(text: out.isEmpty ? "That photo could not be read. If it is stored in iCloud, check your connection." : "Some photos could not be read and were left out.") }
            then(out)
        }
    }
}

extension Editor: Identifiable { nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) } }

private struct ProjectTile: View {
    let project: Project
    @State private var image: UIImage?
    var body: some View {
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } else { Image(systemName: "photo").foregroundStyle(Theme.quiet.color) } }
            .background(Theme.raised.color)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
            .task(id: project) { image = UIImage(contentsOfFile: project.thumbURL.path) }
            .accessibilityLabel("Edit from \(project.modified.formatted(date: .abbreviated, time: .shortened))")
    }
}

struct CameraView: UIViewControllerRepresentable {
    let done: (Data?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera; c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (Data?) -> Void
        init(done: @escaping (Data?) -> Void) { self.done = done }
        func imagePickerController(_ p: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.98))
        }
        func imagePickerControllerDidCancel(_ p: UIImagePickerController) { done(nil) }
    }
}

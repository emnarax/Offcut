import SwiftUI
import UIKit

/// A project on disk: Documents/Projects/<id>/{doc.json, thumb.jpg, images/}.
struct Project: Identifiable, Hashable {
    let folder: URL
    var modified: Date
    var id: String { folder.lastPathComponent }
    private var docURL: URL { folder.appendingPathComponent("doc.json") }
    var images: URL { folder.appendingPathComponent("images") }
    var thumbURL: URL { folder.appendingPathComponent("thumb.jpg") }

    func save(_ d: Document) {
        guard let data = try? JSONEncoder().encode(d) else { return }
        try? data.write(to: docURL, options: .atomic)
    }
    func load() -> Document? { (try? Data(contentsOf: docURL)).flatMap { try? JSONDecoder().decode(Document.self, from: $0) } }
    func saveThumbnail(_ cg: CGImage) { ImageStore.write(cg, to: thumbURL, type: .jpeg, quality: 0.8) }
}

@MainActor @Observable
final class ProjectLibrary {
    private(set) var projects: [Project] = []
    @ObservationIgnored private let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Projects")

    init() { reload() }

    func reload() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        projects = dirs.compactMap { d in
            let f = d.appendingPathComponent("doc.json")
            guard let a = try? FileManager.default.attributesOfItem(atPath: f.path), let m = a[.modificationDate] as? Date else { return nil }
            return Project(folder: d, modified: m)
        }.sorted { $0.modified > $1.modified }
    }

    private func make(_ build: (ImageStore) -> Document) -> Editor {
        let p = Project(folder: root.appendingPathComponent(UUID().uuidString), modified: Date())
        let store = ImageStore(folder: p.images), doc = build(store)
        p.save(doc)
        return Editor(project: p, doc: doc, store: store)
    }

    /// A photo becomes the locked bottom layer of a canvas its own size.
    func open(photo cg: CGImage) -> Editor {
        make { store in
            let size = Vec(Double(cg.width), Double(cg.height)), alpha = ImageStore.hasAlpha(cg)
            var l = Layer(name: "Photo", content: .image(id: store.add(cg, opaque: !alpha), size: size), center: size * 0.5)
            l.locked = true
            return Document(size: size, background: alpha ? .clear : .color(.white), layers: [l])
        }
    }
    func blank(_ size: Vec) -> Editor { make { _ in Document(size: size) } }

    func open(_ p: Project) -> Editor? { p.load().map { Editor(project: p, doc: $0, store: ImageStore(folder: p.images)) } }

    func delete(_ p: Project) { try? FileManager.default.removeItem(at: p.folder); reload() }
    func duplicate(_ p: Project) { try? FileManager.default.copyItem(at: p.folder, to: root.appendingPathComponent(UUID().uuidString)); reload() }
}

/// Cutouts the user has saved, available in every project on this phone.
@MainActor @Observable
final class StickerBox {
    static let shared = StickerBox()
    private(set) var files: [URL] = []
    @ObservationIgnored private let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Stickers")
    private init() { reload() }
    private func reload() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        files = ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "png" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    func add(_ cg: CGImage) {
        ImageStore.write(cg, to: root.appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000)).png"), type: .png, quality: 1)
        reload()
    }
    func delete(_ u: URL) { try? FileManager.default.removeItem(at: u); reload() }
}

struct Notice: Identifiable { let id = UUID(); let text: String }

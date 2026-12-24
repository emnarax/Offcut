import UIKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// The pixels behind one project. Images never change once added: an edit adds a new one, which is
/// what makes undo cheap. Everything is written to the app's own folder on this phone.
final class ImageStore: @unchecked Sendable {
    static let maxSide = 4096
    let folder: URL
    private var cache: [String: CGImage] = [:]
    private var proxies: [String: CIImage] = [:]
    private var writing = Set<String>()
    private let lock = NSRecursiveLock()
    private let disk = DispatchQueue(label: "offcut.images", qos: .utility)

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func url(_ id: String) -> URL { folder.appendingPathComponent(id + ".img") }

    func add(_ image: CGImage, opaque: Bool) -> String {
        let id = UUID().uuidString
        lock.lock(); cache[id] = image; writing.insert(id); lock.unlock()
        disk.async { [self] in
            let ok = Self.write(image, to: url(id), type: opaque ? .jpeg : .png, quality: 0.97)
            // If the disk is full the picture stays in memory, so the session is not lost.
            lock.lock(); if ok { writing.remove(id) }; lock.unlock()
        }
        return id
    }

    func cg(_ id: String) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        if let c = cache[id] { return c }
        guard let src = CGImageSourceCreateWithURL(url(id) as CFURL, nil),
              let raw = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let img = PixelBuffer(raw).cgImage else { return nil }
        cache[id] = img
        return img
    }

    /// `level` is a whole reduction factor. Small previews read a small copy, which keeps sliders smooth.
    func ci(_ id: String, level: Int) -> CIImage? {
        lock.lock(); defer { lock.unlock() }
        let key = "\(id)/\(level)"
        if let p = proxies[key] { return p }
        guard let full = cg(id) else { return nil }
        var img = full
        if level > 1, let small = PixelBuffer(full, width: max(1, full.width / level), height: max(1, full.height / level)).cgImage { img = small }
        let c = CIImage(cgImage: img)
        proxies[key] = c
        return c
    }

    func buffer(_ id: String) -> PixelBuffer? { cg(id).map { PixelBuffer($0) } }

    /// Frees decoded pixels that the visible document does not use. They reload from disk on undo.
    func trim(keeping ids: Set<String>) {
        lock.lock(); defer { lock.unlock() }
        for k in cache.keys where !ids.contains(k) && !writing.contains(k) { cache[k] = nil }
        for k in proxies.keys where !ids.contains(String(k.prefix(36))) { proxies[k] = nil }
    }

    /// Deletes files no longer referenced. Called when a project closes and its undo history ends.
    func collect(keeping ids: Set<String>) {
        disk.async { [self] in
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for f in files where f.pathExtension == "img" && !ids.contains(f.deletingPathExtension().lastPathComponent) {
                try? FileManager.default.removeItem(at: f)
            }
        }
    }

    // MARK: Reading and writing

    /// Decodes any photo iOS can read, upright, in sRGB, at most 4096 px on the long side.
    static func decode(_ data: Data, maxSide: Int = maxSide) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        guard let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return PixelBuffer(img).cgImage
    }

    static func hasAlpha(_ i: CGImage) -> Bool {
        let p = PixelBuffer(i, width: min(256, i.width), height: min(256, i.height))
        for k in 0..<p.width * p.height where p.data[k * 4 + 3] < 250 { return true }
        return false
    }

    @discardableResult
    static func write(_ image: CGImage, to url: URL, type: UTType, quality: Double) -> Bool {
        guard let d = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(d)
    }
}

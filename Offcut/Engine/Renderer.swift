import CoreImage
import Metal
import UIKit

/// A buffer being painted on right now, mirrored into a GPU texture so only the touched
/// rectangle is uploaded on each move.
final class LiveTexture {
    let buffer: PixelBuffer
    private let texture: MTLTexture

    init?(_ b: PixelBuffer, device: MTLDevice) {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: b.width, height: b.height, mipmapped: false)
        d.usage = [.shaderRead]; d.storageMode = .shared
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        buffer = b; texture = t
        upload(IRect(x0: 0, y0: 0, x1: b.width, y1: b.height))
    }

    func upload(_ r: IRect) {
        let r = r.clipped(buffer.width, buffer.height)
        if r.isEmpty { return }
        texture.replace(region: MTLRegionMake2D(r.x0, r.y0, r.width, r.height), mipmapLevel: 0,
                        withBytes: buffer.data + (r.y0 * buffer.width + r.x0) * 4, bytesPerRow: buffer.rowBytes)
    }

    /// A fresh wrapper each time, so Core Image never serves a cached copy of older pixels.
    var image: CIImage {
        (CIImage(mtlTexture: texture, options: [.colorSpace: sRGB]) ?? CIImage.empty()).oriented(.downMirrored)
    }
}

struct Live {
    enum Role { case pixels, mask, effectMask }
    var layer: UUID
    var role: Role
    var image: CIImage
}

/// Turns a document into one Core Image graph. The GPU evaluates it in a single pass.
final class Renderer {
    static let device = MTLCreateSystemDefaultDevice()
    static let context: CIContext = {
        // Blending happens in sRGB values, like other photo editors, so colours match the lookup tables.
        let o: [CIContextOption: Any] = [.workingColorSpace: sRGB, .cacheIntermediates: true]
        if let device { return CIContext(mtlDevice: device, options: o) }
        return CIContext(options: o)
    }()

    let store: ImageStore
    private var looks: [UUID: (key: Layer, detail: Int, image: CIImage)] = [:]
    private var cubes: [ColorRecipe: Data] = [:]
    private var frames: (FrameStyle, CGSize, CIImage)?
    private var sizes: [LayerContent: Vec] = [:]

    init(store: ImageStore) { self.store = store }

    /// A layer's own size before its transform.
    func size(_ c: LayerContent) -> Vec {
        if case .image(_, let s) = c { return s }
        if let s = sizes[c] { return s }
        let s: Vec
        switch c {
        case .text(let t): s = Raster.textSize(t)
        case .shape(let p): s = Raster.shapeSize(p)
        case .image(_, let z): s = z
        }
        if sizes.count > 300 { sizes = [:] }
        sizes[c] = s
        return s
    }

    // MARK: Composition

    /// The whole canvas at `k` output pixels per canvas pixel, origin at the bottom left.
    func compose(_ doc: Document, scale k: Double, live: Live? = nil, original: Bool = false) -> CIImage {
        let rect = CGRect(x: 0, y: 0, width: doc.size.x * k, height: doc.size.y * k)
        var acc = original ? CIImage.empty() : background(doc, rect, k)
        for l in doc.layers where !l.hidden {
            if original {
                // "Before" shows the photo itself, placed where it is now.
                guard l.locked, l.isImage else { continue }
                var plain = Layer(name: "", content: l.content, center: l.center)
                plain.scale = l.scale; plain.rotation = l.rotation; plain.flipX = l.flipX; plain.flipY = l.flipY
                acc = clip(place(look(plain, k, live: nil), plain, doc, k), l, doc, k).over(acc)
                continue
            }
            let img = clip(place(look(l, k, live: live), l, doc, k), l, doc, k).faded(l.opacity)
            acc = blend(img, l.blend, acc)
        }
        if !original, let f = doc.frame { acc = frame(f, rect).over(acc) }
        return acc.cropped(to: rect)
    }

    private func clip(_ img: CIImage, _ l: Layer, _ doc: Document, _ k: Double) -> CIImage {
        guard let c = l.clip else { return img }
        return img.cropped(to: CGRect(x: c.x * k, y: (doc.size.y - c.y - c.h) * k, width: c.w * k, height: c.h * k))
    }

    private func background(_ doc: Document, _ rect: CGRect, _ k: Double) -> CIImage {
        switch doc.background {
        case .clear: return CIImage.empty()
        case .color(let c): return CIImage(color: CIColor(cgColor: c.cg)).cropped(to: rect)
        case .gradient(let a, let b, let angle):
            let d = Vec(sin(angle), -cos(angle)) * (hypot(rect.width, rect.height) / 2)
            return (ciFilter("CISmoothLinearGradient", nil, [
                "inputPoint0": CIVector(x: rect.midX - d.x, y: rect.midY - d.y), "inputPoint1": CIVector(x: rect.midX + d.x, y: rect.midY + d.y),
                "inputColor0": CIColor(cgColor: a.cg), "inputColor1": CIColor(cgColor: b.cg)]) ?? CIImage.empty()).cropped(to: rect)
        case .blur(let amount):
            guard let l = doc.layers.first(where: { $0.isImage && !$0.hidden }) else { return CIImage(color: .black).cropped(to: rect) }
            var plain = l; plain.effect = nil; plain.outline = 0; plain.shadow = 0; plain.radius = 0; plain.mask = nil; plain.tiltX = 0; plain.tiltY = 0
            let img = build(plain, 8, live: nil), e = img.extent
            let s = max(rect.width / e.width, rect.height / e.height) * 1.08
            let fill = img.transformed(by: CGAffineTransform(translationX: -e.midX, y: -e.midY)).transformed(by: CGAffineTransform(scaleX: s, y: s))
                .transformed(by: CGAffineTransform(translationX: rect.midX, y: rect.midY))
            return fill.clampedToExtent().ci("CIGaussianBlur", ["inputRadius": (0.008 + amount * 0.05) * max(rect.width, rect.height)]).cropped(to: rect)
        }
    }

    private func place(_ img: CIImage, _ l: Layer, _ doc: Document, _ k: Double) -> CIImage {
        // `look` returns an image whose nominal size maps to the layer's size; its centre is the layer's centre.
        let n = size(l.content), p = Self.pixels(n, density(l, k))
        let sx = l.scale * k * n.x / p.x, sy = l.scale * k * n.y / p.y
        let t = CGAffineTransform(translationX: -p.x / 2, y: -p.y / 2)
            .concatenating(CGAffineTransform(scaleX: l.flipX ? -sx : sx, y: l.flipY ? -sy : sy))
            .concatenating(CGAffineTransform(rotationAngle: -l.rotation))
            .concatenating(CGAffineTransform(translationX: l.center.x * k, y: (doc.size.y - l.center.y) * k))
        return img.transformed(by: t)
    }

    /// Working size in whole pixels. A fractional edge would be half transparent and smear into blurs.
    private static func pixels(_ n: Vec, _ d: Double) -> Vec { Vec(max(1, (n.x * d).rounded()), max(1, (n.y * d).rounded())) }

    /// Source pixels per layer unit. Photos step down by powers of two; text and shapes are drawn to fit.
    private func density(_ l: Layer, _ k: Double) -> Double {
        let want = max(1e-4, l.scale * k)
        if l.isImage {
            var f = 1.0
            while f < 16, 1 / (f * 2) >= want { f *= 2 }
            return 1 / f
        }
        let n = size(l.content), cap = 4096 / max(n.x, n.y, 1)
        return min(cap, pow(2, ceil(log2(want) * 2) / 2))
    }

    private func look(_ l: Layer, _ k: Double, live: Live?) -> CIImage {
        let d = density(l, k), key = l.lookKey, tag = Int(d * 4096)
        if live?.layer == l.id { return build(l, d, live: live) }
        if let hit = looks[l.id], hit.key == key, hit.detail == tag { return hit.image }
        let img = build(l, d, live: nil).insertingIntermediate(cache: true)
        if looks.count > 60 { looks = [:] }
        looks[l.id] = (key, tag, img)
        return img
    }

    private func build(_ l: Layer, _ level: Int, live: Live?) -> CIImage { build(l, 1 / Double(level), live: live) }

    private func build(_ l: Layer, _ d: Double, live: Live?) -> CIImage {
        let n = Self.pixels(size(l.content), d), rect = CGRect(x: 0, y: 0, width: n.x, height: n.y)
        func fit(_ i: CIImage) -> CIImage {
            let e = i.extent
            if e.isEmpty || e.isInfinite { return i }
            return i.transformed(by: CGAffineTransform(scaleX: rect.width / e.width, y: rect.height / e.height)).cropped(to: rect)
        }
        func stored(_ id: String) -> CIImage { store.ci(id, level: max(1, Int((1 / d).rounded()))).map(fit) ?? CIImage.empty() }

        var img: CIImage
        if let live, live.role == .pixels { img = fit(live.image) } else {
            switch l.content {
            case .image(let id, _): img = stored(id)
            case .text(let t): img = Raster.text(t, scale: d).map { fit(CIImage(cgImage: $0)) } ?? CIImage.empty()
            case .shape(let s): img = Raster.shape(s, scale: d).map { fit(CIImage(cgImage: $0)) } ?? CIImage.empty()
            }
        }
        if img.extent.isEmpty { return img }

        let recipe = ColorRecipe(l)
        if !recipe.isIdentity { img = color(img, recipe) }

        // While cutting out, show the whole photo with the removed part tinted.
        if let live, live.role == .mask {
            let tint = CIImage(color: CIColor(red: 1, green: 0.29, blue: 0.2, alpha: 0.55)).cropped(to: rect).over(img.ci("CIColorControls", ["inputSaturation": 0.2]))
            return img.masked(by: fit(live.image), over: tint)
        }
        if let m = l.mask { img = img.masked(by: stored(m), over: CIImage.empty()).cropped(to: rect) }

        img = finish(img, l)

        if let e = l.effect {
            let before = img
            var after = Effects.apply(e, to: img)
            let bends = ["Distort", "Blur"].contains(EffectInfo.find(e.id)?.group ?? "")
            if !bends { after = after.ci("CISourceInCompositing", ["inputBackgroundImage": before]) }
            if let live, live.role == .effectMask { after = after.masked(by: fit(live.image), over: before) }
            else if let m = l.effectMask { after = after.masked(by: stored(m), over: before) }
            img = after.cropped(to: rect)
        }
        return treat(img, l, rect)
    }

    func color(_ img: CIImage, _ r: ColorRecipe) -> CIImage {
        let data: Data
        if let hit = cubes[r] { data = hit } else {
            data = r.cube().withUnsafeBufferPointer { Data(buffer: $0) }
            if cubes.count > 60 { cubes = [:] }
            cubes[r] = data
        }
        return img.ci("CIColorCube", ["inputCubeDimension": 33, "inputCubeData": data])
    }

    /// Adjustments that look at neighbouring pixels, so they cannot live in the colour table.
    private func finish(_ src: CIImage, _ l: Layer) -> CIImage {
        var img = src
        let e = src.extent, U = max(e.width, e.height), a = l.adjust
        if a[.clarity] > 0 { img = img.clampedToExtent().ci("CIUnsharpMask", ["inputRadius": U * 0.015, "inputIntensity": a[.clarity] * 0.75]).cropped(to: e) }
        if a[.sharpen] > 0 { img = img.clampedToExtent().ci("CIUnsharpMask", ["inputRadius": max(0.8, U * 0.0007), "inputIntensity": a[.sharpen] * 1.6]).cropped(to: e) }
        let v = a[.vignette]
        if v != 0 {
            let r = hypot(e.width, e.height) / 2, c: CGFloat = v > 0 ? 0 : 1
            let shade = (ciFilter("CIRadialGradient", nil, [
                "inputCenter": CIVector(x: e.midX, y: e.midY), "inputRadius0": r * 0.42, "inputRadius1": r * 1.08,
                "inputColor0": CIColor(red: c, green: c, blue: c, alpha: 0), "inputColor1": CIColor(red: c, green: c, blue: c, alpha: abs(v) * 0.9)]) ?? CIImage.empty()).cropped(to: e)
            img = shade.ci("CISourceAtopCompositing", ["inputBackgroundImage": img])
        }
        if a[.grain] > 0 {
            let s = max(1, U / 1500), g = a[.grain] * 0.4
            let grey = greyNoise
                .ci("CIColorControls", ["inputContrast": g])
                .transformed(by: CGAffineTransform(scaleX: s, y: s)).cropped(to: e)
            img = grey.ci("CISourceInCompositing", ["inputBackgroundImage": img]).ci("CIOverlayBlendMode", ["inputBackgroundImage": img])
        }
        return img
    }

    /// Perspective, rounded corners, sticker outline and shadow.
    private func treat(_ src: CIImage, _ l: Layer, _ rect: CGRect) -> CIImage {
        var img = src
        let U = max(rect.width, rect.height)
        if l.radius > 0 {
            let r = l.radius * min(rect.width, rect.height) / 2
            let m = ciFilter("CIRoundedRectangleGenerator", nil, ["inputExtent": CIVector(cgRect: rect), "inputRadius": r, "inputColor": CIColor.white]) ?? img
            img = img.ci("CISourceInCompositing", ["inputBackgroundImage": m])
        }
        if l.tiltX != 0 || l.tiltY != 0 {
            let x = l.tiltX * 0.22, y = l.tiltY * 0.22, w = rect.width, h = rect.height
            let lft = h * max(0, x), rgt = h * max(0, -x), top = w * max(0, y), bot = w * max(0, -y)
            img = img.ci("CIPerspectiveTransform", [
                "inputTopLeft": CIVector(x: top, y: h - lft), "inputTopRight": CIVector(x: w - top, y: h - rgt),
                "inputBottomLeft": CIVector(x: bot, y: lft), "inputBottomRight": CIVector(x: w - bot, y: rgt)])
        }
        if l.outline > 0 {
            let r = (0.002 + l.outline * 0.03) * U
            let halo = img.ci("CIGaussianBlur", ["inputRadius": r]).silhouette(l.outlineColor, gain: 14, cut: 0.06)
            img = img.over(halo)
        }
        if l.shadow > 0 {
            let r = (0.006 + l.shadow * 0.03) * U
            var c = l.shadowColor; c.a = 0.25 + 0.5 * l.shadow
            let s = img.ci("CIGaussianBlur", ["inputRadius": r]).silhouette(c).transformed(by: CGAffineTransform(translationX: 0, y: -r * 0.9))
            img = img.over(s)
        }
        return img
    }

    private func blend(_ top: CIImage, _ m: BlendMode, _ bottom: CIImage) -> CIImage {
        let name: String
        switch m {
        case .normal: return top.over(bottom)
        case .multiply: name = "CIMultiplyBlendMode"
        case .screen: name = "CIScreenBlendMode"
        case .overlay: name = "CIOverlayBlendMode"
        case .softLight: name = "CISoftLightBlendMode"
        case .hardLight: name = "CIHardLightBlendMode"
        case .darken: name = "CIDarkenBlendMode"
        case .lighten: name = "CILightenBlendMode"
        case .colorDodge: name = "CIColorDodgeBlendMode"
        case .colorBurn: name = "CIColorBurnBlendMode"
        case .linearDodge: name = "CILinearDodgeBlendMode"
        case .difference: name = "CIDifferenceBlendMode"
        case .exclusion: name = "CIExclusionBlendMode"
        case .hue: name = "CIHueBlendMode"
        case .saturation: name = "CISaturationBlendMode"
        case .color: name = "CIColorBlendMode"
        case .luminosity: name = "CILuminosityBlendMode"
        }
        return top.ci(name, ["inputBackgroundImage": bottom])
    }

    private func frame(_ f: FrameStyle, _ rect: CGRect) -> CIImage {
        // Drawn once at a fixed size for previews, at full size for large exports.
        let side = max(rect.width, rect.height), target: CGFloat = side > 2600 ? min(side, 4096) : 2048
        let px = CGSize(width: (rect.width * target / side).rounded(), height: (rect.height * target / side).rounded())
        if frames?.0 != f || frames?.1 != px {
            guard let cg = Raster.frame(f, px) else { return CIImage.empty() }
            frames = (f, px, CIImage(cgImage: cg))
        }
        guard let img = frames?.2 else { return CIImage.empty() }
        return img.transformed(by: CGAffineTransform(scaleX: rect.width / img.extent.width, y: rect.height / img.extent.height))
    }

    // MARK: Output

    func export(_ doc: Document, scale: Double) -> CGImage? {
        let img = compose(doc, scale: scale)
        let r = CGRect(x: 0, y: 0, width: (doc.size.x * scale).rounded(), height: (doc.size.y * scale).rounded())
        return Self.context.createCGImage(img, from: r, format: .RGBA8, colorSpace: sRGB)
    }

    /// One layer on its own, at source resolution, trimmed to what is visible.
    func extract(_ layer: Layer) -> CGImage? {
        var l = layer; l.effectMask = layer.effectMask
        let img = build(l, 1.0, live: nil), e = img.extent.integral
        guard !e.isEmpty, !e.isInfinite, let cg = Self.context.createCGImage(img, from: e, format: .RGBA8, colorSpace: sRGB) else { return nil }
        let p = PixelBuffer(cg)
        guard let b = Selection.bounds(p) else { return nil }
        return cg.cropping(to: CGRect(x: b.x0, y: b.y0, width: b.width, height: b.height))
    }
}

/// Small previews for the filter and effect strips, made away from the main thread.
actor Thumbnailer {
    private let renderer: Renderer
    private var cache: [String: CGImage] = [:]
    init(store: ImageStore) { renderer = Renderer(store: store) }

    func image(_ layer: Layer, filter: String?, effect: String?) -> CGImage? {
        guard let src = layer.imageID else { return nil }
        let key = "\(src)|\(filter ?? "")|\(effect ?? "")"
        if let c = cache[key] { return c }
        var l = Layer(name: "", content: layer.content, center: .zero)
        l.filter = filter
        if let effect { l.effect = EffectSetting(id: effect) }
        let n = renderer.size(l.content), k = 160 / min(n.x, n.y)
        let ratio = max(n.x, n.y) / min(n.x, n.y) > 2.5 ? min(n.x, n.y) * 2.5 : max(n.x, n.y)
        l.center = Vec(n.x / 2, n.y / 2)
        var doc = Document(size: n, background: .clear, layers: [l])
        if ratio < max(n.x, n.y) { doc.crop(to: Geometry.centeredCrop(n, ratio: 1)) }
        guard let cg = renderer.export(doc, scale: min(1, k)) else { return nil }
        if cache.count > 200 { cache = [:] }
        cache[key] = cg
        return cg
    }
}

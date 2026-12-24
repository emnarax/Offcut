import CoreImage
import CoreGraphics

/// Runs a Core Image filter by name. Unknown names or inputs are ignored rather than crashing,
/// so an effect missing on some iOS version simply leaves the picture unchanged.
func ciFilter(_ name: String, _ input: CIImage?, _ params: [String: Any] = [:]) -> CIImage? {
    guard let f = CIFilter(name: name) else { return input }
    f.setDefaults()
    if let input { f.setValue(input, forKey: kCIInputImageKey) }
    let keys = Set(f.inputKeys)
    for (k, v) in params where keys.contains(k) { f.setValue(v, forKey: k) }
    return f.outputImage ?? input
}

extension CIImage {
    func ci(_ name: String, _ params: [String: Any] = [:]) -> CIImage { ciFilter(name, self, params) ?? self }
    func over(_ b: CIImage) -> CIImage { composited(over: b) }

    /// Row vectors of a colour matrix. Leave one out to keep that channel.
    func matrix(r: [CGFloat]? = nil, g: [CGFloat]? = nil, b: [CGFloat]? = nil, a: [CGFloat]? = nil, bias: [CGFloat]? = nil) -> CIImage {
        func v(_ x: [CGFloat]) -> CIVector { CIVector(x: x[0], y: x[1], z: x[2], w: x[3]) }
        return ci("CIColorMatrix", [
            "inputRVector": v(r ?? [1, 0, 0, 0]), "inputGVector": v(g ?? [0, 1, 0, 0]),
            "inputBVector": v(b ?? [0, 0, 1, 0]), "inputAVector": v(a ?? [0, 0, 0, 1]),
            "inputBiasVector": v(bias ?? [0, 0, 0, 0]),
        ])
    }
    func faded(_ k: Double) -> CIImage { k >= 1 ? self : matrix(a: [0, 0, 0, k]) }
    /// This image's shape filled with one colour. `gain` and `cut` harden a blurred edge.
    func silhouette(_ c: RGBA, gain: Double = 1, cut: Double = 0) -> CIImage {
        let z: [CGFloat] = [0, 0, 0, 0]
        let shape = matrix(r: z, g: z, b: z, a: [0, 0, 0, gain], bias: [0, 0, 0, -cut * gain]).ci("CIColorClamp")
        return shape.matrix(r: z, g: z, b: z, a: [0, 0, 0, c.a], bias: [c.r, c.g, c.b, 0])
    }
    func dissolved(to b: CIImage, _ t: Double) -> CIImage {
        t >= 1 ? b : (t <= 0 ? self : ci("CIDissolveTransition", ["inputTargetImage": b, "inputTime": t]))
    }
    /// Shows `self` where the mask is opaque and `other` elsewhere.
    func masked(by mask: CIImage, over other: CIImage) -> CIImage {
        ci("CIBlendWithAlphaMask", ["inputBackgroundImage": other, "inputMaskImage": mask])
    }
}

private func solid(_ c: RGBA) -> CIImage { CIImage(color: CIColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)) }

/// Endless opaque noise, one value per pixel.
/// The generator's colours are divided by its random alpha, which skews them bright, so only the
/// alpha is used: once for red and blue, and from another spot for green.
private let noise: CIImage = {
    let raw = ciFilter("CIRandomGenerator", nil) ?? CIImage.empty(), z: [CGFloat] = [0, 0, 0, 0], a: [CGFloat] = [0, 0, 0, 1]
    let one = raw.matrix(r: a, g: z, b: a, a: z, bias: [0, 0, 0, 1])
    let two = raw.transformed(by: CGAffineTransform(translationX: 83, y: 47)).matrix(r: z, g: a, b: z, a: z, bias: [0, 0, 0, 1])
    return one.ci("CIMaximumCompositing", ["inputBackgroundImage": two])
}()
let greyNoise: CIImage = {
    let a: [CGFloat] = [0, 0, 0, 1]
    return (ciFilter("CIRandomGenerator", nil) ?? CIImage.empty()).matrix(r: a, g: a, b: a, a: [0, 0, 0, 0], bias: a)
}()

private func gradient(_ a: CGPoint, _ b: CGPoint, _ ca: RGBA, _ cb: RGBA) -> CIImage {
    ciFilter("CISmoothLinearGradient", nil, [
        "inputPoint0": CIVector(cgPoint: a), "inputPoint1": CIVector(cgPoint: b),
        "inputColor0": CIColor(red: ca.r, green: ca.g, blue: ca.b, alpha: ca.a),
        "inputColor1": CIColor(red: cb.r, green: cb.g, blue: cb.b, alpha: cb.a)]) ?? CIImage.empty()
}

private func radial(_ c: CGPoint, _ r0: CGFloat, _ r1: CGFloat, _ ca: RGBA, _ cb: RGBA) -> CIImage {
    ciFilter("CIRadialGradient", nil, [
        "inputCenter": CIVector(cgPoint: c), "inputRadius0": r0, "inputRadius1": r1,
        "inputColor0": CIColor(red: ca.r, green: ca.g, blue: ca.b, alpha: ca.a),
        "inputColor1": CIColor(red: cb.r, green: cb.g, blue: cb.b, alpha: cb.a)]) ?? CIImage.empty()
}

enum Effects {
    /// Every size is a fraction of the picture, so a preview and a full-size export look the same.
    static func apply(_ e: EffectSetting, to img: CIImage) -> CIImage {
        let ext = img.extent
        guard ext.width > 1, ext.height > 1, !ext.isInfinite else { return img }
        let U = max(ext.width, ext.height), k = CGFloat(e.amount), d = CGFloat(e.detail)
        let ang = CGFloat(-e.angle)     // the UI's clockwise becomes Core Image's counterclockwise
        let c = CGPoint(x: ext.minX + e.center.x * ext.width, y: ext.maxY - e.center.y * ext.height)
        let cv = CIVector(cgPoint: c), mid = CIVector(x: ext.midX, y: ext.midY)
        let wide = img.clampedToExtent()
        let on = RGBA.white, off = RGBA.clear
        let out: CIImage

        switch e.id {
        // Blur
        case "blur": out = wide.ci("CIGaussianBlur", ["inputRadius": k * k * U * 0.05])
        case "lens": out = wide.ci("CIBokehBlur", ["inputRadius": k * U * 0.03, "inputRingAmount": d, "inputRingSize": 0.12, "inputSoftness": 0.6])
        case "motion": out = wide.ci("CIMotionBlur", ["inputRadius": k * U * 0.06, "inputAngle": ang])
        case "zoom": out = wide.ci("CIZoomBlur", ["inputCenter": cv, "inputAmount": k * U * 0.035])
        case "focus":
            let r = (0.08 + d * 0.5) * U
            let keep = radial(c, r * 0.6, r * 1.3, on, off).cropped(to: ext)
            out = img.masked(by: keep, over: wide.ci("CIGaussianBlur", ["inputRadius": k * U * 0.03]).cropped(to: ext))
        case "tilt":
            let n = CGPoint(x: -sin(ang), y: cos(ang)), a = (0.03 + d * 0.22) * U, b = a + U * 0.18
            func p(_ t: CGFloat) -> CGPoint { CGPoint(x: c.x + n.x * t, y: c.y + n.y * t) }
            let up = gradient(p(a), p(b), off, on), down = gradient(p(-a), p(-b), off, on)
            let blur = wide.ci("CIGaussianBlur", ["inputRadius": k * U * 0.02]).cropped(to: ext)
            out = blur.masked(by: up.over(down).cropped(to: ext), over: img)

        // Art
        case "comic": out = img.dissolved(to: wide.ci("CIComicEffect").cropped(to: ext), 0.35 + Double(k) * 0.65)
        case "sketch":
            let grey = img.ci("CIPhotoEffectMono")
            let soft = grey.ci("CIColorInvert").clampedToExtent().ci("CIGaussianBlur", ["inputRadius": (0.002 + k * 0.014) * U]).cropped(to: ext)
            out = soft.ci("CIColorDodgeBlendMode", ["inputBackgroundImage": grey]).ci("CIGammaAdjust", ["inputPower": 1.6])
        case "ink":
            out = wide.ci("CILineOverlay", ["inputNRNoiseLevel": 0.07, "inputNRSharpness": 0.7, "inputEdgeIntensity": 0.4 + k * 2.2,
                                            "inputThreshold": 0.02 + d * 0.3, "inputContrast": 50]).cropped(to: ext).over(solid(.white).cropped(to: ext))
        case "poster": out = img.ci("CIColorPosterize", ["inputLevels": (12 - k * 9.5).rounded()])
        case "paint":
            let r = max(1, (0.001 + k * 0.007) * U)
            let flat = wide.ci("CIMorphologyMaximum", ["inputRadius": r]).ci("CIMorphologyMinimum", ["inputRadius": r * 2])
                .ci("CIMorphologyMaximum", ["inputRadius": r]).ci("CIGaussianBlur", ["inputRadius": r * 0.35])
            out = flat.ci("CIUnsharpMask", ["inputRadius": r * 2, "inputIntensity": 0.4 + d * 1.6])
        case "pointillize": out = wide.ci("CIPointillize", ["inputRadius": max(1.5, (0.002 + k * 0.016) * U), "inputCenter": mid]).cropped(to: ext).over(img)
        case "crystal": out = wide.ci("CICrystallize", ["inputRadius": max(1.5, (0.003 + k * 0.035) * U), "inputCenter": mid])
        case "halftone": out = wide.ci("CIDotScreen", ["inputCenter": mid, "inputAngle": ang + 0.6, "inputWidth": max(2, (0.004 + k * 0.022) * U), "inputSharpness": 0.4 + d * 0.6])
        case "cmyk": out = wide.ci("CICMYKHalftone", ["inputCenter": mid, "inputAngle": ang, "inputWidth": max(2, (0.003 + k * 0.016) * U), "inputSharpness": 0.4 + d * 0.6, "inputGCR": 1.0, "inputUCR": 0.5])
        case "hatch": out = wide.ci("CIHatchedScreen", ["inputCenter": mid, "inputAngle": ang + 0.4, "inputWidth": max(2, (0.004 + k * 0.018) * U), "inputSharpness": 0.4 + d * 0.6])
        case "pixel": out = wide.ci("CIPixellate", ["inputCenter": mid, "inputScale": max(1, (0.003 + k * k * 0.07) * U)])
        case "hex": out = wide.ci("CIHexagonalPixellate", ["inputCenter": mid, "inputScale": max(1, (0.003 + k * k * 0.05) * U)])

        // Colour
        case "duotone":
            let toned = img.ci("CIColorControls", ["inputSaturation": 0, "inputContrast": 0.8 + d * 0.9])
                .ci("CIFalseColor", ["inputColor0": CIColor(cgColor: e.color.cg), "inputColor1": CIColor(cgColor: e.color2.cg)])
            out = img.dissolved(to: toned, Double(k) * 2)
        case "stencil":
            let bw = wide.ci("CIGaussianBlur", ["inputRadius": U * 0.0012]).cropped(to: ext).ci("CIPhotoEffectMono")
                .ci("CIColorThreshold", ["inputThreshold": 0.1 + k * 0.75])
            out = bw.ci("CIFalseColor", ["inputColor0": CIColor(cgColor: e.color.cg), "inputColor1": CIColor(cgColor: e.color2.cg)])
        case "popart":
            let pairs: [(UInt32, UInt32)] = [(0x2A2AA8, 0xFFD23F), (0xB3126B, 0x8AF0E0), (0x0B6B5C, 0xFF9AC2), (0xC4330F, 0xBFE8FF)]
            let small = img.ci("CIColorPosterize", ["inputLevels": (7 - k * 4).rounded()]).ci("CIPhotoEffectMono")
            var acc = CIImage.empty()
            for (i, p) in pairs.enumerated() {
                let a = RGBA(hex: p.0), b = RGBA(hex: p.1)
                let t = CGAffineTransform(translationX: -ext.minX, y: -ext.minY).concatenating(CGAffineTransform(scaleX: 0.5, y: 0.5))
                    .concatenating(CGAffineTransform(translationX: ext.minX + (i % 2 == 0 ? 0 : ext.width / 2), y: ext.minY + (i < 2 ? ext.height / 2 : 0)))
                acc = small.ci("CIFalseColor", ["inputColor0": CIColor(cgColor: a.cg), "inputColor1": CIColor(cgColor: b.cg)]).transformed(by: t).over(acc)
            }
            out = acc
        case "heat": out = img.dissolved(to: img.ci("CIThermal"), Double(k) * 2)
        case "xray": out = img.dissolved(to: img.ci("CIXRay"), Double(k) * 2)
        case "negative": out = img.dissolved(to: img.ci("CIColorInvert"), Double(k) * 2)
        case "splash": out = splash(e, img)

        // Distort
        case "bulge": out = wide.ci("CIBumpDistortion", ["inputCenter": cv, "inputRadius": (0.1 + d * 0.6) * U, "inputScale": k * 0.95])
        case "pinch": out = wide.ci("CIPinchDistortion", ["inputCenter": cv, "inputRadius": (0.05 + d * 0.45) * U, "inputScale": k * 0.9])
        case "twirl": out = wide.ci("CITwirlDistortion", ["inputCenter": cv, "inputRadius": (0.1 + d * 0.6) * U, "inputAngle": k * 6])
        case "vortex": out = wide.ci("CIVortexDistortion", ["inputCenter": cv, "inputRadius": (0.1 + d * 0.6) * U, "inputAngle": k * 200])
        case "glass":
            let s = (0.004 + d * 0.03) * U
            let tex = noise.samplingLinear().transformed(by: CGAffineTransform(scaleX: s, y: s)).ci("CIGaussianBlur", ["inputRadius": s * 1.1])
                .ci("CIColorControls", ["inputContrast": 2.6])
            out = wide.ci("CIDisplacementDistortion", ["inputDisplacementImage": tex.cropped(to: ext.insetBy(dx: -4, dy: -4)), "inputScale": k * U * 0.09])
        case "mirror":
            let x = ext.minX + ext.width * (0.25 + d * 0.5), side = img.cropped(to: CGRect(x: ext.minX, y: ext.minY, width: x - ext.minX, height: ext.height))
            let flip = CGAffineTransform(scaleX: -1, y: 1).concatenating(CGAffineTransform(translationX: 2 * x, y: 0))
            out = side.clampedToExtent().transformed(by: flip).cropped(to: CGRect(x: x, y: ext.minY, width: ext.maxX - x, height: ext.height)).over(side)
        case "kaleido": out = wide.ci("CIKaleidoscope", ["inputCount": Int(4 + k * 16), "inputCenter": cv, "inputAngle": ang])
        case "disperse":
            // Blocks to one side fetch their pixels from further back, more so the further out they are.
            let dir = CGPoint(x: cos(ang), y: sin(ang)), s = max(1, U * 0.008)
            let blocks = noise.samplingNearest().transformed(by: CGAffineTransform(scaleX: s, y: s))
                .matrix(r: [-dir.x * 0.5, 0, 0, 0], g: [-dir.y * 0.5, 0, 0, 0], b: [0, 0, 0, 0], bias: [0.5, 0.5, 0.5, 0])
            let half = abs(dir.x) * ext.width / 2 + abs(dir.y) * ext.height / 2, start = (d * 2 - 1) * half
            func p(_ t: CGFloat) -> CGPoint { CGPoint(x: ext.midX + dir.x * t, y: ext.midY + dir.y * t) }
            let ramp = gradient(p(start), p(half * 1.15), off, on)
            let field = blocks.cropped(to: ext).masked(by: ramp.cropped(to: ext), over: solid(RGBA(0.5, 0.5, 0.5)).cropped(to: ext))
            out = img.ci("CIDisplacementDistortion", ["inputDisplacementImage": field, "inputScale": k * U * 1.4])

        // Glitch
        case "rgb": out = split(img, dx: cos(ang) * k * U * 0.03, dy: sin(ang) * k * U * 0.03)
        case "slices": out = slices(img, height: (0.008 + d * 0.06) * U, shift: k * U * 0.35)
        case "vhs":
            let torn = slices(split(img, dx: k * U * 0.012, dy: 0), height: U * 0.012, shift: k * U * 0.045)
            out = lines(torn.ci("CIColorControls", ["inputSaturation": 1.25, "inputContrast": 0.94]), spacing: (0.002 + d * 0.006) * U, dark: 0.3)
        case "scan": out = lines(img, spacing: (0.002 + d * 0.012) * U, dark: Double(k))

        // Light
        case "bloom": out = wide.ci("CIBloom", ["inputRadius": (0.004 + d * 0.04) * U, "inputIntensity": k * 1.4])
        case "gloom": out = wide.ci("CIGloom", ["inputRadius": (0.004 + d * 0.04) * U, "inputIntensity": k * 1.4])
        case "dream":
            let soft = wide.ci("CIGaussianBlur", ["inputRadius": U * 0.012]).cropped(to: ext)
            out = soft.faded(Double(k)).ci("CIScreenBlendMode", ["inputBackgroundImage": img.ci("CIColorControls", ["inputBrightness": -0.08 * k, "inputContrast": 1.05])])
        case "spot":
            let r = (0.08 + d * 0.55) * U
            out = radial(c, r * 0.55, r * 1.35, .clear, RGBA(0, 0, 0, Double(k))).cropped(to: ext).over(img)
        case "edgeglow":
            let edges = wide.ci("CIEdges", ["inputIntensity": 2 + k * 12]).cropped(to: ext)
            out = edges.clampedToExtent().ci("CIBloom", ["inputRadius": U * 0.008, "inputIntensity": 1.0]).cropped(to: ext).matrix(a: [0, 0, 0, 0], bias: [0, 0, 0, 1])
        default: return img
        }
        return img.dissolved(to: out.cropped(to: ext), e.mix)
    }

    private static func split(_ img: CIImage, dx: CGFloat, dy: CGFloat) -> CIImage {
        let ext = img.extent, w = img.clampedToExtent(), z: [CGFloat] = [0, 0, 0, 0]
        let r = w.matrix(g: z, b: z).transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: ext)
        let g = w.matrix(r: z, b: z).cropped(to: ext)
        let b = w.matrix(r: z, g: z).transformed(by: CGAffineTransform(translationX: -dx, y: -dy)).cropped(to: ext)
        return r.ci("CIMaximumCompositing", ["inputBackgroundImage": g]).ci("CIMaximumCompositing", ["inputBackgroundImage": b])
    }

    private static func slices(_ img: CIImage, height: CGFloat, shift: CGFloat) -> CIImage {
        let ext = img.extent, h = max(1, height)
        let column = noise.cropped(to: CGRect(x: 11, y: 0, width: 1, height: ext.height / h + 2)).samplingNearest()
        let bars = column.transformed(by: CGAffineTransform(translationX: -11, y: 0)).transformed(by: CGAffineTransform(scaleX: ext.width + 2, y: h))
            .transformed(by: CGAffineTransform(translationX: ext.minX - 1, y: ext.minY))
        // Cubing the noise leaves most slices still and throws a few far out.
        let field = bars.matrix(r: [2, 0, 0, 0], g: [0, 0, 0, 0], b: [0, 0, 0, 0], bias: [-1, 0, 0, 0])
            .ci("CIColorPolynomial", ["inputRedCoefficients": CIVector(x: 0.5, y: 0, z: 0, w: 0.5),
                                      "inputGreenCoefficients": CIVector(x: 0.5, y: 0, z: 0, w: 0),
                                      "inputBlueCoefficients": CIVector(x: 0.5, y: 0, z: 0, w: 0)])
        return img.clampedToExtent().ci("CIDisplacementDistortion", ["inputDisplacementImage": field, "inputScale": shift]).cropped(to: ext)
    }

    private static func lines(_ img: CIImage, spacing: CGFloat, dark: Double) -> CIImage {
        let ext = img.extent, w = max(1, spacing)
        let bars = (ciFilter("CIStripesGenerator", nil, ["inputWidth": w, "inputSharpness": 0.6, "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: dark * 0.8),
                                                         "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0)]) ?? CIImage.empty())
            .transformed(by: CGAffineTransform(rotationAngle: .pi / 2)).cropped(to: ext)
        return bars.over(img)
    }

    /// Keeps one colour and drains the rest, through a colour cube.
    private static func splash(_ e: EffectSetting, _ img: CIImage) -> CIImage {
        let n = 25, keep = rgbToHSL(RGB(Float(e.color.r), Float(e.color.g), Float(e.color.b))).h, range = 12 + Float(e.detail) * 70, k = Float(e.amount)
        var cube = [Float](repeating: 1, count: n * n * n * 4), i = 0
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let c = RGB(Float(r), Float(g), Float(b)) / Float(n - 1), h = rgbToHSL(c)
            var d = abs(h.h - keep); d = min(d, 360 - d)
            let inside = (1 - smooth(range * 0.7, range * 1.1, d)) * smooth(0.05, 0.2, h.s)
            let o = mix(c, RGB(repeating: luma(c)), min(1, k * 2) * (1 - inside))
            cube[i] = o.x; cube[i + 1] = o.y; cube[i + 2] = o.z; i += 4
        } } }
        return img.ci("CIColorCube", ["inputCubeDimension": n, "inputCubeData": cube.withUnsafeBufferPointer { Data(buffer: $0) }])
    }
}

import SwiftUI
import UIKit

extension Vec {
    init(_ p: CGPoint) { self.init(Double(p.x), Double(p.y)) }
    init(_ s: CGSize) { self.init(Double(s.width), Double(s.height)) }
    var point: CGPoint { CGPoint(x: x, y: y) }
    var cgSize: CGSize { CGSize(width: x, height: y) }
}

extension Rect { var cg: CGRect { CGRect(x: x, y: y, width: w, height: h) } }

extension RGBA {
    var ui: UIColor { UIColor(red: r, green: g, blue: b, alpha: a) }
    var cg: CGColor { ui.cgColor }
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
    init(_ c: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(min(1, max(0, Double(r))), min(1, max(0, Double(g))), min(1, max(0, Double(b))), Double(a))
    }
}

extension Array where Element == PathStep {
    func cgPath(in r: CGRect) -> CGPath {
        let p = CGMutablePath()
        func at(_ v: Vec) -> CGPoint { CGPoint(x: r.minX + v.x * r.width, y: r.minY + v.y * r.height) }
        for s in self {
            switch s {
            case .move(let a): p.move(to: at(a))
            case .line(let a): p.addLine(to: at(a))
            case .curve(let a, let b, let c): p.addCurve(to: at(c), control1: at(a), control2: at(b))
            case .close: p.closeSubpath()
            }
        }
        return p
    }
}

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

extension PixelBuffer {
    private func context() -> CGContext? {
        CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: rowBytes,
                  space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
    convenience init(_ image: CGImage, width w: Int? = nil, height h: Int? = nil) {
        self.init(w ?? image.width, h ?? image.height)
        guard let c = context() else { return }
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    var cgImage: CGImage? { context()?.makeImage() }
}

enum Haptic {
    @MainActor static func tick() { UISelectionFeedbackGenerator().selectionChanged() }
    @MainActor static func done() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

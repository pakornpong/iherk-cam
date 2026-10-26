import CoreGraphics
import CoreImage
import SwiftUI

nonisolated enum AspectRatio: String, CaseIterable, Identifiable, Sendable {
    case fourThree, threeTwo, sixteenNine, square, anamorphic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fourThree: "4:3"
        case .threeTwo: "3:2"
        case .sixteenNine: "16:9"
        case .square: "1:1"
        case .anamorphic: "2.35:1"
        }
    }

    /// Long side / short side.
    var ratio: CGFloat {
        switch self {
        case .fourThree: 4.0 / 3.0
        case .threeTwo: 3.0 / 2.0
        case .sixteenNine: 16.0 / 9.0
        case .square: 1
        case .anamorphic: 2.35
        }
    }

    /// Width / height of the portrait viewfinder.
    var portraitAspect: CGFloat { 1 / ratio }

    /// Center-crops an image to this ratio, keeping the image's own orientation.
    func crop(_ image: CIImage) -> CIImage {
        let extent = image.extent
        let landscape = extent.width >= extent.height
        let target = landscape ? ratio : 1 / ratio
        var rect = extent
        if extent.width / extent.height > target {
            rect.size.width = (extent.height * target).rounded()
            rect.origin.x += ((extent.width - rect.width) / 2).rounded()
        } else {
            rect.size.height = (extent.width / target).rounded()
            rect.origin.y += ((extent.height - rect.height) / 2).rounded()
        }
        return image.cropped(to: rect)
            .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
    }
}

/// Composition overlays in the spirit of Aurea Cam.
enum CompositionGuide: String, CaseIterable, Identifiable {
    case none, thirds, phiGrid, goldenSpiral, goldenTriangle, dynamicSymmetry, diagonals, center, symmetryGrid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "Off"
        case .thirds: "Thirds"
        case .phiGrid: "Phi Grid"
        case .goldenSpiral: "Spiral"
        case .goldenTriangle: "Triangle"
        case .dynamicSymmetry: "Dynamic"
        case .diagonals: "Diagonal"
        case .center: "Center"
        case .symmetryGrid: "Grid"
        }
    }

    var symbol: String {
        switch self {
        case .none: "square.slash"
        case .thirds: "squareshape.split.3x3"
        case .phiGrid: "rectangle.split.3x3"
        case .goldenSpiral: "tornado"
        case .goldenTriangle: "triangle"
        case .dynamicSymmetry: "asterisk"
        case .diagonals: "xmark.square"
        case .center: "plus.square"
        case .symmetryGrid: "grid"
        }
    }

    /// Whether the flip buttons change anything for this guide.
    var isFlippable: Bool {
        self == .goldenSpiral || self == .goldenTriangle
    }

    func path(in rect: CGRect, flipH: Bool, flipV: Bool) -> Path {
        var path = Path()
        let w = rect.width, h = rect.height
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (flipH ? 1 - x : x) * w, y: rect.minY + (flipV ? 1 - y : y) * h)
        }
        func line(_ a: CGPoint, _ b: CGPoint) {
            path.move(to: a)
            path.addLine(to: b)
        }
        func vertical(_ x: CGFloat) { line(p(x, 0), p(x, 1)) }
        func horizontal(_ y: CGFloat) { line(p(0, y), p(1, y)) }

        switch self {
        case .none:
            break
        case .thirds:
            [1.0 / 3, 2.0 / 3].forEach { vertical($0); horizontal($0) }
        case .phiGrid:
            [0.382, 0.618].forEach { vertical($0); horizontal($0) }
        case .symmetryGrid:
            (1..<6).map { CGFloat($0) / 6 }.forEach { vertical($0); horizontal($0) }
        case .center:
            vertical(0.5)
            horizontal(0.5)
            let r = min(w, h) * 0.08
            path.addEllipse(in: CGRect(x: rect.midX - r, y: rect.midY - r, width: r * 2, height: r * 2))
        case .diagonals:
            line(p(0, 0), p(1, 1))
            line(p(1, 0), p(0, 1))
        case .goldenTriangle:
            let a = p(0, 1), b = p(1, 0)
            line(a, b)
            line(p(0, 0), Self.foot(of: p(0, 0), on: a, b))
            line(p(1, 1), Self.foot(of: p(1, 1), on: a, b))
        case .dynamicSymmetry:
            let corners = [p(0, 0), p(1, 0), p(1, 1), p(0, 1)]
            line(corners[0], corners[2])
            line(corners[1], corners[3])
            // Reciprocals: from each corner, perpendicular to the diagonal that misses it,
            // extended to the frame edge (overlay is clipped).
            for (i, corner) in corners.enumerated() {
                let diagonal = i.isMultiple(of: 2) ? (corners[1], corners[3]) : (corners[0], corners[2])
                let foot = Self.foot(of: corner, on: diagonal.0, diagonal.1)
                line(corner, CGPoint(x: corner.x + (foot.x - corner.x) * 4, y: corner.y + (foot.y - corner.y) * 4))
            }
        case .goldenSpiral:
            Self.addSpiral(to: &path, map: { u, v in
                // Unit spiral lives in a phi × 1 landscape box; transpose for portrait frames.
                let phi: CGFloat = 1.618_034
                return w >= h ? p(u / phi, v) : p(v, u / phi)
            })
        }
        return path
    }

    private static func foot(of point: CGPoint, on a: CGPoint, _ b: CGPoint) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        let t = ((point.x - a.x) * dx + (point.y - a.y) * dy) / (dx * dx + dy * dy)
        return CGPoint(x: a.x + t * dx, y: a.y + t * dy)
    }

    /// Fibonacci spiral built from successive golden squares, drawn in a φ×1 box.
    private static func addSpiral(to path: inout Path, map: (CGFloat, CGFloat) -> CGPoint) {
        var x: CGFloat = 0, y: CGFloat = 0, w: CGFloat = 1.618_034, h: CGFloat = 1
        var first = true
        func arc(center: (CGFloat, CGFloat), radius: CGFloat, from: CGFloat, to: CGFloat) {
            let steps = 24
            for i in 0...steps {
                let angle = (from + (to - from) * CGFloat(i) / CGFloat(steps)) * .pi / 180
                let pt = map(center.0 + cos(angle) * radius, center.1 + sin(angle) * radius)
                if first { path.move(to: pt); first = false } else { path.addLine(to: pt) }
            }
        }
        var dividers: [(CGPoint, CGPoint)] = []
        for i in 0..<10 {
            switch i % 4 {
            case 0:
                let s = h
                arc(center: (x + s, y + s), radius: s, from: 180, to: 270)
                dividers.append((map(x + s, y), map(x + s, y + h)))
                x += s; w -= s
            case 1:
                let s = w
                arc(center: (x, y + s), radius: s, from: 270, to: 360)
                dividers.append((map(x, y + s), map(x + w, y + s)))
                y += s; h -= s
            case 2:
                let s = h
                arc(center: (x + w - s, y), radius: s, from: 0, to: 90)
                dividers.append((map(x + w - s, y), map(x + w - s, y + h)))
                w -= s
            default:
                let s = w
                arc(center: (x + s, y + h - s), radius: s, from: 90, to: 180)
                dividers.append((map(x, y + h - s), map(x + w, y + h - s)))
                h -= s
            }
        }
        for (a, b) in dividers.prefix(6) {
            path.move(to: a)
            path.addLine(to: b)
        }
    }
}

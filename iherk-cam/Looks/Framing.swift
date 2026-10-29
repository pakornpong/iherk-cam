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
    /// Centre-crops to this ratio. `portrait` forces the output orientation; by default it follows the image.
    func crop(_ image: CIImage, portrait: Bool? = nil) -> CIImage {
        let extent = image.extent
        let landscape = portrait.map { !$0 } ?? (extent.width >= extent.height)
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

enum GuideCategory: String, CaseIterable, Identifiable {
    case grid, golden, lines, shapes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .grid: "GRID"
        case .golden: "GOLDEN"
        case .lines: "LINES"
        case .shapes: "SHAPES"
        }
    }

    var guides: [CompositionGuide] {
        switch self {
        case .grid: [.thirds, .verticalThirds, .horizontalThirds, .phiGrid, .symmetryGrid, .center, .splitScreen, .quadrant, .horizon]
        case .golden: [.goldenSpiral, .spiralSection, .goldenTriangle, .harmoniousTriangles, .dynamicSymmetry]
        case .lines: [.diagonalLine, .diagonals, .leadingDiagonal, .radiating, .radial, .vArrangement, .sideV, .invertedY, .lArrangement, .compoundCurve]
        case .shapes: [.pyramid, .diamond, .circular, .cross, .focalMass]
        }
    }
}

/// Composition overlays in the spirit of Aurea Cam.
enum CompositionGuide: String, CaseIterable, Identifiable {
    case none
    // Grids & lines that split the frame
    case thirds, verticalThirds, horizontalThirds, phiGrid, symmetryGrid, center, splitScreen, quadrant, horizon
    // Golden ratio / dynamic symmetry
    case goldenSpiral, spiralSection, goldenTriangle, harmoniousTriangles, dynamicSymmetry
    // Leading lines ("A Beginner's Guide to Composition", "Photography Composition")
    case diagonalLine, diagonals, leadingDiagonal, radiating, radial, vArrangement, sideV, invertedY, lArrangement, compoundCurve
    // Shapes
    case pyramid, diamond, circular, cross, focalMass

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "Off"
        case .thirds: "Thirds"
        case .phiGrid: "Phi Grid"
        case .goldenSpiral: "Spiral"
        case .spiralSection: "Spiral Sec."
        case .goldenTriangle: "Triangle"
        case .harmoniousTriangles: "Harmonious"
        case .dynamicSymmetry: "Dynamic"
        case .diagonals: "X"
        case .center: "Center"
        case .symmetryGrid: "Grid"
        case .verticalThirds: "V-Thirds"
        case .horizontalThirds: "H-Thirds"
        case .diagonalLine: "Diagonal"
        case .splitScreen: "Split"
        case .quadrant: "Quadrant"
        case .horizon: "Horizon"
        case .sideV: "Side V"
        case .invertedY: "Inverted Y"
        case .radiating: "Radiating"
        case .diamond: "Diamond"
        case .cross: "Cross"
        case .focalMass: "Focal Mass"
        case .vArrangement: "V"
        case .leadingDiagonal: "Lead Lines"
        case .radial: "Radial"
        case .lArrangement: "L"
        case .compoundCurve: "S-Curve"
        case .pyramid: "Pyramid"
        case .circular: "Circular"
        }
    }

    var symbol: String {
        switch self {
        case .none: "square.slash"
        case .thirds: "squareshape.split.3x3"
        case .phiGrid: "rectangle.split.3x3"
        case .goldenSpiral: "tornado"
        case .spiralSection: "square.split.bottomrightquarter"
        case .goldenTriangle: "triangle"
        case .harmoniousTriangles: "skew"
        case .dynamicSymmetry: "asterisk"
        case .diagonals: "xmark.square"
        case .center: "plus.square"
        case .symmetryGrid: "grid"
        case .verticalThirds: "rectangle.split.3x1"
        case .horizontalThirds: "line.3.horizontal"
        case .diagonalLine: "line.diagonal"
        case .splitScreen: "rectangle.split.2x1"
        case .quadrant: "rectangle.split.2x2"
        case .horizon: "minus"
        case .sideV: "chevron.right"
        case .invertedY: "arrow.triangle.merge"
        case .radiating: "sun.max"
        case .diamond: "diamond"
        case .cross: "cross"
        case .focalMass: "circle.dotted"
        case .vArrangement: "chevron.down"
        case .leadingDiagonal: "arrow.down.right"
        case .radial: "rays"
        case .lArrangement: "l.square"
        case .compoundCurve: "s.square"
        case .pyramid: "pyramid"
        case .circular: "circle"
        }
    }

    /// Whether the flip buttons change anything for this guide.
    var isFlippable: Bool {
        switch self {
        case .goldenSpiral, .spiralSection, .goldenTriangle, .harmoniousTriangles, .cross,
             .vArrangement, .leadingDiagonal, .lArrangement, .compoundCurve, .pyramid,
             .diagonalLine, .quadrant, .sideV, .invertedY: true
        default: false
        }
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
        case .goldenSpiral, .spiralSection:
            // Keep the true golden ratio (φ:1) so the arcs stay circular: fit the largest golden
            // rectangle inside the frame, centred, instead of stretching the spiral to the frame.
            let phi: CGFloat = 1.618_034
            let landscape = w >= h
            let boxW = landscape ? min(w, h * phi) : min(w, min(h, w * phi) / phi)
            let boxH = landscape ? boxW / phi : boxW * phi
            let ox = (w - boxW) / 2, oy = (h - boxH) / 2
            func q(_ x: CGFloat, _ y: CGFloat) -> CGPoint { p((ox + x * boxW) / w, (oy + y * boxH) / h) }
            Self.addSpiral(to: &path, arcs: self == .goldenSpiral, map: { u, v in
                // Unit spiral lives in a φ × 1 landscape box; transpose for portrait frames.
                landscape ? q(u / phi, v) : q(v, u / phi)
            })
            // Mark the golden rectangle's edges where they fall inside the frame.
            if boxW < w - 1 { line(q(0, 0), q(0, 1)); line(q(1, 0), q(1, 1)) }
            if boxH < h - 1 { line(q(0, 0), q(1, 0)); line(q(0, 1), q(1, 1)) }
        case .harmoniousTriangles:
            // One diagonal, plus a line from each remaining corner perpendicular to it, run to the far edge.
            let a = p(0, 0), b = p(1, 1)
            line(a, b)
            for corner in [p(0, 1), p(1, 0)] {
                let foot = Self.foot(of: corner, on: a, b)
                line(corner, CGPoint(x: corner.x + (foot.x - corner.x) * 4, y: corner.y + (foot.y - corner.y) * 4))
            }
        case .verticalThirds:
            [1.0 / 3, 2.0 / 3].forEach { vertical($0) }
        case .horizontalThirds:
            [1.0 / 3, 2.0 / 3].forEach { horizontal($0) }
        case .diagonalLine:
            line(p(0, 0), p(1, 1))
        case .splitScreen:
            vertical(0.5)
        case .quadrant:
            vertical(0.55)
            line(p(0, 0.5), p(0.55, 0.5))
        case .horizon:
            horizontal(0.5)
        case .sideV:
            line(p(0, 0), p(1, 0.5))
            line(p(0, 1), p(1, 0.5))
        case .invertedY:
            line(p(0, 0), p(0.5, 0.42))
            line(p(1, 0), p(0.5, 0.42))
            line(p(0.5, 0.42), p(0.5, 1))
        case .radiating:
            line(p(0, 0), p(1, 1))
            line(p(1, 0), p(0, 1))
            vertical(0.5)
            horizontal(0.5)
        case .diamond:
            path.move(to: p(0.5, 0.15))
            path.addLine(to: p(0.85, 0.5))
            path.addLine(to: p(0.5, 0.85))
            path.addLine(to: p(0.15, 0.5))
            path.closeSubpath()
        case .cross:
            line(p(0.4, 0.15), p(0.4, 1))
            line(p(0.15, 0.35), p(0.65, 0.35))
        case .focalMass:
            let rx = w * 0.22, ry = h * 0.12
            path.addEllipse(in: CGRect(x: rect.midX - rx, y: rect.midY - ry, width: rx * 2, height: ry * 2))
            let r = min(w, h) * 0.02
            path.addEllipse(in: CGRect(x: rect.midX - r, y: rect.midY - r, width: r * 2, height: r * 2))
        case .vArrangement:
            line(p(0.2, 0), p(0.5, 1))
            line(p(0.5, 1), p(0.8, 0))
        case .leadingDiagonal:
            line(p(0, 0), p(1, 0.82))
            line(p(0, 0), p(0.82, 1))
        case .radial:
            let r = min(w, h) * 0.38
            for i in 0..<4 {
                let angle = CGFloat(i) * .pi / 4
                let dx = cos(angle) * r, dy = sin(angle) * r
                line(CGPoint(x: rect.midX - dx, y: rect.midY - dy), CGPoint(x: rect.midX + dx, y: rect.midY + dy))
            }
        case .lArrangement:
            line(p(0.3, 0.15), p(0.3, 0.8))
            line(p(0.3, 0.8), p(0.88, 0.8))
        case .compoundCurve:
            path.move(to: p(0.72, 0.1))
            path.addCurve(to: p(0.5, 0.5), control1: p(0.15, 0.15), control2: p(0.2, 0.42))
            path.addCurve(to: p(0.3, 0.9), control1: p(0.8, 0.58), control2: p(0.85, 0.85))
        case .pyramid:
            path.move(to: p(0.5, 0.15))
            path.addLine(to: p(0.85, 0.85))
            path.addLine(to: p(0.15, 0.85))
            path.closeSubpath()
        case .circular:
            let r = min(w, h) * 0.32
            path.addEllipse(in: CGRect(x: rect.midX - r, y: rect.midY - r, width: r * 2, height: r * 2))
        }
        return path
    }

    private static func foot(of point: CGPoint, on a: CGPoint, _ b: CGPoint) -> CGPoint {
        let dx = b.x - a.x, dy = b.y - a.y
        let t = ((point.x - a.x) * dx + (point.y - a.y) * dy) / (dx * dx + dy * dy)
        return CGPoint(x: a.x + t * dx, y: a.y + t * dy)
    }

    /// Fibonacci spiral built from successive golden squares, drawn in a φ×1 box.
    private static func addSpiral(to path: inout Path, arcs: Bool = true, map: (CGFloat, CGFloat) -> CGPoint) {
        var x: CGFloat = 0, y: CGFloat = 0, w: CGFloat = 1.618_034, h: CGFloat = 1
        var first = true
        func arc(center: (CGFloat, CGFloat), radius: CGFloat, from: CGFloat, to: CGFloat) {
            guard arcs else { return }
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
        for (a, b) in dividers.prefix(arcs ? 6 : 8) {
            path.move(to: a)
            path.addLine(to: b)
        }
    }
}

import SwiftUI

struct GuideOverlay: View {
    let guide: CompositionGuide
    let flipH: Bool
    let flipV: Bool
    /// Same angle as the UI glyphs (multiple of 90°): the UI is portrait-locked, so the guide is
    /// drawn in the frame as the phone is actually held and rotated back onto the screen.
    var rotation: Double = 0

    var body: some View {
        Canvas { context, size in
            let quarterTurn = Int((rotation / 90).rounded()).isMultiple(of: 2) == false
            let frame = quarterTurn ? CGSize(width: size.height, height: size.width) : size
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: .degrees(rotation))
            let rect = CGRect(x: -frame.width / 2, y: -frame.height / 2, width: frame.width, height: frame.height)
            let path = guide.path(in: rect, flipH: flipH, flipV: flipV)
            context.stroke(path, with: .color(.black.opacity(0.35)), lineWidth: 2)
            context.stroke(path, with: .color(.white.opacity(0.85)), lineWidth: 0.8)
        }
        .clipped()
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.2), value: guide)
    }
}

struct HistogramView: View {
    let histogram: Histogram

    var body: some View {
        Canvas { context, size in
            func area(_ bins: [Float]) -> Path {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (i, value) in bins.enumerated() {
                    let x = size.width * CGFloat(i) / CGFloat(bins.count - 1)
                    path.addLine(to: CGPoint(x: x, y: size.height * (1 - CGFloat(value))))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                return path
            }
            context.blendMode = .plusLighter
            context.fill(area(histogram.red), with: .color(.red.opacity(0.55)))
            context.fill(area(histogram.green), with: .color(.green.opacity(0.55)))
            context.fill(area(histogram.blue), with: .color(.blue.opacity(0.6)))
            context.blendMode = .normal
            context.stroke(area(histogram.luma), with: .color(.white.opacity(0.9)), lineWidth: 1)
        }
        .frame(width: 112, height: 56)
        .padding(4)
        .background(.black.opacity(0.45), in: .rect(cornerRadius: 6))
        .allowsHitTesting(false)
    }
}

/// Horizon level: a split line that stays parallel to the real horizon and turns yellow when level.
/// The whole indicator follows the UI rotation (so the degree label reads upright); the line then
/// tilts by the remaining roll relative to that orientation.
struct LevelIndicator: View {
    let deviation: Double
    let roll: Double
    let uiRotation: Double

    private var isLevel: Bool { abs(deviation) < 1 }

    /// Line angle inside the rotated indicator, normalised to −180...180.
    private var tilt: Double {
        var t = -(roll + uiRotation)
        t = t.truncatingRemainder(dividingBy: 360)
        if t > 180 { t -= 360 } else if t < -180 { t += 360 }
        return t
    }

    var body: some View {
        let color: Color = isLevel ? .yellow : .white
        HStack(spacing: 0) {
            Capsule().frame(width: 44, height: 1.5)
            Circle().stroke(lineWidth: 1.5).frame(width: 10, height: 10).padding(.horizontal, 6)
            Capsule().frame(width: 44, height: 1.5)
        }
        .foregroundStyle(color)
        .rotationEffect(.degrees(isLevel ? 0 : tilt))
        .animation(.easeOut(duration: 0.1), value: tilt)
        .overlay(alignment: .top) {
            Text(String(format: "%.0f°", abs(deviation)))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(color)
                .offset(y: 14)
                .opacity(isLevel ? 0 : 1)
        }
        .rotationEffect(.degrees(uiRotation))
        .shadow(color: .black.opacity(0.5), radius: 1)
        .sensoryFeedback(.selection, trigger: isLevel) { _, new in new }
        .allowsHitTesting(false)
    }
}

struct FocusReticle: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .stroke(.yellow, lineWidth: 1.5)
            .frame(width: 70, height: 70)
            .allowsHitTesting(false)
    }
}

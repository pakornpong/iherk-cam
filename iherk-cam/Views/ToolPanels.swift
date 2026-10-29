import SwiftUI

struct GuidePanel: View {
    @Bindable var model: CameraViewModel

    var body: some View {
        VStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: 10) {
                        guideButton(.none)
                        ForEach(GuideCategory.allCases) { category in
                            Rectangle().fill(.white.opacity(0.15)).frame(width: 1, height: 40)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(category.title)
                                    .font(.system(size: 9, weight: .heavy))
                                    .tracking(1)
                                    .foregroundStyle(.white.opacity(category.guides.contains(model.guide) ? 0.9 : 0.45))
                                    .padding(.leading, 2)
                                HStack(spacing: 6) {
                                    ForEach(category.guides) { guideButton($0) }
                                }
                            }
                        }
                    }
                    .padding(.horizontal)
                }
                .onAppear { proxy.scrollTo(model.guide, anchor: .center) }
            }
            HStack(spacing: 18) {
                if model.guide.isFlippable {
                    PanelToggle(title: "Flip ↔", symbol: "trapezoid.and.line.vertical", isOn: $model.spiralFlipH)
                    PanelToggle(title: "Flip ↕", symbol: "trapezoid.and.line.horizontal", isOn: $model.spiralFlipV)
                }
                PanelToggle(title: "Level", symbol: "circle.and.line.horizontal", isOn: $model.showLevel)
            }
        }
    }

    private func guideButton(_ guide: CompositionGuide) -> some View {
        let selected = model.guide == guide
        return Button {
            model.guide = guide
        } label: {
            VStack(spacing: 3) {
                Image(systemName: guide.symbol).font(.system(size: 17))
                Text(guide.title).font(.system(size: 10)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(width: 62, height: 46)
            .foregroundStyle(selected ? .yellow : .white)
            .background(.white.opacity(selected ? 0.16 : 0.06), in: .rect(cornerRadius: 8))
        }
        .id(guide)
    }
}

struct LookPanel: View {
    @Bindable var model: CameraViewModel

    var body: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Look.allCases) { look in
                        Button {
                            model.look = look
                        } label: {
                            Text(look.title)
                                .font(.footnote.weight(.medium))
                                .padding(.horizontal, 14)
                                .frame(height: 34)
                                .foregroundStyle(model.look == look ? .black : .white)
                                .background(model.look == look ? Color.yellow : Color.white.opacity(0.1), in: .capsule)
                        }
                    }
                }
                .padding(.horizontal)
            }
            HStack {
                Text("Strength").font(.caption).foregroundStyle(.secondary)
                Slider(value: $model.lookIntensity, in: 0...1)
                    .tint(.yellow)
                    .disabled(model.look == .natural)
                Text("\(Int(model.lookIntensity * 100))").font(.caption.monospacedDigit()).frame(width: 30)
            }
            .padding(.horizontal)
        }
    }
}

struct ProPanel: View {
    @Bindable var model: CameraViewModel

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(ManualParam.allCases) { param in
                    let selected = model.manualParam == param
                    let manual = !model.isAuto(param)
                    Button {
                        model.manualParam = param
                    } label: {
                        VStack(spacing: 2) {
                            Text(param.label).font(.caption2.weight(.semibold))
                                .foregroundStyle(manual ? .yellow : .secondary)
                            Text(model.displayValue(param)).font(.caption.monospacedDigit())
                                .foregroundStyle(manual ? .yellow : .white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(.white.opacity(selected ? 0.16 : 0), in: .rect(cornerRadius: 8))
                    }
                }
            }
            .padding(.horizontal, 10)

            HStack(spacing: 10) {
                Button(model.isAuto(model.manualParam) ? "AUTO" : "A") {
                    model.setAuto(model.manualParam)
                }
                .font(.caption.weight(.bold))
                .frame(width: 48, height: 30)
                .foregroundStyle(model.isAuto(model.manualParam) ? .black : .yellow)
                .background(model.isAuto(model.manualParam) ? Color.yellow : .clear, in: .capsule)
                .overlay(Capsule().stroke(.yellow, lineWidth: 1))

                RulerDial(
                    value: Binding(
                        get: { model.dialValue(model.manualParam) },
                        set: { model.setDial(model.manualParam, to: $0) }
                    ),
                    tickCount: tickCount
                )
                .disabled((model.manualParam == .focus && !model.ranges.supportsManualFocus)
                    || (model.manualParam == .aperture && !model.hasVariableAperture))
            }
            .padding(.horizontal)
        }
    }
}

extension ProPanel {
    fileprivate var tickCount: Int {
        switch model.manualParam {
        case .shutter: model.availableShutterStops.count
        case .aperture: max(model.ranges.apertureStops.count, 2)
        default: 41
        }
    }
}

/// Horizontal scale you drag like a lens ring; the center line is the current value.
struct RulerDial: View {
    @Binding var value: Double
    var tickCount: Int
    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 12
            let span = CGFloat(max(tickCount - 1, 1)) * spacing
            Canvas { context, size in
                let originX = size.width / 2 - CGFloat(value) * span
                for i in 0..<tickCount {
                    let x = originX + CGFloat(i) * spacing
                    guard x > -2, x < size.width + 2 else { continue }
                    let major = i % 5 == 0 || tickCount < 20
                    let h: CGFloat = major ? 16 : 9
                    let fade = 1 - min(abs(x - size.width / 2) / (size.width / 2), 1) * 0.8
                    var tick = Path()
                    tick.move(to: CGPoint(x: x, y: size.height / 2 - h / 2))
                    tick.addLine(to: CGPoint(x: x, y: size.height / 2 + h / 2))
                    context.stroke(tick, with: .color(.white.opacity(fade)), lineWidth: 1)
                }
                var center = Path()
                center.move(to: CGPoint(x: size.width / 2, y: 2))
                center.addLine(to: CGPoint(x: size.width / 2, y: size.height - 2))
                context.stroke(center, with: .color(.yellow), lineWidth: 2)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { drag in
                        let start = dragStart ?? value
                        if dragStart == nil { dragStart = start }
                        value = (start - Double(drag.translation.width / span)).clamped(to: 0...1)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .frame(width: geo.size.width)
        }
        .frame(height: 36)
        .sensoryFeedback(.selection, trigger: (value * Double(tickCount - 1)).rounded())
    }
}

struct PanelToggle: View {
    let title: String
    var symbol: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium)).accessibilityLabel(title)
            } else {
                Text(title)
            }
        }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .foregroundStyle(isOn ? .black : .white)
            .background(isOn ? Color.yellow : Color.white.opacity(0.1), in: .capsule)
    }
}

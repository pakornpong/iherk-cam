import SwiftUI

/// Lightroom-style develop panel. Shown as a half-height sheet so the live preview stays visible.
struct GradeEditor: View {
    @Bindable var model: CameraViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = .light
    @State private var band: HSLBand = .red
    @State private var wheel: WheelKind = .shadows
    @State private var naming = false
    @State private var newName = ""

    enum Tab: String, CaseIterable, Identifiable {
        case light, color, mixer, grading, effects
        var id: String { rawValue }
        var title: String {
            switch self {
            case .light: "Light"
            case .color: "Color"
            case .mixer: "Mixer"
            case .grading: "Grading"
            case .effects: "Effects"
            }
        }
    }

    enum WheelKind: String, CaseIterable, Identifiable {
        case shadows, midtones, highlights, global
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var keyPath: WritableKeyPath<ColorGrade, GradeWheel> {
            switch self {
            case .shadows: \.shadowWheel
            case .midtones: \.midtoneWheel
            case .highlights: \.highlightWheel
            case .global: \.globalWheel
            }
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button("Reset") { model.grade = .identity }
                    .disabled(model.grade.isIdentity)
                Spacer()
                Text(model.activePreset?.name ?? "Color Grade").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.fontWeight(.semibold)
            }
            .padding(.horizontal)
            .padding(.top, 14)

            Picker("Section", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

            ScrollView {
                VStack(spacing: 14) {
                    switch tab {
                    case .light: lightSection
                    case .color: colorSection
                    case .mixer: mixerSection
                    case .grading: gradingSection
                    case .effects: effectsSection
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
            }

            presetBar
        }
        .tint(.yellow)
        .preferredColorScheme(.dark)
        .alert("Save Preset", isPresented: $naming) {
            TextField("Preset name", text: $newName)
            Button("Save") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                model.saveCurrentAsPreset(named: name.isEmpty ? "Preset \(model.presets.count + 1)" : name)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("เก็บ Look + Color Grade ปัจจุบันเป็น preset")
        }
    }

    // MARK: - Sections

    @ViewBuilder private var lightSection: some View {
        GradeSlider(title: "Exposure", value: $model.grade.exposure, range: -3...3, format: "%+.2f")
        GradeSlider(title: "Contrast", value: $model.grade.contrast)
        GradeSlider(title: "Highlights", value: $model.grade.highlights)
        GradeSlider(title: "Shadows", value: $model.grade.shadows)
        GradeSlider(title: "Whites", value: $model.grade.whites)
        GradeSlider(title: "Blacks", value: $model.grade.blacks)
    }

    @ViewBuilder private var colorSection: some View {
        GradeSlider(title: "Temp", value: $model.grade.temperature,
                    track: [Color(red: 0.3, green: 0.5, blue: 1), .white, Color(red: 1, green: 0.8, blue: 0.2)])
        GradeSlider(title: "Tint", value: $model.grade.tint,
                    track: [Color(red: 0.3, green: 0.9, blue: 0.3), .white, Color(red: 0.95, green: 0.3, blue: 0.9)])
        GradeSlider(title: "Vibrance", value: $model.grade.vibrance)
        GradeSlider(title: "Saturation", value: $model.grade.saturation)
    }

    @ViewBuilder private var mixerSection: some View {
        HStack(spacing: 0) {
            ForEach(HSLBand.allCases) { b in
                Button { band = b } label: {
                    Circle()
                        .fill(Color(hue: Double(b.hue) / 360, saturation: 0.85, brightness: 0.95))
                        .frame(width: 24, height: 24)
                        .overlay(Circle().stroke(.white, lineWidth: band == b ? 2.5 : 0).padding(-4))
                        .overlay(alignment: .bottom) {
                            if !model.grade[b].isZero {
                                Circle().fill(.yellow).frame(width: 5, height: 5).offset(y: 10)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
            }
        }
        Text(band.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        GradeSlider(title: "Hue", value: $model.grade[band].hue,
                    track: [Color(hue: Double((band.hue - 30 + 360).truncatingRemainder(dividingBy: 360)) / 360, saturation: 0.8, brightness: 0.9),
                            Color(hue: Double(band.hue) / 360, saturation: 0.8, brightness: 0.9),
                            Color(hue: Double((band.hue + 30).truncatingRemainder(dividingBy: 360)) / 360, saturation: 0.8, brightness: 0.9)])
        GradeSlider(title: "Saturation", value: $model.grade[band].saturation,
                    track: [.gray, Color(hue: Double(band.hue) / 360, saturation: 0.9, brightness: 0.9)])
        GradeSlider(title: "Luminance", value: $model.grade[band].luminance,
                    track: [.black, Color(hue: Double(band.hue) / 360, saturation: 0.7, brightness: 0.8), .white])
    }

    @ViewBuilder private var gradingSection: some View {
        Picker("Wheel", selection: $wheel) {
            ForEach(WheelKind.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        ColorWheel(wheel: wheelBinding)
            .frame(width: 170, height: 170)
            .padding(.vertical, 4)
        GradeSlider(title: "Luminance", value: wheelBinding.luminance)
        GradeSlider(title: "Blending", value: $model.grade.blending, range: 0...100, defaultValue: 50)
        GradeSlider(title: "Balance", value: $model.grade.balance)
    }

    @ViewBuilder private var effectsSection: some View {
        GradeSlider(title: "Clarity", value: $model.grade.clarity, range: 0...100)
        GradeSlider(title: "Vignette", value: $model.grade.vignette)
        GradeSlider(title: "Grain", value: $model.grade.grain, range: 0...100)
    }

    private var wheelBinding: Binding<GradeWheel> {
        let path = wheel.keyPath
        return Binding(get: { model.grade[keyPath: path] }, set: { model.grade[keyPath: path] = $0 })
    }

    // MARK: - Presets

    private var presetBar: some View {
        HStack(spacing: 10) {
            if let active = model.activePreset {
                Label(active.name, systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.yellow)
                    .lineLimit(1)
            } else if let id = presetBeingEdited {
                Button {
                    model.updatePreset(id)
                } label: {
                    Label("Update “\(id.name)”", systemImage: "arrow.triangle.2.circlepath")
                        .font(.footnote)
                        .lineLimit(1)
                }
            }
            Spacer()
            Button {
                newName = ""
                naming = true
            } label: {
                Label("Save Preset", systemImage: "plus.square.on.square")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .foregroundStyle(.black)
                    .background(.yellow, in: .capsule)
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 10)
    }

    /// The preset that was applied before the user started changing sliders.
    private var presetBeingEdited: GradePreset? { model.lastAppliedPreset }
}

/// Labelled slider with value readout; double-tap resets to the default.
struct GradeSlider: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = -100...100
    var defaultValue: Double = 0
    var format: String = "%+.0f"
    var track: [Color]? = nil

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text(title).font(.subheadline)
                Spacer()
                Text(value == defaultValue ? (defaultValue == 0 ? "0" : String(format: "%.0f", value)) : String(format: range.lowerBound < 0 ? format : "%.0f", value))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(value == defaultValue ? .secondary : Color.yellow)
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { value = defaultValue }

            Slider(value: $value, in: range)
                .background {
                    if let track {
                        Capsule()
                            .fill(LinearGradient(colors: track, startPoint: .leading, endPoint: .trailing))
                            .frame(height: 4)
                            .opacity(0.8)
                    }
                }
        }
        .sensoryFeedback(.selection, trigger: value == defaultValue)
    }
}

/// Hue/saturation wheel: angle = hue, distance from centre = saturation. Double-tap to reset.
struct ColorWheel: View {
    @Binding var wheel: GradeWheel

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            let radius = size / 2
            let centre = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let angle = wheel.hue * .pi / 180
            let r = wheel.saturation / 100 * radius
            let knob = CGPoint(x: centre.x + cos(angle) * r, y: centre.y + sin(angle) * r)

            ZStack {
                Circle()
                    .fill(AngularGradient(colors: (0...12).map { Color(hue: Double($0) / 12, saturation: 0.9, brightness: 0.9) },
                                          center: .center))
                Circle()
                    .fill(RadialGradient(colors: [Color(white: 0.5), Color(white: 0.5).opacity(0)], center: .center,
                                         startRadius: 0, endRadius: radius))
                Circle().stroke(.white.opacity(0.3), lineWidth: 1)
                Circle()
                    .fill(Color(hue: wheel.hue / 360, saturation: wheel.saturation / 100, brightness: 1))
                    .frame(width: 22, height: 22)
                    .overlay(Circle().stroke(.white, lineWidth: 2.5))
                    .shadow(radius: 2)
                    .position(knob)
            }
            .frame(width: size, height: size)
            .position(centre)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let dx = drag.location.x - centre.x, dy = drag.location.y - centre.y
                        var degrees = atan2(dy, dx) * 180 / .pi
                        if degrees < 0 { degrees += 360 }
                        wheel.hue = degrees.rounded()
                        wheel.saturation = (min(hypot(dx, dy) / radius, 1) * 100).rounded()
                    }
            )
            .onTapGesture(count: 2) { wheel.hue = 0; wheel.saturation = 0 }
        }
    }
}

import AVFoundation
import AVKit
import SwiftUI

struct ContentView: View {
    @State private var model = CameraViewModel()
    @State private var focusPoint: CGPoint?
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var remoteFocus: Bool
    @State private var showRetroBar = false
    @State private var showTether = false
    @State private var barFocusVisible = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            viewfinderArea
            controls
        }
        .background(.black)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .task { await model.start() }
        // Keep the screen awake while the camera is in front, like the system Camera app.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        // An iPad switching to receiver mode: release the camera.
        .onDisappear { model.suspend() }
        // Hardware shutter: volume buttons, Camera Control, AirPods, and Bluetooth
        // shutter remotes / grips (e.g. Fotorgear Retro Bar) that send volume keys.
        .onCameraCaptureEvent { event in
            if event.phase == .ended { model.hardwareShutterPressed() }
        }
        // Remotes that pair as a Bluetooth keyboard send Enter / Space instead.
        .focusable()
        .focusEffectDisabled()
        .focused($remoteFocus)
        .defaultFocus($remoteFocus, true)
        .onKeyPress(keys: [.return, .space, "k"], phases: .down) { _ in
            model.shutterPressed()
            return .handled
        }
        .onChange(of: scenePhase) { _, phase in
            UIApplication.shared.isIdleTimerDisabled = phase == .active
            if phase == .active { model.resume(); remoteFocus = true } else if phase == .background { model.suspend() }
        }
        .onChange(of: model.barFocusCue) {
            withAnimation(.spring(duration: 0.25)) { barFocusVisible = true }
            let cue = model.barFocusCue
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                if model.barFocusCue == cue { withAnimation { barFocusVisible = false } }
            }
        }
        .sheet(isPresented: $showRetroBar) { RetroBarSettings(bar: model.retroBar) }
        .sheet(isPresented: $showTether) { TetherSettings(tether: model.tether) }
        .alert("iHerk Cam", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.message ?? "")
        }
    }

    private var glyphRotation: Angle { .degrees(model.motion.uiRotation) }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 0) {
            barButton(flashSymbol, active: model.flash != .off) { model.cycleFlash() }
            barButton(model.timerSeconds == 0 ? "timer" : "\(model.timerSeconds).circle", active: model.timerSeconds > 0) {
                model.cycleTimer()
            }
            Button {
                model.raw.toggle()
            } label: {
                Text("RAW")
                    .font(.caption.weight(.heavy))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(lineWidth: 1.2))
                    .foregroundStyle(model.raw ? .yellow : .white.opacity(model.ranges.supportsRAW ? 1 : 0.3))
                    .rotationEffect(glyphRotation)
                    .frame(maxWidth: .infinity)
            }
            .disabled(!model.ranges.supportsRAW)

            Menu {
                Picker("Aspect", selection: $model.aspect) {
                    ForEach(AspectRatio.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Text(model.aspect.title)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .rotationEffect(glyphRotation)
                    .frame(maxWidth: .infinity)
            }
            barButton("scope", active: model.peaking) { model.peaking.toggle() }
            barButton("chart.bar.xaxis", active: model.showHistogram) { model.showHistogram.toggle() }
            barButton("camera.badge.ellipsis", active: model.retroBar.state == .connected) { showRetroBar = true }
            barButton("laptopcomputer", active: model.tether.isConnected) { showTether = true }
        }
        .frame(height: 44)
        .padding(.horizontal, 8)
        .animation(.spring(duration: 0.3), value: model.motion.uiRotation)
    }

    private var flashSymbol: String {
        switch model.flash {
        case .on: "bolt.fill"
        case .auto: "bolt.badge.automatic"
        default: "bolt.slash"
        }
    }

    private func barButton(_ symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(active ? .yellow : .white)
                .rotationEffect(glyphRotation)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    // MARK: - Viewfinder

    private var viewfinderArea: some View {
        ZStack {
            viewfinder
                .aspectRatio(model.aspect.portraitAspect, contentMode: .fit)
                .animation(.spring(duration: 0.35), value: model.aspect)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var viewfinder: some View {
        GeometryReader { geo in
            ZStack {
                if model.authorization == .denied || model.authorization == .restricted {
                    permissionPrompt
                } else {
                    CameraPreview(renderer: model.renderer)
                }

                GuideOverlay(guide: model.guide, flipH: model.spiralFlipH, flipV: model.spiralFlipV, rotation: model.motion.uiRotation)

                if model.showLevel {
                    LevelIndicator(deviation: model.motion.deviation, roll: model.motion.roll, uiRotation: model.motion.uiRotation)
                }

                if let focusPoint {
                    FocusReticle()
                        .position(focusPoint)
                        .transition(.scale(scale: 1.4).combined(with: .opacity))
                }

                if let countdown = model.countdown {
                    Text("\(countdown)")
                        .font(.system(size: 96, weight: .thin, design: .rounded))
                        .contentTransition(.numericText(countsDown: true))
                        .shadow(radius: 6)
                }

                if barFocusVisible {
                    FocusReticle().transition(.scale(scale: 1.4).combined(with: .opacity))
                }

                if let hud = model.hud {
                    Text(hud)
                        .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.55), in: .capsule)
                        .rotationEffect(glyphRotation)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }

                Color.black.opacity(model.shutterFlash ? 0.85 : 0).allowsHitTesting(false)
            }
            .overlay(alignment: .topLeading) {
                if model.showHistogram {
                    HistogramView(histogram: model.histogram).padding(8)
                }
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 6) {
                    if model.isDemo { badge("DEMO", color: .orange) }
                    if model.look != .natural { badge(model.look.title.uppercased(), color: .yellow) }
                    if model.raw { badge("RAW", color: .yellow) }
                    if model.tether.live.isStreaming { badge("● LIVE ON MAC", color: .red) }
                }
                .padding(8)
            }
            .overlay(alignment: .bottom) { lensPicker.padding(.bottom, 10) }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                focus(at: location, in: geo.size)
            }
        }
        .clipped()
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .foregroundStyle(.black)
            .background(color, in: .rect(cornerRadius: 4))
    }

    private var permissionPrompt: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.fill").font(.largeTitle)
            Text("อนุญาตให้ iHerk Cam ใช้กล้องใน Settings").font(.callout)
            Button("เปิด Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(.borderedProminent)
            .tint(.yellow)
            .foregroundStyle(.black)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.08))
    }

    @ViewBuilder private var lensPicker: some View {
        if model.currentLens?.position == .back {
            HStack(spacing: 6) {
                if model.hasAutoLens {
                    Button {
                        model.autoLens.toggle()
                    } label: {
                        Text(model.autoLens ? "AUTO" : "FIX")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(model.autoLens ? .black : .yellow)
                            .frame(width: 38, height: 22)
                            .background(model.autoLens ? Color.yellow : .black.opacity(0.5), in: .capsule)
                            .rotationEffect(glyphRotation)
                    }
                }
                if model.currentLens?.isVirtual == true {
                    let active = nearestPreset
                    ForEach(model.ranges.zoomPresets, id: \.self) { preset in
                        lensChip(preset == active ? CameraViewModel.formatZoom(model.zoom) : CameraViewModel.formatZoom(preset),
                                 selected: preset == active) { model.setZoom(preset) }
                    }
                } else {
                    ForEach(model.lenses.filter { $0.position == .back && !$0.isVirtual }) { lens in
                        let selected = lens == model.currentLens
                        lensChip(selected && abs(model.zoom - lens.base) > 0.05 ? CameraViewModel.formatZoom(model.zoom) : lens.label,
                                 selected: selected) { selected ? model.setZoom(lens.base) : model.select(lens) }
                    }
                }
            }
            .padding(4)
            .background(.black.opacity(0.25), in: .capsule)
            .animation(.spring(duration: 0.25), value: model.currentLens)
        }
    }

    /// The preset the current zoom falls in (largest preset ≤ zoom).
    private var nearestPreset: Double? {
        model.ranges.zoomPresets.last { $0 <= model.zoom + 0.05 } ?? model.ranges.zoomPresets.first
    }

    private func lensChip(_ text: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: selected ? 12 : 10, weight: .bold).monospacedDigit())
                .foregroundStyle(selected ? .yellow : .white)
                .frame(width: selected ? 38 : 30, height: selected ? 38 : 30)
                .background(.black.opacity(0.5), in: .circle)
                .rotationEffect(glyphRotation)
        }
    }

    private func focus(at location: CGPoint, in size: CGSize) {
        // The viewfinder shows a centered crop of a 3:4 frame; map back to the full frame.
        let frameAspect: CGFloat = 3.0 / 4.0
        var imageSize = size
        if size.width / size.height > frameAspect {
            imageSize.height = size.width / frameAspect
        } else {
            imageSize.width = size.height * frameAspect
        }
        let x = (location.x + (imageSize.width - size.width) / 2) / imageSize.width
        let y = (location.y + (imageSize.height - size.height) / 2) / imageSize.height
        model.tapToFocus(at: CGPoint(x: x, y: y))

        withAnimation(.spring(duration: 0.25)) { focusPoint = location }
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if focusPoint == location { withAnimation { focusPoint = nil } }
        }
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(spacing: 12) {
            Group {
                switch model.panel {
                case .guides: GuidePanel(model: model)
                case .looks: LookPanel(model: model)
                case .pro: ProPanel(model: model)
                case nil: EmptyView()
                }
            }
            .frame(height: 96)
            .transition(.opacity)

            HStack(spacing: 24) {
                ForEach(ToolPanel.allCases) { panel in
                    Button(panel.title.uppercased()) {
                        withAnimation(.easeInOut(duration: 0.2)) { model.panel = panel }
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(model.panel == panel ? .yellow : .white.opacity(0.7))
                }
            }

            HStack {
                thumbnailButton
                Spacer()
                shutterButton
                Spacer()
                flipButton
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 8)
        }
        .padding(.top, 10)
    }

    private var thumbnailButton: some View {
        Button { model.openPhotos() } label: {
            Group {
                if let thumbnail = model.thumbnail {
                    Image(uiImage: thumbnail).resizable().scaledToFill()
                } else {
                    Color.white.opacity(0.12)
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(.rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.4), lineWidth: 1))
            .rotationEffect(glyphRotation)
        }
    }

    private var shutterButton: some View {
        Button { model.shutterPressed() } label: {
            ZStack {
                Circle().stroke(.white, lineWidth: 4).frame(width: 76, height: 76)
                Circle()
                    .fill(model.countdown != nil ? Color.red : .white)
                    .frame(width: 62, height: 62)
                    .scaleEffect(model.isCapturing ? 0.85 : 1)
                if model.isCapturing { ProgressView().tint(.black) }
            }
            .animation(.spring(duration: 0.2), value: model.isCapturing)
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: model.isCapturing) { _, new in new }
    }

    private var flipButton: some View {
        Button {
            model.flipCamera()
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 20))
                .frame(width: 48, height: 48)
                .background(.white.opacity(0.12), in: .circle)
                .rotationEffect(glyphRotation)
        }
        .disabled(!model.lenses.contains { $0.position == .front })
    }
}

#Preview {
    ContentView()
}

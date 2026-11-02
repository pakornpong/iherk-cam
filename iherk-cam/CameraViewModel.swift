import AVFoundation
import Observation
import SwiftUI
import Synchronization

enum ToolPanel: String, CaseIterable, Identifiable {
    case guides, looks, pro

    var id: String { rawValue }

    var title: String {
        switch self {
        case .guides: "Guides"
        case .looks: "Looks"
        case .pro: "Pro"
        }
    }
}

enum ManualParam: String, CaseIterable, Identifiable {
    case ev, aperture, shutter, iso, focus, whiteBalance

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ev: "EV"
        case .aperture: "A"
        case .shutter: "S"
        case .iso: "ISO"
        case .focus: "F"
        case .whiteBalance: "WB"
        }
    }
}

@Observable final class CameraViewModel {
    // Composition (Aurea-style)
    var guide: CompositionGuide = .thirds
    var spiralFlipH = false
    var spiralFlipV = false
    var aspect: AspectRatio = .fourThree
    var showLevel = true

    // Look & assist (FotorGear-style)
    var look: Look = .natural { didSet { pushRenderSettings() } }
    var lookIntensity: Double = 1 { didSet { pushRenderSettings() } }
    var peaking = false { didSet { pushRenderSettings() } }
    /// Lightroom-style develop settings applied on top of the look (preview + saved photo).
    var grade = ColorGrade() { didSet { pushRenderSettings() } }
    private(set) var presets: [GradePreset] = PresetStore.load()
    /// The preset last applied or saved, while its settings are unchanged.
    var activePreset: GradePreset? {
        presets.first { $0.id == activePresetID && $0.grade == grade && $0.look == look && $0.lookIntensity == lookIntensity }
    }
    /// The preset last applied, once its settings have been changed (offer "Update").
    var lastAppliedPreset: GradePreset? {
        activePreset == nil ? presets.first { $0.id == activePresetID } : nil
    }
    private var activePresetID: UUID?
    var showHistogram = true
    var raw = false
    var flash: AVCaptureDevice.FlashMode = .off
    var timerSeconds = 0

    // Manual controls
    var panel: ToolPanel? = .guides
    var manualParam: ManualParam = .shutter
    private(set) var manual = ManualSettings()
    private(set) var readout = ExposureReadout()
    private(set) var ranges = DeviceRanges()

    // Camera state
    private(set) var histogram = Histogram()
    private(set) var lenses: [Lens] = []
    private(set) var currentLens: Lens?
    private(set) var isDemo = false
    private(set) var authorization: AVAuthorizationStatus = .notDetermined
    private(set) var countdown: Int?
    private(set) var isCapturing = false
    private(set) var shutterFlash = false
    private(set) var thumbnail: UIImage?
    private(set) var zoom: Double = 1
    /// Auto = iPhone switches lenses while zooming (0.5× → 1× → tele). Off = fixed lens.
    var autoLens: Bool = UserDefaults.standard.object(forKey: "autoLens") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(autoLens, forKey: "autoLens")
            if let target = backLens { select(target) }
        }
    }
    /// Short-lived readout shown while a Retro Bar dial is turned ("EV +0.7", "2.4×", "Film").
    private(set) var hud: String?
    /// Bumped on a Retro Bar half-press so the view can flash a centre focus reticle.
    private(set) var barFocusCue = 0
    var message: String?

    @ObservationIgnored let renderer = PreviewRenderer()
    @ObservationIgnored let motion = MotionMonitor()
    @ObservationIgnored private let service = CameraService()
    @ObservationIgnored private var started = false
    @ObservationIgnored let retroBar = RetroBar()
    @ObservationIgnored let tether = TetherClient()
    @ObservationIgnored private var lastBarShutter = Date.distantPast
    @ObservationIgnored private var hudTask: Task<Void, Never>?

    static let shutterStops: [Double] = [
        1.0 / 8000, 1.0 / 4000, 1.0 / 2000, 1.0 / 1000, 1.0 / 500, 1.0 / 250, 1.0 / 125,
        1.0 / 60, 1.0 / 30, 1.0 / 15, 1.0 / 8, 1.0 / 4, 1.0 / 2, 1,
    ]

    var availableShutterStops: [Double] {
        let stops = Self.shutterStops.filter { ranges.shutter.contains($0) }
        return stops.isEmpty ? Self.shutterStops : stops
    }

    func start() async {
        guard !started else { return }
        started = true
        connectLiveView()

        authorization = AVCaptureDevice.authorizationStatus(for: .video)
        if authorization == .notDetermined {
            authorization = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
        }

        let renderer = renderer
        service.onFrame = { renderer.push($0) }
        service.onHistogram = { [weak self] histogram in
            Task { @MainActor in self?.histogram = histogram }
        }
        service.onReadout = { [weak self] readout in
            Task { @MainActor in self?.readout = readout }
        }
        service.onConfigured = { [weak self] lenses, lens, ranges, isDemo in
            Task { @MainActor in
                guard let self else { return }
                self.lenses = lenses
                self.currentLens = lens
                self.ranges = ranges
                self.zoom = (lens?.isVirtual ?? false) ? 1 : (lens?.base ?? 1)
                self.isDemo = isDemo
                if !ranges.supportsRAW { self.raw = false }
                self.service.apply(self.manual)
            }
        }
        // Without permission the service still falls back to the demo feed if no device is usable.
        if authorization == .authorized || AVCaptureDevice.default(for: .video) == nil {
            service.start(autoLens: autoLens)
        }
        motion.start()
        pushRenderSettings()

        retroBar.onEvent = { [weak self] event in self?.handle(event) }
        retroBar.start()
    }

    /// Wires the Mac Live window to the viewfinder and lets the Mac press the shutter.
    private func connectLiveView() {
        let renderer = renderer
        tether.live.snapshot = { [weak self] in
            guard let self, let (frame, settings) = renderer.currentFrame() else { return nil }
            return LiveSnapshot(image: frame, settings: settings, rotation: self.motion.uiRotation,
                                aspect: self.aspect, info: self.liveInfo)
        }
        tether.live.onShutter = { [weak self] in self?.shutterPressed() }
    }

    private var liveInfo: String {
        let shutter = manual.shutter ?? readout.shutter
        let speed = shutter >= 1 ? String(format: "%.1fs", shutter) : "1/\(Int((1 / shutter).rounded()))"
        var parts = [speed, "ISO \(Int(manual.iso ?? readout.iso))"]
        if manual.bias != 0 { parts.append(String(format: "EV %+.1f", manual.bias)) }
        parts.append(String(format: "%.1f×", zoom))
        parts.append(aspect.title)
        if look != .natural { parts.append(look.title) }
        if raw { parts.append("RAW") }
        if timerSeconds > 0 { parts.append("⏱\(timerSeconds)s") }
        return parts.joined(separator: "  ·  ")
    }

    func resume() {
        tether.resume()
        guard started, authorization == .authorized else { return }
        service.start(autoLens: autoLens)
        motion.start()
    }

    func suspend() {
        service.stop()
        motion.stop()
    }

    private func pushRenderSettings() {
        renderer.update(.init(look: look, intensity: lookIntensity, grade: grade, peaking: peaking))
    }

    // MARK: - Lens

    func select(_ lens: Lens) {
        guard lens != currentLens else { return }
        currentLens = lens
        manual.focus = nil
        zoom = lens.isVirtual ? 1 : lens.base
        service.switchLens(lens)
    }

    var hasAutoLens: Bool { lenses.contains { $0.isVirtual } }

    /// The back camera to use for the current lens mode.
    var backLens: Lens? {
        if autoLens, let virtual = lenses.first(where: { $0.isVirtual }) { return virtual }
        return lenses.first { $0.label == "1×" } ?? lenses.first { $0.position == .back && !$0.isVirtual }
    }

    func flipCamera() {
        let target = currentLens?.position == .front ? backLens : lenses.first { $0.position == .front }
        if let target { select(target) }
    }

    func setZoom(_ value: Double) {
        let lower = currentLens?.isVirtual == true ? ranges.minZoom : (currentLens?.base ?? 1)
        let upper = currentLens?.isVirtual == true ? ranges.maxZoom : (currentLens?.base ?? 1) * 10
        zoom = value.clamped(to: lower...max(upper, lower))
        service.setZoom(zoom)
    }

    // MARK: - Manual

    func isAuto(_ param: ManualParam) -> Bool {
        switch param {
        case .ev: manual.bias == 0
        case .aperture: manual.aperture == nil
        case .shutter: manual.shutter == nil
        case .iso: manual.iso == nil
        case .focus: manual.focus == nil
        case .whiteBalance: manual.temperature == nil
        }
    }

    func setAuto(_ param: ManualParam) {
        switch param {
        case .ev: manual.bias = 0
        case .aperture: manual.aperture = nil
        case .shutter: manual.shutter = nil
        case .iso: manual.iso = nil
        case .focus: manual.focus = nil
        case .whiteBalance: manual.temperature = nil
        }
        service.apply(manual)
    }

    func resetAllManual() {
        manual = ManualSettings()
        service.apply(manual)
    }

    /// Dial position (0...1) for the parameter: manual value if set, otherwise the live auto reading.
    func dialValue(_ param: ManualParam) -> Double {
        switch param {
        case .ev:
            return Double((manual.bias - ranges.bias.lowerBound) / (ranges.bias.upperBound - ranges.bias.lowerBound))
        case .aperture:
            let stops = ranges.apertureStops
            guard stops.count > 1 else { return 0 }
            return Double(nearestApertureIndex) / Double(stops.count - 1)
        case .shutter:
            let stops = availableShutterStops
            let seconds = manual.shutter ?? readout.shutter
            let index = stops.indices.min { abs(log2(stops[$0] / seconds)) < abs(log2(stops[$1] / seconds)) } ?? 0
            return stops.count > 1 ? Double(index) / Double(stops.count - 1) : 0
        case .iso:
            let iso = Double(manual.iso ?? readout.iso)
            let lo = log2(Double(ranges.iso.lowerBound)), hi = log2(Double(ranges.iso.upperBound))
            return (log2(iso) - lo) / max(hi - lo, 0.001)
        case .focus:
            return Double(manual.focus ?? readout.lensPosition)
        case .whiteBalance:
            return (Double(manual.temperature ?? readout.temperature) - 2500) / 6500
        }
    }

    func setDial(_ param: ManualParam, to value: Double) {
        let v = value.clamped(to: 0...1)
        switch param {
        case .ev:
            let raw = ranges.bias.lowerBound + Float(v) * (ranges.bias.upperBound - ranges.bias.lowerBound)
            manual.bias = (raw * 10).rounded() / 10
        case .aperture:
            let stops = ranges.apertureStops
            guard stops.count > 1 else { return }
            manual.aperture = stops[Int((v * Double(stops.count - 1)).rounded())]
        case .shutter:
            let stops = availableShutterStops
            manual.shutter = stops[Int((v * Double(stops.count - 1)).rounded())]
        case .iso:
            let lo = log2(Double(ranges.iso.lowerBound)), hi = log2(Double(ranges.iso.upperBound))
            manual.iso = Float(pow(2, lo + v * (hi - lo))).rounded()
        case .focus:
            guard ranges.supportsManualFocus else { return }
            manual.focus = Float((v * 100).rounded() / 100)
        case .whiteBalance:
            manual.temperature = Float((2500 + v * 6500) / 50).rounded() * 50
        }
        service.apply(manual)
    }

    func displayValue(_ param: ManualParam) -> String {
        switch param {
        case .ev:
            return manual.bias == 0 ? "±0" : String(format: "%+.1f", manual.bias)
        case .aperture:
            return String(format: "f/%.1f", manual.aperture ?? readout.aperture)
        case .shutter:
            return Self.formatShutter(manual.shutter ?? readout.shutter)
        case .iso:
            return "\(Int((manual.iso ?? readout.iso).rounded()))"
        case .focus:
            return String(format: "%.2f", manual.focus ?? readout.lensPosition)
        case .whiteBalance:
            return "\(Int((manual.temperature ?? readout.temperature) / 50) * 50)K"
        }
    }

    var hasVariableAperture: Bool { ranges.apertureStops.count > 1 }

    private var nearestApertureIndex: Int {
        let stops = ranges.apertureStops
        let current = manual.aperture ?? readout.aperture
        return stops.indices.min { abs(stops[$0] - current) < abs(stops[$1] - current) } ?? 0
    }

    static func formatZoom(_ zoom: Double) -> String {
        let v = (zoom * 10).rounded() / 10
        let text = v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v)
        return (text.hasPrefix("0.") ? String(text.dropFirst()) : text) + "×"
    }

    static func formatShutter(_ seconds: Double) -> String {
        if seconds >= 0.5 { return String(format: "%.1f\"", seconds) }
        return "1/\(Int((1 / seconds).rounded()))"
    }

    // MARK: - Presets

    func applyPreset(_ preset: GradePreset) {
        look = preset.look
        lookIntensity = preset.lookIntensity
        grade = preset.grade
        activePresetID = preset.id
    }

    func saveCurrentAsPreset(named name: String) {
        let preset = GradePreset(name: name, look: look, lookIntensity: lookIntensity, grade: grade)
        presets.append(preset)
        activePresetID = preset.id
        PresetStore.save(presets)
    }

    /// Overwrites a preset with the current look + grade.
    func updatePreset(_ preset: GradePreset) {
        guard let i = presets.firstIndex(where: { $0.id == preset.id }) else { return }
        presets[i].look = look
        presets[i].lookIntensity = lookIntensity
        presets[i].grade = grade
        activePresetID = preset.id
        PresetStore.save(presets)
    }

    func renamePreset(_ preset: GradePreset, to name: String) {
        guard let i = presets.firstIndex(where: { $0.id == preset.id }) else { return }
        presets[i].name = name
        PresetStore.save(presets)
    }

    func deletePreset(_ preset: GradePreset) {
        presets.removeAll { $0.id == preset.id }
        PresetStore.save(presets)
    }

    // MARK: - Retro Bar

    /// Volume-key / Camera Control press from `onCameraCaptureEvent`.
    /// On the Retro Bar this is the shutter's full press (stage 2).
    func hardwareShutterPressed() {
        print("[RetroBar] full press (volume key)")
        // One-stage mode already fired on the half-press; swallow the volume key that follows it.
        if retroBar.shutterMode == .shutter, Date().timeIntervalSince(lastBarShutter) < 1.5 { return }
        shutterPressed()
    }

    private func handle(_ event: RetroBarEvent) {
        switch event {
        case .halfPress:
            lastBarShutter = Date()
            switch retroBar.shutterMode {
            case .shutter:
                shutterPressed()
            case .focusShutter:
                tapToFocus(at: CGPoint(x: 0.5, y: 0.5))
                barFocusCue += 1
            }
        case let .rotate(control, step):
            apply(retroBar.function(for: control), step: step)
        }
    }

    private func apply(_ function: RetroBarFunction, step: Int) {
        switch function {
        case .none:
            return
        case .zoom:
            var next = (zoom * pow(1.1, Double(step)) * 10).rounded() / 10
            if next == zoom { next += Double(step) * 0.1 }
            // Pause on each lens's native focal length (0.5×, 1×, 2×, 4×…) instead of skipping past it.
            for preset in ranges.zoomPresets where (zoom - preset) * (next - preset) < 0 { next = preset }
            setZoom(next)
            showHUD(Self.formatZoom(zoom))
        case .ev:
            manual.bias = (((manual.bias * 10).rounded() + Float(step)) / 10).clamped(to: ranges.bias)
            service.apply(manual)
            showHUD("EV " + displayValue(.ev))
        case .aperture:
            guard hasVariableAperture else { showHUD("f/" + String(format: "%.1f", readout.aperture) + " (fixed)"); return }
            let stops = ranges.apertureStops
            manual.aperture = stops[(nearestApertureIndex + step).clamped(to: 0...(stops.count - 1))]
            service.apply(manual)
            showHUD(displayValue(.aperture))
        case .shutterSpeed:
            let stops = availableShutterStops
            let current = manual.shutter ?? readout.shutter
            let index = stops.indices.min { abs(log2(stops[$0] / current)) < abs(log2(stops[$1] / current)) } ?? 0
            // Turning right = faster shutter.
            manual.shutter = stops[(index - step).clamped(to: 0...(stops.count - 1))]
            service.apply(manual)
            showHUD("S " + displayValue(.shutter))
        case .iso:
            let iso = Double(manual.iso ?? readout.iso) * pow(2, Double(step) / 3)
            manual.iso = Float(iso).clamped(to: ranges.iso).rounded()
            service.apply(manual)
            showHUD("ISO " + displayValue(.iso))
        case .focus:
            guard ranges.supportsManualFocus else { return }
            manual.focus = ((manual.focus ?? readout.lensPosition) + Float(step) * 0.02).clamped(to: 0...1)
            service.apply(manual)
            showHUD("F " + displayValue(.focus))
        case .whiteBalance:
            manual.temperature = ((manual.temperature ?? readout.temperature) + Float(step) * 100).clamped(to: 2500...9000)
            service.apply(manual)
            showHUD("WB " + displayValue(.whiteBalance))
        case .filter:
            let all = Look.allCases
            let index = all.firstIndex(of: look) ?? 0
            look = all[(index + step + all.count) % all.count]
            showHUD(look.title)
        case .aspect:
            let all = AspectRatio.allCases
            let index = all.firstIndex(of: aspect) ?? 0
            aspect = all[(index + step + all.count) % all.count]
            showHUD(aspect.title)
        }
    }

    private func showHUD(_ text: String) {
        hud = text
        hudTask?.cancel()
        hudTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { hud = nil }
        }
    }

    // MARK: - Focus

    func tapToFocus(at point: CGPoint) {
        service.focus(at: point, lockFocus: manual.focus != nil, lockExposure: manual.shutter != nil || manual.iso != nil)
    }

    // MARK: - Capture

    func cycleFlash() {
        flash = switch flash {
        case .off: .auto
        case .auto: .on
        default: .off
        }
    }

    func cycleTimer() {
        timerSeconds = switch timerSeconds {
        case 0: 3
        case 3: 10
        default: 0
        }
    }

    func shutterPressed() {
        guard !isCapturing, countdown == nil else {
            countdown = nil
            return
        }
        if timerSeconds == 0 {
            capture()
            return
        }
        Task {
            countdown = timerSeconds
            while let remaining = countdown, remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard countdown != nil else { return }
                countdown = remaining - 1
            }
            countdown = nil
            capture()
        }
    }

    private func capture() {
        isCapturing = true
        withAnimation(.easeOut(duration: 0.08)) { shutterFlash = true }
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            withAnimation(.easeIn(duration: 0.2)) { shutterFlash = false }
        }

        let look = look, intensity = lookIntensity, grade = grade, aspect = aspect
        // Frame the photo the way the phone was held (the square front sensor delivers landscape
        // buffers even in portrait, so the image's own shape can't be trusted).
        let deviceAngle = CameraService.deviceRotationAngle.withLock { $0 }
        let portrait = deviceAngle == 90 || deviceAngle == 270
        service.capture(raw: raw, flash: flash) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                do {
                    let photo = try result.get()
                    let saved = try await Task.detached {
                        try await PhotoSaver.save(photo, look: look, intensity: intensity, grade: grade, aspect: aspect, portrait: portrait)
                    }.value
                    withAnimation(.spring) { self.thumbnail = saved.thumbnail }
                    self.sendToMac(saved)
                } catch {
                    self.message = error.localizedDescription
                }
                self.isCapturing = false
            }
        }
    }

    private func sendToMac(_ saved: SavedPhoto) {
        guard tether.enabled else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss_SSS"
        let base = "IHERK_" + formatter.string(from: .now)
        var files = [TetherFile(name: "\(base).\(saved.fileExtension)", data: saved.data)]
        if tether.includeRAW, let raw = saved.rawData {
            files.append(TetherFile(name: "\(base).dng", data: raw))
        }
        tether.send(files)
    }

    func openPhotos() {
        if let url = URL(string: "photos-redirect://") {
            UIApplication.shared.open(url)
        }
    }
}
